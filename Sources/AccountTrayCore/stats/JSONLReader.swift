import Foundation
#if canImport(Darwin)
import Darwin
#endif

/// Chunked newline reader over a possibly-huge JSONL file.
///
/// Transcripts run to hundreds of MB (~3 GB across all CLIs here), so lines are yielded as
/// `Data` slices from a rolling buffer — never the whole file, and never a `String` per line
/// unless the caller actually needs one.
public struct JSONLReader {
    public let url: URL
    public init(url: URL) { self.url = url }

    public func forEachLine(_ body: (Data) throws -> Void) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var buffer = Data()
        var start = buffer.startIndex
        let chunkSize = 1 << 20
        while true {
            let chunk = try handle.read(upToCount: chunkSize) ?? Data()
            if chunk.isEmpty { break }
            // Drop consumed bytes before appending, otherwise the buffer grows to file size.
            if start > buffer.startIndex { buffer.removeSubrange(buffer.startIndex..<start) }
            buffer.append(chunk)
            start = buffer.startIndex
            while let nl = buffer[start...].firstIndex(of: 0x0A) {
                if nl > start { try body(buffer[start..<nl]) }
                start = buffer.index(after: nl)
            }
        }
        if start < buffer.endIndex { try body(buffer[start...]) }
    }
}

enum JSONLScan {
    /// Substring test over raw bytes. `Data.firstRange(of:)` runs at ~50 MB/s, which is the
    /// single biggest cost when sweeping gigabytes of transcripts; `memmem` is an order of
    /// magnitude faster and this is called several times per line.
    static func range(_ line: Data, _ needle: [UInt8]) -> Range<Int>? {
        guard !needle.isEmpty, line.count >= needle.count else { return nil }
        return line.withUnsafeBytes { (hay: UnsafeRawBufferPointer) -> Range<Int>? in
            guard let base = hay.baseAddress else { return nil }
            return needle.withUnsafeBytes { (ndl: UnsafeRawBufferPointer) -> Range<Int>? in
                guard let nbase = ndl.baseAddress,
                      let found = memmem(base, hay.count, nbase, ndl.count) else { return nil }
                let offset = UnsafeRawPointer(found) - base
                return offset..<(offset + needle.count)
            }
        }
    }

    static func contains(_ line: Data, _ needle: [UInt8]) -> Bool { range(line, needle) != nil }

    private static let timestampKey = Array("\"timestamp\"".utf8)

    /// Pulls the first `"timestamp": "…"` value out of a line without parsing the JSON.
    /// Every record type carries one, so this gives session start/end without paying to
    /// decode the (often enormous) tool-result records.
    static func timestamp(_ line: Data) -> Date? {
        guard let key = range(line, timestampKey) else { return nil }
        return line.withUnsafeBytes { (buf: UnsafeRawBufferPointer) -> Date? in
            var i = key.upperBound
            while i < buf.count, buf[i] != 0x22 {           // '"'
                guard buf[i] == 0x20 || buf[i] == 0x3A else { return nil }  // space | ':'
                i += 1
            }
            guard i < buf.count else { return nil }
            let valueStart = i + 1
            var j = valueStart
            while j < buf.count, buf[j] != 0x22 { j += 1 }
            guard j <= buf.count else { return nil }
            return isoDate(buf, valueStart..<j)
        }
    }

    /// Hand-rolled `YYYY-MM-DDTHH:MM:SS[.fff](Z|±HH:MM)` parser. `ISO8601DateFormatter` costs
    /// microseconds per call, which is minutes of wall clock across millions of records.
    static func isoDate(_ buf: UnsafeRawBufferPointer, _ r: Range<Int>) -> Date? {
        func digits(_ start: Int, _ count: Int) -> Int? {
            var v = 0
            for k in start..<(start + count) {
                guard k < r.upperBound else { return nil }
                let c = Int(buf[k]) - 48
                guard (0...9).contains(c) else { return nil }
                v = v * 10 + c
            }
            return v
        }
        let s = r.lowerBound
        guard r.count >= 19,
              let year = digits(s, 4), let month = digits(s + 5, 2), let day = digits(s + 8, 2),
              let hour = digits(s + 11, 2), let min = digits(s + 14, 2), let sec = digits(s + 17, 2),
              buf[s + 4] == 0x2D, buf[s + 7] == 0x2D, buf[s + 10] == 0x54 || buf[s + 10] == 0x20
        else { return nil }
        var frac = 0.0
        var i = s + 19
        if i < r.upperBound, buf[i] == 0x2E {   // '.'
            i += 1
            var scale = 0.1
            while i < r.upperBound, (48...57).contains(buf[i]) {
                frac += Double(Int(buf[i]) - 48) * scale
                scale /= 10
                i += 1
            }
        }
        var offset = 0.0
        if i < r.upperBound, buf[i] == 0x2B || buf[i] == 0x2D {  // '+' | '-'
            let sign: Double = buf[i] == 0x2B ? 1 : -1
            if let oh = digits(i + 1, 2), let om = digits(i + 4, 2) {
                offset = sign * Double(oh * 3600 + om * 60)
            }
        }
        // days-from-civil (Howard Hinnant's algorithm)
        let y = year - (month <= 2 ? 1 : 0)
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        let days = era * 146_097 + doe - 719_468
        let secs = Double(days) * 86_400 + Double(hour * 3600 + min * 60 + sec) + frac - offset
        return Date(timeIntervalSince1970: secs)
    }

    static func object(_ line: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
    }

    static func int(_ any: Any?) -> Int64 {
        switch any {
        case let n as Int64: return n
        case let n as Int: return Int64(n)
        case let n as Double: return Int64(n)
        case let n as NSNumber: return n.int64Value
        default: return 0
        }
    }
}

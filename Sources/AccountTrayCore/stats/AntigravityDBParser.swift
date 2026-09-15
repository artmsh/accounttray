import Foundation
import SQLite3

/// Reads the generation accounting records written by Antigravity CLI 1.0.4 and newer. The
/// conversation text remains protobuf-encoded; only the small, stable accounting fields are
/// decoded. Databases are opened immutable/read-only so a live `agy` WAL is never touched.
public enum AntigravityDBParser {
    public static func parse(fileURL: URL) throws -> SessionStat? {
        var db: OpaquePointer?
        let uri = "file:\(fileURL.path)?immutable=1"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK,
              let db else { throw DBError.open }
        defer { sqlite3_close(db) }

        let sql = """
        SELECT g.data, s.metadata FROM gen_metadata g
        LEFT JOIN steps s ON s.idx = g.idx WHERE g.data IS NOT NULL ORDER BY g.idx
        """
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw DBError.query
        }
        defer { sqlite3_finalize(statement) }

        var totals = TokenTotals()
        var byModel: [String: TokenTotals] = [:]
        var first: Date?
        var last: Date?
        var maxContext: Int64 = 0
        while sqlite3_step(statement) == SQLITE_ROW {
            guard let blob = bytes(statement, column: 0) else { continue }
            let step = bytes(statement, column: 1)
            guard let event = AntigravityProtoDecoder.generationEvent(from: blob, stepMetadata: step)
            else { continue }
            let date = Date(timeIntervalSince1970: TimeInterval(event.timestampSeconds))
            first = min(first ?? date, date); last = max(last ?? date, date)
            let t = TokenTotals(input: Int64(event.inputTokens), output: Int64(event.outputTokens),
                                cacheRead: Int64(event.cacheReadTokens))
            totals += t
            let model = event.modelID ?? event.label ?? "unknown-antigravity-model"
            byModel[model, default: TokenTotals()] += t
            maxContext = max(maxContext, Int64(event.inputTokens + event.cacheReadTokens))
        }
        guard let start = first, totals.total > 0 else { return nil }
        return SessionStat(cli: .antigravity, id: fileURL.deletingPathExtension().lastPathComponent,
                           start: start, end: last ?? start, tokens: totals, byModel: byModel,
                           maxContextTokens: maxContext)
    }

    private static func bytes(_ statement: OpaquePointer, column: Int32) -> [UInt8]? {
        let count = Int(sqlite3_column_bytes(statement, column))
        guard count > 0, count <= 1_048_576, let pointer = sqlite3_column_blob(statement, column)
        else { return nil }
        return Array(UnsafeRawBufferPointer(start: pointer, count: count))
    }

    enum DBError: Error { case open, query }
}

/// Focused protobuf wire decoder for Antigravity's undocumented generation-accounting record.
enum AntigravityProtoDecoder {
    struct Event { var modelID: String?; var label: String?; var inputTokens: Int
        var outputTokens: Int; var cacheReadTokens: Int; var timestampSeconds: Int64 }
    enum Value { case varint(UInt64), bytes([UInt8]) }

    static func field(_ wanted: UInt32, in bytes: [UInt8]) -> Value? {
        var offset = 0
        while offset < bytes.count {
            guard let tag = varint(bytes, at: offset), tag.value >> 3 > 0 else { return nil }
            let number = UInt32(tag.value >> 3)
            switch tag.value & 7 {
            case 0:
                guard let value = varint(bytes, at: tag.next) else { return nil }
                if number == wanted { return .varint(value.value) }; offset = value.next
            case 2:
                guard let length = varint(bytes, at: tag.next),
                      length.value <= UInt64(bytes.count - length.next) else { return nil }
                let end = length.next + Int(length.value)
                if number == wanted { return .bytes(Array(bytes[length.next..<end])) }; offset = end
            case 1: offset = tag.next + 8
            case 5: offset = tag.next + 4
            default: return nil
            }
            guard offset <= bytes.count else { return nil }
        }
        return nil
    }

    static func varint(_ bytes: [UInt8], at offset: Int) -> (value: UInt64, next: Int)? {
        guard offset >= 0, offset < bytes.count else { return nil }
        var value: UInt64 = 0
        for i in 0..<10 {
            guard offset + i < bytes.count else { return nil }
            let byte = bytes[offset + i], payload = UInt64(byte & 0x7f)
            guard i < 9 || payload <= 1 else { return nil }
            value |= payload << (i * 7)
            if byte & 0x80 == 0 { return (value, offset + i + 1) }
        }
        return nil
    }

    static func bytes(_ n: UInt32, _ message: [UInt8]) -> [UInt8]? {
        guard case .bytes(let b) = field(n, in: message) else { return nil }; return b
    }
    static func number(_ n: UInt32, _ message: [UInt8]) -> UInt64? {
        guard case .varint(let v) = field(n, in: message) else { return nil }; return v
    }
    static func text(_ n: UInt32, _ message: [UInt8]) -> String? {
        bytes(n, message).flatMap { String(bytes: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
    }
    static func timestamp(_ message: [UInt8]) -> Int64? {
        number(1, message).flatMap(Int64.init(exactly:)).flatMap { $0 > 0 ? $0 : nil }
    }

    static func generationEvent(from blob: [UInt8], stepMetadata: [UInt8]?) -> Event? {
        guard let wrapped = bytes(1, blob), let usage = bytes(4, wrapped) else { return nil }
        let system = number(1, usage) ?? 0, input = number(2, usage) ?? 0
        let output = number(3, usage) ?? 0, cached = number(5, usage) ?? 0
        guard let systemI = Int(exactly: system), let inputI = Int(exactly: input),
              let outputI = Int(exactly: output), let cachedI = Int(exactly: cached),
              !systemI.addingReportingOverflow(inputI).overflow else { return nil }
        let embedded = bytes(9, wrapped).flatMap { bytes(4, $0) }.flatMap(timestamp)
        let fallback = stepMetadata.flatMap { bytes(1, $0) }.flatMap(timestamp)
        guard let ts = embedded ?? fallback, inputI + outputI + cachedI > 0 else { return nil }
        return Event(modelID: text(19, wrapped), label: text(21, wrapped),
                     inputTokens: systemI + inputI, outputTokens: outputI,
                     cacheReadTokens: cachedI, timestampSeconds: ts)
    }
}

private extension String { var nonEmpty: String? { isEmpty ? nil : self } }

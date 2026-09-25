import Foundation

/// Whether the snapshot auto-updater (`packaging/accounttray-update.sh`) has stalled, read off the
/// tail of its `update.log` (#36).
///
/// The updater fails closed, which is right, but silently: a FAILED line in a log nobody reads.
/// This turns "the last `threshold` runs all failed" into one line the status button can show.
///
/// A run is the lines sharing one `[pid]`; its result is its last *result* line. `update:`,
/// `note:` and lock-reclaim lines are progress, not results, so a run that logged only those
/// (killed mid-download) counts for nothing either way. The updater logs a terse `ok` line on
/// every no-op run, so a good run always clears the mark.
public enum UpdateLogHealth: Equatable, Sendable {
    case healthy
    /// `since` is the timestamp of the first FAILED run in the trailing streak, as logged
    /// (`2026-09-22 10:43:03`). A streak longer than the tail read starts at its oldest visible run.
    case failing(since: String)

    public static let defaultThreshold = 3
    /// Enough for a few hundred runs; the read stays one small `pread` however large the log grows.
    public static let tailBytes = 16 * 1024

    /// `~/Library/Application Support/AccountTray/update.log`, where the updater writes by default.
    public static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AccountTray/update.log")
    }

    /// A missing or unreadable log is healthy: no updater installed is not a stalled updater.
    public static func read(_ url: URL, threshold: Int = defaultThreshold) -> UpdateLogHealth {
        guard let tail = readTail(url) else { return .healthy }
        return parse(tail, threshold: threshold)
    }

    public static func parse(_ text: String, threshold: Int = defaultThreshold) -> UpdateLogHealth {
        var runs: [(pid: Substring, ts: Substring, failed: Bool?)] = []
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let line = Line(raw) else { continue }
            if runs.last?.pid != line.pid { runs.append((line.pid, line.ts, nil)) }
            if let failed = line.result {
                runs[runs.count - 1].failed = failed
                if failed { runs[runs.count - 1].ts = line.ts }
            }
        }
        let results = runs.filter { $0.failed != nil }
        guard threshold > 0, results.count >= threshold,
              results.suffix(threshold).allSatisfy({ $0.failed == true }) else { return .healthy }
        let streak = results.reversed().prefix { $0.failed == true }
        return .failing(since: String(streak.last!.ts))
    }

    /// The tooltip line, or nil when healthy: `Updates failing since 09-22 10:43 — see update.log`.
    public var summary: String? {
        guard case .failing(let since) = self else { return nil }
        // "2026-09-22 10:43:03" -> "09-22 10:43"; anything else is shown as logged.
        let short = since.count == 19
            ? String(since.dropFirst(5).prefix(11))
            : since
        return "Updates failing since \(short) — see update.log"
    }

    // MARK: - Parsing

    /// `2026-09-21 23:33:03 [35100] FAILED: …`, optionally with ` (dry-run)` after the pid.
    private struct Line {
        let ts: Substring
        let pid: Substring
        /// true = FAILED, false = a success line, nil = progress.
        let result: Bool?

        init?(_ s: Substring) {
            // Fixed-width timestamp, then " [pid]".
            guard s.count > 22, s[s.index(s.startIndex, offsetBy: 19)] == " ",
                  s[s.index(s.startIndex, offsetBy: 20)] == "[",
                  let close = s[s.index(s.startIndex, offsetBy: 21)...].firstIndex(of: "]")
            else { return nil }
            ts = s.prefix(19)
            pid = s[s.index(s.startIndex, offsetBy: 21)..<close]
            guard !pid.isEmpty, pid.allSatisfy(\.isNumber),
                  ts.first?.isNumber == true else { return nil }
            var msg = s[s.index(after: close)...].drop { $0 == " " }
            if msg.hasPrefix("(dry-run)") { msg = msg.dropFirst("(dry-run)".count).drop { $0 == " " } }
            result = Self.classify(msg)
        }

        private static let successPrefixes = [
            "ok:", "current:", "installed ", "restarted:", "not running before the update", "verified ",
        ]

        private static func classify(_ msg: Substring) -> Bool? {
            if msg.hasPrefix("FAILED:") { return true }
            if successPrefixes.contains(where: { msg.hasPrefix($0) }) { return false }
            return nil
        }
    }

    /// The last `tailBytes` of the file, minus the partial line the cut lands in.
    private static func readTail(_ url: URL) -> String? {
        guard let fh = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? fh.close() }
        guard let size = try? fh.seekToEnd() else { return nil }
        let start = size > UInt64(tailBytes) ? size - UInt64(tailBytes) : 0
        guard (try? fh.seek(toOffset: start)) != nil,
              let data = try? fh.readToEnd() else { return nil }
        var text = String(decoding: data, as: UTF8.self)
        if start > 0, let nl = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: nl)...])
        }
        return text
    }
}

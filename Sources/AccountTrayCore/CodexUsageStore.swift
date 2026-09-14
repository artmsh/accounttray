import Foundation
import SQLite3

public struct CodexUsageStore: Sendable {
    public let dbPath: String
    public init(dbPath: String = NSHomeDirectory() + "/.codex/logs_2.sqlite") {
        self.dbPath = dbPath
    }

    /// Latest persisted rate-limit snapshot → windows. Empty if DB/row absent.
    public func latestWindows() throws -> [Window] { try latestSnapshot().windows }

    /// Latest persisted rate-limit snapshot. Empty if DB/row absent.
    public func latestSnapshot() throws -> CodexRateLimitParser.Snapshot {
        let empty = CodexRateLimitParser.Snapshot()
        guard FileManager.default.fileExists(atPath: dbPath) else { return empty }
        var db: OpaquePointer?
        // read-only + immutable avoids locking the running Codex CLI's DB.
        let uri = "file:\(dbPath)?mode=ro&immutable=1"
        guard sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK
        else { sqlite3_close(db); return empty }
        defer { sqlite3_close(db) }

        let sql = """
            SELECT feedback_log_body FROM logs
            WHERE feedback_log_body LIKE '%"rate_limits"%'
            ORDER BY ts DESC, ts_nanos DESC LIMIT 1;
            """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return empty }
        defer { sqlite3_finalize(stmt) }

        guard sqlite3_step(stmt) == SQLITE_ROW,
              let c = sqlite3_column_text(stmt, 0) else { return empty }
        let body = String(cString: c)
        guard let frag = CodexRateLimitParser.extractRateLimits(from: body) else { return empty }
        return try CodexRateLimitParser.snapshot(fromLog: frag)
    }
}

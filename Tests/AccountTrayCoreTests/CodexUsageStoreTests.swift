import Testing
import Foundation
import SQLite3
@testable import AccountTrayCore

@Test func readsLatestRateLimitBodyFromSqlite() throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("codexlogs-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let db = dir.appendingPathComponent("logs_2.sqlite")
    defer { try? FileManager.default.removeItem(at: dir) }

    var handle: OpaquePointer?
    #expect(sqlite3_open(db.path, &handle) == SQLITE_OK)
    sqlite3_exec(handle, """
        CREATE TABLE logs (id INTEGER PRIMARY KEY AUTOINCREMENT, ts INTEGER NOT NULL,
          ts_nanos INTEGER NOT NULL, level TEXT NOT NULL, target TEXT NOT NULL,
          feedback_log_body TEXT);
        INSERT INTO logs (ts, ts_nanos, level, target, feedback_log_body)
          VALUES (1, 0, 'TRACE', 'x', 'no limits here');
        INSERT INTO logs (ts, ts_nanos, level, target, feedback_log_body)
          VALUES (2, 0, 'TRACE', 'codex_api::endpoint::responses_websocket',
                  '\(Fixtures.codexLogBody.replacingOccurrences(of: "'", with: "''"))');
        """, nil, nil, nil)
    sqlite3_close(handle)

    let windows = try CodexUsageStore(dbPath: db.path).latestWindows()
    #expect(windows.count == 2)
    #expect(windows.contains { $0.label == "5h" && $0.usedPercent == 18 })
}

@Test func missingDbReturnsEmpty() throws {
    let windows = try CodexUsageStore(dbPath: "/nonexistent.sqlite").latestWindows()
    #expect(windows.isEmpty)
}

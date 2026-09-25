import XCTest
@testable import AccountTrayCore

final class UpdateLogHealthTests: XCTestCase {
    // Lines in the formats accounttray-update.sh actually writes.
    private let install = """
        2026-09-20 16:02:11 [21001] update: /Applications/AccountTray.app from snapshot 1111aaa (5.190) to snapshot 2222bbb (5.191)
        2026-09-20 16:02:14 [21001] installed snapshot 2222bbb (5.191) at /Applications/AccountTray.app
        2026-09-20 16:02:16 [21001] restarted: stopped pids [812], opened /Applications/AccountTray.app
        """
    private func failed(_ ts: String, _ pid: Int) -> String {
        "\(ts) [\(pid)] FAILED: could not fetch https://github.com/artmsh/accounttray/releases/download/snapshot/snapshot.json — installed app left as it was"
    }
    private func ok(_ ts: String, _ pid: Int) -> String { "\(ts) [\(pid)] ok: already current 2222bbb" }
    private func log(_ lines: String...) -> String { lines.joined(separator: "\n") + "\n" }

    func testThreeFailuresAfterAnInstallAreFailingSinceTheFirst() {
        let text = log(install,
                       failed("2026-09-21 23:33:03", 35100),
                       failed("2026-09-22 10:43:07", 35200),
                       failed("2026-09-22 12:03:01", 35300))
        XCTAssertEqual(UpdateLogHealth.parse(text), .failing(since: "2026-09-21 23:33:03"))
        XCTAssertEqual(UpdateLogHealth.parse(text).summary,
                       "Updates failing since 09-21 23:33 — see update.log")
    }

    func testTwoFailuresAreStillHealthy() {
        let text = log(install, failed("2026-09-22 10:43:07", 35200), failed("2026-09-22 12:03:01", 35300))
        XCTAssertEqual(UpdateLogHealth.parse(text), .healthy)
        XCTAssertNil(UpdateLogHealth.parse(text).summary)
    }

    func testStreakStartIsTheFirstOfTheWholeTrailingRun() {
        let text = log(ok("2026-09-22 09:00:00", 1),
                       failed("2026-09-22 10:43:07", 2), failed("2026-09-22 12:03:01", 3),
                       failed("2026-09-22 12:13:02", 4), failed("2026-09-24 08:24:00", 5))
        XCTAssertEqual(UpdateLogHealth.parse(text), .failing(since: "2026-09-22 10:43:07"))
    }

    func testAnOkLineClearsTheMark() {
        let text = log(failed("2026-09-22 10:43:07", 2), failed("2026-09-22 12:03:01", 3),
                       failed("2026-09-22 12:13:02", 4), ok("2026-09-22 12:23:00", 5))
        XCTAssertEqual(UpdateLogHealth.parse(text), .healthy)
    }

    func testAnInstallClearsTheMark() {
        let text = log(failed("2026-09-22 10:43:07", 2), failed("2026-09-22 12:03:01", 3),
                       failed("2026-09-22 12:13:02", 4), install)
        XCTAssertEqual(UpdateLogHealth.parse(text), .healthy)
    }

    func testVerboseCurrentLineCountsAsSuccess() {
        let text = log(failed("2026-09-22 10:43:07", 2), failed("2026-09-22 12:03:01", 3),
                       failed("2026-09-22 12:13:02", 4),
                       "2026-09-22 12:23:00 [5] current: /Applications/AccountTray.app is snapshot 2222bbb (5.191)")
        XCTAssertEqual(UpdateLogHealth.parse(text), .healthy)
    }

    /// `installed` then `FAILED: … could not relaunch` in one run: the run failed, once.
    func testRunResultIsItsLastResultLine() {
        let relaunchFail = """
            2026-09-22 10:00:00 [7] update: /Applications/AccountTray.app from snapshot 1111aaa (5.190) to snapshot 2222bbb (5.191)
            2026-09-22 10:00:03 [7] installed snapshot 2222bbb (5.191) at /Applications/AccountTray.app
            2026-09-22 10:00:15 [7] FAILED: snapshot 2222bbb is installed, but could not relaunch /Applications/AccountTray.app
            """
        XCTAssertEqual(UpdateLogHealth.parse(log(relaunchFail, failed("2026-09-22 10:10:00", 8))), .healthy)
        XCTAssertEqual(UpdateLogHealth.parse(log(relaunchFail, failed("2026-09-22 10:10:00", 8),
                                                 failed("2026-09-22 10:20:00", 9))),
                       .failing(since: "2026-09-22 10:00:15"))
    }

    /// Progress-only runs (killed mid-download), lock reclaims, notes and codesign's raw stderr
    /// neither break a streak nor extend it.
    func testNonResultLinesAreIgnored() {
        let text = log(failed("2026-09-22 10:43:07", 2),
                       "2026-09-22 10:53:00 [3] update: /Applications/AccountTray.app from snapshot 1 (5.1) to snapshot 2 (5.2)",
                       "/tmp/x/AccountTray.app: a sealed resource is missing or invalid",
                       "2026-09-22 11:03:00 [4] reclaiming stale lock (owner 3 is gone)",
                       failed("2026-09-22 11:03:05", 4),
                       "2026-09-22 11:13:00 [5] note: signing identity changes 'adhoc' -> 'Apple Development'; Keychain may re-prompt",
                       failed("2026-09-22 11:13:09", 5))
        XCTAssertEqual(UpdateLogHealth.parse(text), .failing(since: "2026-09-22 10:43:07"))
    }

    func testDryRunTagIsUnderstood() {
        let text = log(failed("2026-09-22 10:43:07", 2), failed("2026-09-22 12:03:01", 3),
                       failed("2026-09-22 12:13:02", 4),
                       "2026-09-22 12:20:00 [6] (dry-run) verified /Applications/.x/AccountTray.app; would swap into /Applications/AccountTray.app and restart pids []")
        XCTAssertEqual(UpdateLogHealth.parse(text), .healthy)
    }

    func testEmptyOrGarbageIsHealthy() {
        XCTAssertEqual(UpdateLogHealth.parse(""), .healthy)
        XCTAssertEqual(UpdateLogHealth.parse("not a log\nFAILED: nope\n"), .healthy)
    }

    func testThresholdIsConfigurable() {
        let text = log(ok("2026-09-22 09:00:00", 1), failed("2026-09-22 10:43:07", 2))
        XCTAssertEqual(UpdateLogHealth.parse(text, threshold: 1), .failing(since: "2026-09-22 10:43:07"))
    }

    // MARK: - File tail

    private var dir: URL!
    override func setUp() {
        super.setUp()
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("updatelog-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir); super.tearDown() }

    func testMissingFileIsHealthy() {
        XCTAssertEqual(UpdateLogHealth.read(dir.appendingPathComponent("update.log")), .healthy)
    }

    /// A log far larger than the tail: only the end is read, and the cut's partial first line —
    /// here landing inside a multi-byte em dash — is dropped rather than misparsed.
    func testReadsOnlyTheTailOfALargeLog() throws {
        var text = ""
        for i in 0..<2000 { text += ok("2026-09-01 00:00:00", 10_000 + i) + "\n" }
        text += log(failed("2026-09-22 10:43:07", 2), failed("2026-09-22 12:03:01", 3),
                    failed("2026-09-22 12:13:02", 4))
        XCTAssertGreaterThan(text.utf8.count, UpdateLogHealth.tailBytes * 3)
        let url = dir.appendingPathComponent("update.log")
        try Data(text.utf8).write(to: url)
        XCTAssertEqual(UpdateLogHealth.read(url), .failing(since: "2026-09-22 10:43:07"))

        // Every run inside the tail failed: the streak starts at the oldest whole visible line.
        var failing = ""
        for i in 0..<1000 { failing += failed("2026-09-10 00:00:00", 20_000 + i) + "\n" }
        failing += failed("2026-09-22 10:43:07", 2) + "\n"
        try Data(failing.utf8).write(to: url)
        XCTAssertEqual(UpdateLogHealth.read(url), .failing(since: "2026-09-10 00:00:00"))
    }
}

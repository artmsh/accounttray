import XCTest
import AppKit
@testable import AccountTray

/// #36: three FAILED updater runs in a row put one line in the status button's tooltip, and the
/// next good run takes it out again. The log is the sandbox's, never the real Application Support.
@MainActor
final class UpdateHealthToolTipTests: XCTestCase {
    private var sandbox: TestSandbox!
    override func setUp() { super.setUp(); sandbox = TestSandbox() }
    override func tearDown() { sandbox = nil; super.tearDown() }

    private func writeLog(_ lines: [String]) throws {
        try FileManager.default.createDirectory(at: sandbox.root, withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: sandbox.updateLogURL)
    }

    private let failures = [
        "2026-09-21 23:33:03 [35100] FAILED: could not fetch https://forge.example/x/snapshot.json — installed app left as it was",
        "2026-09-22 10:43:07 [35200] FAILED: could not fetch https://forge.example/x/snapshot.json — installed app left as it was",
        "2026-09-22 12:03:01 [35300] FAILED: could not fetch https://forge.example/x/snapshot.json — installed app left as it was",
    ]

    func testComposition() {
        XCTAssertNil(AppDelegate.toolTip(reading: nil, updates: nil))
        XCTAssertEqual(AppDelegate.toolTip(reading: "Claude 40%", updates: nil), "Claude 40%")
        XCTAssertEqual(AppDelegate.toolTip(reading: nil, updates: "Updates failing"), "Updates failing")
        XCTAssertEqual(AppDelegate.toolTip(reading: "Claude 40%", updates: "Updates failing"),
                       "Claude 40%\nUpdates failing")
    }

    func testStalledUpdaterShowsInTooltipAndClearsOnTheNextGoodRun() throws {
        let delegate = sandbox.appDelegate()
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))

        XCTAssertNil(delegate.refreshedStatusToolTip(), "no update.log: nothing to report")

        try writeLog(failures)
        XCTAssertEqual(delegate.refreshedStatusToolTip(),
                       "Updates failing since 09-21 23:33 — see update.log")

        try writeLog(failures + ["2026-09-22 12:13:02 [35400] ok: already current 2222bbb"])
        XCTAssertNil(delegate.refreshedStatusToolTip())
    }
}

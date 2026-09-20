import XCTest
import AppKit
@testable import AccountTray

final class QuitLogTests: XCTestCase {
    func testNonQuitEventReadsAsInApp() {
        // The Quit button and ⌘Q both terminate with no Apple event in flight.
        XCTAssertTrue(QuitLog.reason(event: nil).hasPrefix("in-app"))
        let open = NSAppleEventDescriptor.appleEvent(withEventClass: kCoreEventClass,
                                                    eventID: kAEOpenApplication,
                                                    targetDescriptor: nil,
                                                    returnID: AEReturnID(kAutoGenerateReturnID),
                                                    transactionID: AETransactionID(kAnyTransactionID))
        XCTAssertTrue(QuitLog.reason(event: open).hasPrefix("in-app"))
    }

    func testQuitEventNamesTheSender() {
        let reason = QuitLog.reason(isQuitEvent: true, senderPID: 4321, senderName: { _ in "osascript" })
        XCTAssertEqual(reason, "Apple event from osascript (pid 4321)")
    }

    func testQuitEventFromUnnamedProcessStillCarriesThePID() {
        XCTAssertEqual(QuitLog.reason(isQuitEvent: true, senderPID: 99, senderName: { _ in nil }),
                       "Apple event from unknown (pid 99)")
    }

    func testQuitEventWithoutSenderStillReported() {
        XCTAssertEqual(QuitLog.reason(isQuitEvent: true, senderPID: nil),
                       "Apple event from an unidentified sender")
    }

    /// The production path was uncovered when a disk cleaner deleted `~/Library/Logs/AccountTray`
    /// mid-observation (issue #24), so the only assertion that matters here is where the default
    /// points. Reads the URL and writes nothing: this target runs against the real $HOME.
    func testDefaultLogLivesOutsideTheSweptLogsDirectory() {
        let path = QuitLog.fileURL.path
        XCTAssertTrue(path.hasSuffix("Library/Application Support/AccountTray/quit.log"), path)
        XCTAssertFalse(path.contains("Library/Logs"), path)
    }

    func testRecordAppendsWithoutClobbering() throws {
        // Never the real log: an app-target test inherits the real $HOME and must not append to
        // the user's quit.log.
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("quitlog-\(UUID().uuidString)/quit.log")
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        QuitLog.record("first", to: url)
        QuitLog.record("second", to: url)
        let lines = try String(contentsOf: url, encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: true)
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].hasSuffix("terminating — first"), String(lines[0]))
        XCTAssertTrue(lines[1].hasSuffix("terminating — second"), String(lines[1]))
    }

    func testTrailReadsNewestFirstRelativeToTheQuit() {
        let now = Date()
        let trail = QuitLog.trail([
            .init(name: "Ghostty", at: now.addingTimeInterval(-12)),
            .init(name: "Vorssaint", at: now.addingTimeInterval(-1.4)),
        ], now: now)
        // The sender showing up a moment before the quit is the whole point of the trail.
        XCTAssertEqual(trail, "Vorssaint −1.4s, Ghostty −12.0s")
    }

    func testEmptyTrailSaysSoRatherThanReadingAsBlank() {
        XCTAssertEqual(QuitLog.trail([], now: Date()), "none seen")
    }

    @MainActor func testTrailKeepsOnlyTheMostRecentActivations() {
        let now = Date()
        for i in 0...(QuitLog.activationTrailLimit + 3) {
            QuitLog.note(.init(name: "app\(i)", at: now))
        }
        XCTAssertEqual(QuitLog.activations.count, QuitLog.activationTrailLimit)
        XCTAssertEqual(QuitLog.activations.last?.name, "app\(QuitLog.activationTrailLimit + 3)")
    }

    func testContextNamesTheStateThatDistinguishesAClickFromATimer() {
        let line = QuitLog.context(frontmost: "Vorssaint", senderActive: true, windows: 0,
                                   uptime: 2643, trail: "Vorssaint −1.4s")
        XCTAssertEqual(line, "frontmost=Vorssaint; senderActive=yes; windows=0; uptime=2643s; "
                       + "activations: Vorssaint −1.4s")
    }

    func testContextOmitsSenderActiveWhenThereIsNoSender() {
        // An in-app ⌘Q has no sending process to ask about.
        let line = QuitLog.context(frontmost: nil, senderActive: nil, windows: 1,
                                   uptime: 5, trail: "none seen")
        XCTAssertEqual(line, "frontmost=none; windows=1; uptime=5s; activations: none seen")
    }

    func testSenderPIDOnlyComesOffAQuitEvent() {
        XCTAssertNil(QuitLog.senderPID(event: nil))
        let open = NSAppleEventDescriptor.appleEvent(withEventClass: kCoreEventClass,
                                                    eventID: kAEOpenApplication,
                                                    targetDescriptor: nil,
                                                    returnID: AEReturnID(kAutoGenerateReturnID),
                                                    transactionID: AETransactionID(kAnyTransactionID))
        open.setAttribute(NSAppleEventDescriptor(int32: 4321), forKeyword: keySenderPIDAttr)
        XCTAssertNil(QuitLog.senderPID(event: open))
    }

    @MainActor func testWatchingTwiceStillNotesEachActivationOnce() {
        // Tests launch the delegate more than once per process; a stacked observer would double
        // every entry and halve how far back the trail reaches.
        QuitLog.startWatchingActivations()
        QuitLog.startWatchingActivations()
        let marker = "marker-\(UUID().uuidString)"
        QuitLog.note(.init(name: marker, at: Date()))
        NSWorkspace.shared.notificationCenter.post(
            name: NSWorkspace.didActivateApplicationNotification, object: NSWorkspace.shared,
            userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.current])
        let name = NSRunningApplication.current.localizedName
            ?? NSRunningApplication.current.bundleIdentifier ?? "unknown"
        func sinceMarker() -> ArraySlice<QuitLog.Activation> {
            QuitLog.activations.drop { $0.name != marker }.dropFirst()
        }
        // Delivery goes through `OperationQueue.main`; spin until it lands, plus one more turn so
        // a stacked second delivery would have landed too.
        let deadline = Date().addingTimeInterval(2)
        while sinceMarker().isEmpty && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(sinceMarker().filter { $0.name == name }.count, 1)
    }

    func testProcessNameResolvesACommandLineTool() {
        // The quitting process is typically osascript, which NSRunningApplication cannot name.
        XCTAssertEqual(QuitLog.processName(ProcessInfo.processInfo.processIdentifier)?.isEmpty, false)
        XCTAssertNil(QuitLog.processName(-1))
    }
}

import XCTest
import AppKit
@testable import AccountTray

final class QuitLogTests: XCTestCase {
    func testNonQuitEventReadsAsInApp() {
        // The Quit button and a SIGTERM both terminate with no Apple event in flight.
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

    func testRecordAppendsWithoutClobbering() throws {
        // Never the real log: an app-target test must not write into the user's ~/Library/Logs.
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

    func testProcessNameResolvesACommandLineTool() {
        // The quitting process is typically osascript, which NSRunningApplication cannot name.
        XCTAssertEqual(QuitLog.processName(ProcessInfo.processInfo.processIdentifier)?.isEmpty, false)
        XCTAssertNil(QuitLog.processName(-1))
    }
}

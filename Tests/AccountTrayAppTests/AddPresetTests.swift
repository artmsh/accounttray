import XCTest
import AppKit
import SwiftUI
import AccountTrayCore
@testable import AccountTray

/// `accounttray://add?provider=` preselects the add panel's provider (#34). The preset lives on the
/// model until the panel applies it; nothing else may leave it behind for a later add.
@MainActor
final class AddPresetTests: XCTestCase {
    private var sandbox: TestSandbox!
    override func setUp() { super.setUp(); sandbox = TestSandbox() }
    override func tearDown() { sandbox = nil; super.tearDown() }

    func testInAppAddClearsALeftoverPreset() {
        let model = sandbox.model()
        model.showAddPanel(preset: .codex)
        XCTAssertEqual(model.addPreset?.provider, .codex)
        model.windowMode = .settings
        model.showAddPanel()
        XCTAssertNil(model.addPreset, "the Add button reopened the panel on a link's provider")
        XCTAssertEqual(model.windowMode, .add)
    }

    /// Two links for one provider must still be two changes, or the open panel ignores the second.
    func testRepeatedLinkForTheSameProviderIsANewPreset() {
        let model = sandbox.model()
        model.showAddPanel(preset: .gemini)
        let first = model.addPreset
        model.showAddPanel(preset: .gemini)
        XCTAssertEqual(model.addPreset?.provider, .gemini)
        XCTAssertNotEqual(model.addPreset, first)
    }

    /// Rendered: the panel applies the preset and clears it — on first appearance, and again for
    /// a second link while it is already up.
    func testPanelConsumesThePresetOnAppearAndOnASecondLink() {
        let model = sandbox.model()
        model.showAddPanel(preset: .codex)
        let window = NSWindow(contentViewController: NSHostingController(rootView: WindowPanel(model: model)))
        window.isReleasedWhenClosed = false
        window.makeKeyAndOrderFront(nil)
        defer { window.close() }

        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertNil(model.addPreset, "the add panel never applied the link's provider")

        model.showAddPanel(preset: .codex)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertNil(model.addPreset, "a second link while the panel was up never reached it")
        XCTAssertEqual(model.windowMode, .add)
    }

    /// A cold launch by URL delivers the link before `applicationDidFinishLaunching`; it is queued
    /// and replayed once there is somewhere to show it.
    func testLinkBeforeLaunchIsReplayedAfterLaunch() throws {
        let delegate = sandbox.appDelegate()
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kInternetEventClass),
                                           eventID: AEEventID(kAEGetURL), targetDescriptor: nil,
                                           returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: "accounttray://add?provider=codex"),
                       forKeyword: keyDirectObject)
        delegate.perform(Selector(("handleGetURL:withReplyEvent:")), with: event,
                         with: NSAppleEventDescriptor.null())

        XCTAssertNil(settingsWindow(of: delegate), "a link acted on before launch")
        XCTAssertEqual(delegate.model.windowMode, .settings)

        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        let window = try XCTUnwrap(settingsWindow(of: delegate), "the queued link was never replayed")
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(delegate.model.windowMode, .add)
        window.performClose(nil)
    }

    private func settingsWindow(of delegate: AppDelegate) -> NSWindow? {
        (Mirror(reflecting: delegate).children.first { $0.label == "settingsController" }?.value
            as? NSWindowController)?.window
    }
}

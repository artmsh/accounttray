import XCTest
import AppKit
import SwiftUI
@testable import AccountTray

/// Reproduces the reported crash sequence entirely in-process (no synthetic OS-level input,
/// no live desktop interaction — direct calls into the exact AppDelegate methods AppKit would
/// invoke): open popover → open Settings (gear) → close Settings (Done) → reopen popover.
///
/// The delegate is built over a `TestSandbox`: `applicationDidFinishLaunching` starts the model,
/// and with the production defaults that start was a refresh against the user's real vault,
/// keychain and provider APIs — enough to rotate a real Claude refresh token (#13).
@MainActor
final class AppDelegateCrashTests: XCTestCase {
    private var sandbox: TestSandbox!
    override func setUp() { super.setUp(); sandbox = TestSandbox() }
    override func tearDown() { sandbox = nil; super.tearDown() }

    func testReopenPopoverAfterClosingSettingsDoesNotCrash() throws {
        let delegate = sandbox.appDelegate()
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))

        // 1. open popup (tap status item)
        delegate.perform(Selector(("togglePopover:")), with: NSButton())

        // 2. scroll to codex / tap settings (gear) — mirrors MenuView's onOpenPanel(.settings)
        delegate.openSettings(mode: .settings)

        // Reach the settings NSWindow via the private settingsController to close it the way
        // AppKit would (Done / red button both funnel through here) — triggers windowWillClose.
        let mirror = Mirror(reflecting: delegate)
        let controllerAny = mirror.children.first { $0.label == "settingsController" }?.value
        let windowController = try XCTUnwrap(controllerAny as? NSWindowController)
        let window = try XCTUnwrap(windowController.window)

        // 3. tap Done
        window.performClose(nil)

        // 4. return to popup
        delegate.perform(Selector(("togglePopover:")), with: NSButton())

        // If we get here without the process aborting, the sequence didn't crash.
        XCTAssertTrue(true)
    }

    /// Guards against a regression opposite to the crash fix: disabling NSHostingController's
    /// automatic sizing (as AppDelegate now does for the popover's hosting controller) must not
    /// leave the window at a degenerate (zero/tiny) size — MenuView's own TrayResizer/
    /// WindowHeightSetter pipeline (independent of NSHostingController.sizingOptions) must still
    /// drive it to a real, content-sized frame. Hosts MenuView directly in a plain window,
    /// bypassing NSPopover/the status item entirely — `swift test`'s process has no real
    /// menu-bar/window-server context for NSPopover.show() to size against.
    func testMenuViewStillSizesItsWindowWithAutomaticSizingDisabled() throws {
        let model = sandbox.model()
        let vc = NSHostingController(rootView: MenuView(model: model))
        vc.sizingOptions = []   // mirrors AppDelegate.setupStatusItem's fix
        let window = NSWindow(contentViewController: vc)
        window.makeKeyAndOrderFront(nil)

        // Let TrayResizer's viewDidMoveToWindow / SwiftUI's first layout + PreferenceKey pass run.
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        XCTAssertGreaterThan(window.frame.width, 100, "MenuView's window collapsed to a degenerate width")
        XCTAssertGreaterThan(window.frame.height, 100, "MenuView's window collapsed to a degenerate height")

        window.close()
    }
}

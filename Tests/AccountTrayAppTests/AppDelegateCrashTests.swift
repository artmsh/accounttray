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
    /// drive it to a real, content-sized frame.
    ///
    /// **This hosts MenuView in a plain NSWindow, so it does NOT cover the NSPopover path that
    /// #23 actually failed on** — `swift test`'s process has no window-server context, so
    /// NSPopover.show() no-ops and its content view controller's view never gets a window.
    /// `testPopoverIsGivenAContentSizeBeforeItIsEverShown` covers the popover's own size; the
    /// rendered popover can only be confirmed live (wiki: "Verifying the popover live").
    ///
    /// The old assertions here were `width > 100` / `height > 100`, which pass at the broken
    /// 250x258 from #23 — the guard was live through the whole regression and never fired. Pinned
    /// to the exact declared width and the real floor instead.
    func testMenuViewStillSizesItsWindowWithAutomaticSizingDisabled() throws {
        let model = sandbox.model()
        let vc = NSHostingController(rootView: MenuView(model: model))
        vc.sizingOptions = []   // mirrors AppDelegate.setupStatusItem's fix
        let window = NSWindow(contentViewController: vc)
        window.makeKeyAndOrderFront(nil)

        // Let TrayResizer's viewDidMoveToWindow / SwiftUI's first layout + measurement pass run.
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))

        XCTAssertEqual(window.contentLayoutRect.width, Tray.popWidth, accuracy: 0.5,
                       "MenuView's window is not at the declared popover width")
        // Not an exact height: the list height is capped against NSScreen.main, so the exact value
        // depends on the machine. The floor is what #23 broke through.
        XCTAssertGreaterThanOrEqual(window.contentLayoutRect.height,
                                    MenuView.headerHeight + Tray.popMinListHeight,
                                    "MenuView's window is below its own minimum list height")

        window.close()
    }

    /// #23: the popover rendered ~250x258 pt, below MenuView's own 362x303.5 floor in both axes,
    /// because `menuVC.sizingOptions = []` (the 2ddf93b crash fix, which must stay) stops
    /// NSHostingController publishing a preferredContentSize and nothing set `pop.contentSize` —
    /// NSPopover had no size of its own to honour.
    ///
    /// Read after `setupStatusItem()` and without showing anything: `pop.contentSize` is the one
    /// value in this path that is meaningful in a process with no window server.
    func testPopoverIsGivenAContentSizeBeforeItIsEverShown() throws {
        let delegate = sandbox.appDelegate()
        delegate.applicationDidFinishLaunching(
            Notification(name: NSApplication.didFinishLaunchingNotification))

        // Same Mirror trick the settings-window test uses: `popover` is private and there is no
        // reason to widen it just for a test.
        let popAny = Mirror(reflecting: delegate).children.first { $0.label == "popover" }?.value
        let pop = try XCTUnwrap(popAny as? NSPopover, "AppDelegate never built a popover")

        assertPopoverSize(pop, "as seeded by setupStatusItem")
        // And again once the run loop has drained: onContentSize hops through
        // DispatchQueue.main.async, so the value read above is the seed and this one is whatever
        // the view's own layout settled on. Both have to clear the floor — asserting only the
        // first would be asserting a transient.
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        assertPopoverSize(pop, "after MenuView reported its own size")
    }

    /// Deliberately not an equality against `MenuView.contentSize()`: that default is the seed
    /// (groupsH = popInitialListHeight), while the settled value depends on how tall the account
    /// list actually measures — with this sandbox's empty model it floors to popMinListHeight.
    /// The width is exact and the height floor is the thing #23 broke through; both are
    /// independent of the machine and of when the run loop drains.
    private func assertPopoverSize(_ pop: NSPopover, _ stage: String) {
        XCTAssertEqual(pop.contentSize.width, Tray.popWidth, accuracy: 0.5,
                       "NSPopover is not at the declared popover width \(stage)")
        XCTAssertGreaterThanOrEqual(pop.contentSize.height,
                                    MenuView.headerHeight + Tray.popMinListHeight,
                                    "NSPopover's height is below MenuView's own floor \(stage)")
    }
}

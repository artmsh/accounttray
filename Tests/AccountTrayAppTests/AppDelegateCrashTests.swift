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

        // Reach the settings NSWindow via the private settingsController to close it the way the
        // red button does — triggers windowWillClose. Done reaches performClose only through
        // WindowPanel's onDone; `testDoneClosesSettingsAndRestoresAccessoryPolicy` drives it.
        let mirror = Mirror(reflecting: delegate)
        let controllerAny = mirror.children.first { $0.label == "settingsController" }?.value
        let windowController = try XCTUnwrap(controllerAny as? NSWindowController)
        let window = try XCTUnwrap(windowController.window)

        // 3. close Settings
        window.performClose(nil)

        // 4. return to popup
        delegate.perform(Selector(("togglePopover:")), with: NSButton())

        // If we get here without the process aborting, the sequence didn't crash.
        XCTAssertTrue(true)
    }

    /// #33: Done called SwiftUI's `dismiss()`, reported as a silent no-op in the AppKit NSWindow
    /// Settings is hosted in. Clicks the rendered Done button (the in-process AX tree is empty, so
    /// a mouse event at its spot in the header), so the test goes through SettingsView's own
    /// Button. Here `dismiss()` does close the window, which a closed window alone cannot tell
    /// apart from the fix — so the delegate's onDone is wrapped and must be the thing that ran.
    func testDoneClosesSettingsAndRestoresAccessoryPolicy() throws {
        let delegate = sandbox.appDelegate()
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        delegate.openSettings(mode: .settings)
        XCTAssertEqual(NSApp.activationPolicy(), .regular)

        let window = try XCTUnwrap(settingsController(of: delegate)?.window)
        let host = try XCTUnwrap(window.contentViewController as? NSHostingController<WindowPanel>,
                                 "Settings window is not hosting WindowPanel")
        XCTAssertTrue(window.isVisible)
        var doneRan = false
        let delegateDone = host.rootView.onDone
        host.rootView = WindowPanel(model: delegate.model, onDone: { doneRan = true; delegateDone() })

        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        click(window, atTopTrailingInset: CGSize(width: 30, height: 20))   // "Done"
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        XCTAssertTrue(doneRan, "Done did not call the onDone WindowPanel passed down")

        XCTAssertFalse(window.isVisible, "Done left the Settings window on screen")
        XCTAssertNil(settingsController(of: delegate), "windowWillClose never ran for Done")
        XCTAssertEqual(NSApp.activationPolicy(), .accessory, "Done left the Dock icon up")
    }

    /// #26: a reopen fell through to SwiftUI, which showed the only scene the App declares — the
    /// empty 900x450 placeholder Settings window. The delegate must claim the reopen and leave no
    /// titled window behind.
    func testReopenShowsNoWindow() {
        let delegate = sandbox.appDelegate()
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        let before = Set(visibleTitledWindows().map(ObjectIdentifier.init))

        XCTAssertFalse(delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false),
                       "reopen handed back to AppKit/SwiftUI, which shows the placeholder scene")
        XCTAssertFalse(delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: true))
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))

        let opened = visibleTitledWindows().filter { !before.contains(ObjectIdentifier($0)) }
        XCTAssertEqual(opened.map(\.title), [], "reopen put a titled window on screen")
    }

    /// #26, the other path: whatever surfaces the placeholder scene's window (restoration, a
    /// reopen that slips past the delegate), it is closed when it takes key. Stands in for
    /// SwiftUI's window with one carrying the same identifier, and posts the notification by hand:
    /// whether AppKit posts it for a test-process window depends on the window server.
    func testPlaceholderSettingsWindowIsClosedWhenItTakesKey() {
        let delegate = launchedDelegate()
        let stray = strayWindow(title: "untitled")
        stray.identifier = NSUserInterfaceItemIdentifier(AppDelegate.placeholderSettingsWindowID)
        assertClosedOnKey(stray, delegate)
    }

    /// The identifier is unproven; the frame-autosave key is what the live defaults show. A
    /// subclass stands in for the name so the test never writes a frame into real defaults.
    func testPlaceholderMatchedOnlyByFrameAutosaveNameIsClosed() {
        final class AutosaveNamed: NSWindow {
            override var frameAutosaveName: NSWindow.FrameAutosaveName {
                AppDelegate.placeholderSettingsWindowID
            }
        }
        let delegate = launchedDelegate()
        let stray = AutosaveNamed(contentRect: NSRect(x: 0, y: 0, width: 900, height: 450),
                                  styleMask: [.titled, .closable], backing: .buffered, defer: false)
        stray.isReleasedWhenClosed = false
        stray.title = "untitled"
        XCTAssertNil(stray.identifier)
        assertClosedOnKey(stray, delegate)
    }

    func testPlaceholderMatchedOnlyByTitleIsClosed() {
        let delegate = launchedDelegate()
        let stray = strayWindow(title: AppDelegate.settingsWindowTitle)
        XCTAssertNil(stray.identifier)
        assertClosedOnKey(stray, delegate)
    }

    /// The real settings window shares the placeholder's title; the sweep must leave it alone.
    func testRealSettingsWindowIsNotTakenForThePlaceholder() throws {
        let delegate = launchedDelegate()
        delegate.openSettings(mode: .settings)
        let window = try XCTUnwrap(settingsController(of: delegate)?.window)
        XCTAssertEqual(window.title, AppDelegate.settingsWindowTitle)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertTrue(window.isVisible, "the sweep closed the real Settings window")
        window.performClose(nil)
    }

    /// Activation is one of the sweep's triggers: the live window is hidden from launch and what
    /// surfaces it is unknown.
    func testPlaceholderIsClosedWhenTheAppBecomesActive() {
        let delegate = launchedDelegate()
        let stray = strayWindow(title: AppDelegate.settingsWindowTitle)
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        XCTAssertFalse(stray.isVisible, "the placeholder Settings window stayed on screen")
        withExtendedLifetime(delegate) {}
    }

    private func launchedDelegate() -> AppDelegate {
        let delegate = sandbox.appDelegate()
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        return delegate
    }

    private func strayWindow(title: String) -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 450),
                         styleMask: [.titled, .closable], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.title = title
        w.orderFront(nil)
        return w
    }

    private func assertClosedOnKey(_ stray: NSWindow, _ delegate: AppDelegate,
                                   file: StaticString = #filePath, line: UInt = #line) {
        stray.orderFront(nil)
        XCTAssertTrue(stray.isVisible, file: file, line: line)
        NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: stray)
        XCTAssertFalse(stray.isVisible, "the placeholder Settings window stayed on screen",
                       file: file, line: line)
        withExtendedLifetime(delegate) {}
    }

    /// #26: v1's settings window left its frame under "NSWindow Frame settings"; launch drops that
    /// one key and nothing else.
    func testLaunchRemovesOnlyTheStaleV1FrameKey() {
        let delegate = sandbox.appDelegate()
        XCTAssertEqual(sandbox.removedDefaults, [])
        delegate.applicationDidFinishLaunching(Notification(name: NSApplication.didFinishLaunchingNotification))
        XCTAssertEqual(sandbox.removedDefaults, ["NSWindow Frame settings"])
    }

    /// A left click delivered straight to `window`, `inset` in from its content's top-right corner.
    private func click(_ window: NSWindow, atTopTrailingInset inset: CGSize) {
        let r = window.contentLayoutRect
        let p = NSPoint(x: r.maxX - inset.width, y: r.maxY - inset.height)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let e = NSEvent.mouseEvent(
                with: type, location: p, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1,
                pressure: type == .leftMouseDown ? 1 : 0) else { continue }
            window.sendEvent(e)
        }
    }

    private func settingsController(of delegate: AppDelegate) -> NSWindowController? {
        Mirror(reflecting: delegate).children.first { $0.label == "settingsController" }?.value
            as? NSWindowController
    }

    private func visibleTitledWindows() -> [NSWindow] {
        NSApp.windows.filter { $0.isVisible && $0.styleMask.contains(.titled) }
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

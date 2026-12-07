import AppKit
import SwiftUI
import Combine
import AccountTrayCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    let model: StatusModel
    /// `var` so tests can substitute a hermetic model (empty roots, no cache file) before
    /// opening the window — the default one scans the real home directory.
    var statsModel: StatsModel
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var settingsController: NSWindowController?
    private var statsController: NSWindowController?
    private var glanceCancellable: AnyCancellable?
    /// `nonisolated(unsafe)` only so `deinit` can remove them: it is written once, on the main
    /// actor, and `removeObserver` is thread-safe. Without the removal every test's delegate left
    /// its observers behind.
    nonisolated(unsafe) private var placeholderObservers: [NSObjectProtocol] = []

    /// The frame-autosave key of `AccountTrayApp`'s placeholder `Settings { EmptyView() }` scene
    /// ("NSWindow Frame com_apple_SwiftUI_Settings_window" in the app's defaults). That it is also
    /// the window's `identifier` is unproven, so matching does not rely on either alone.
    static let placeholderSettingsWindowID = "com_apple_SwiftUI_Settings_window"
    /// The placeholder's title — the same title the real settings window carries, which is why a
    /// title match must exclude `settingsController`'s window.
    static let settingsWindowTitle = "AccountTray Settings"

    /// Links that arrived before `applicationDidFinishLaunching` built the status item — a cold
    /// launch by URL delivers the URL first. Replayed once there is a popover to show.
    private var pendingLinks: [URL] = []
    private var launched = false

    /// Frame key the v1 settings window saved under; nothing reads it any more.
    static let staleDefaultsKeys = ["NSWindow Frame settings"]
    /// Deletes one key from the app's defaults. Injected: `UserDefaults(suiteName:)` still writes
    /// a plist under the real `~/Library/Preferences`, so tests pass a recorder instead.
    private let removeDefault: (String) -> Void

    /// Unit tests never touch the real defaults domain.
    static var standardRemoveDefault: (String) -> Void {
        AppEnv.isHermetic ? { _ in } : { UserDefaults.standard.removeObject(forKey: $0) }
    }

    /// The snapshot updater's `update.log`; injected so tests read a fixture, not the real home.
    private let updateLogURL: URL

    /// What `NSApplicationDelegateAdaptor` calls in the real app.
    override convenience init() {
        self.init(model: StatusModel(), statsModel: StatsModel())
    }

    /// Tests hand in their own models. `applicationDidFinishLaunching` starts `model` — config load,
    /// vault migration, and a refresh across every provider — so a delegate whose model was swapped
    /// only *after* launch has already run all of that against the real defaults.
    init(model: StatusModel, statsModel: StatsModel,
         removeDefault: @escaping (String) -> Void = AppDelegate.standardRemoveDefault,
         updateLogURL: URL = AppEnv.updateLogURL) {
        self.model = model
        self.statsModel = statsModel
        self.removeDefault = removeDefault
        self.updateLogURL = updateLogURL
        super.init()
    }

    deinit { placeholderObservers.forEach(NotificationCenter.default.removeObserver) }

    /// Registered here, not in `applicationDidFinishLaunching`: when a URL is what launches the
    /// app, its Get URL event is dispatched between the two, and a handler installed later misses
    /// it. Only `kInternetEventClass/kAEGetURL` is claimed — the quit event stays AppKit's, which
    /// is what lets `applicationShouldTerminate` read it as the current event for the quit log.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSAppleEventManager.shared().setEventHandler(
            self, andSelector: #selector(handleGetURL(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Ignoring SIGINT/SIGTERM in a test process would leave `swift test` un-interruptible, and
        // a signal would append to the user's real quit.log.
        if !AppEnv.isHermetic {
            QuitLog.installSignalHandlers()
            QuitLog.startWatchingActivations()
        }
        Self.staleDefaultsKeys.forEach(removeDefault)
        AppEnv.seedUITestAccountsIfRequested()
        model.start()
        setupStatusItem()
        suppressPlaceholderSettingsWindow()
        // QA seam: bring up the usage window without the menu-bar dance, so the real app (not
        // just unit tests) can be exercised on the surface where AppKit sizing bugs show up.
        if CommandLine.arguments.contains("--open-stats") { openStats() }
        launched = true
        let queued = pendingLinks
        pendingLinks = []
        // Next turn: the fresh status button has no on-screen frame yet to anchor a popover to.
        if !queued.isEmpty { DispatchQueue.main.async { queued.forEach(self.open) } }
    }

    // MARK: - accounttray:// links (#34)

    @objc private func handleGetURL(_ event: NSAppleEventDescriptor,
                                    withReplyEvent reply: NSAppleEventDescriptor) {
        guard let s = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              var components = URLComponents(string: s) else {
            NSLog("AccountTray: ignoring Get URL event without a usable URL")
            return
        }
        if AppEnv.isUITesting, components.scheme == "accounttray-qa" { components.scheme = DeepLink.scheme }
        guard let url = components.url else { return }
        if launched { open(url) } else { pendingLinks.append(url) }
    }

    /// Routes one link. Anything that does not parse is logged and dropped — a link comes from
    /// outside the app, so there is no one to show an error to but the log.
    func open(_ url: URL) {
        let link: DeepLink
        do { link = try DeepLink.parse(url) } catch {
            NSLog("AccountTray: ignoring %@: %@", url.absoluteString, String(describing: error))
            return
        }
        switch link {
        case .popover:
            togglePopover(nil)
        case .refresh:
            model.refreshAndToast()
        case .stats(let rescan):
            openStats()
            // openStats already started a first scan if none had run; a rescan on top of that
            // would just cancel and restart it.
            if rescan, !statsModel.isScanning { statsModel.refresh() }
        case .settings:
            openSettings(mode: .settings)
        case .add(let provider):
            openSettings(mode: .add, provider: provider)
        case .switchAccount(let provider, let email):
            // Never a silent swap: stage the same confirmation "Use" raises, and put the popover
            // up so it can be answered. What cannot be staged is said in a toast there instead.
            guard let target = DeepLink.account(provider: provider, email: email,
                                                in: model.config.accounts) else {
                NSLog("AccountTray: switch link names no configured account %@:%@",
                      provider.rawValue, email)
                model.flash("No \(ProviderInfo.of(provider).name) account \(email)",
                            icon: "xmark", color: .red)
                showPopover()
                return
            }
            if let pending = model.confirmTarget, pending != target {
                // A link must not retarget a confirmation the user may be about to click.
                model.flash("Answer the pending switch to \(pending.email) first",
                            icon: "xmark", color: .red)
            } else if model.isActive(target) {
                model.flash("\(target.email) is already active")
            } else if target.isRouterOwned && !model.canSwitch(target) {
                model.flash("\(target.email) is refreshed by switchyard, which is not configured here",
                            icon: "xmark", color: .red)
            } else if !model.canSwitch(target) {
                model.flash("\(ProviderInfo.of(provider).name) accounts cannot be switched",
                            icon: "xmark", color: .red)
            } else {
                model.requestSwitch(target)
            }
            showPopover()
        }
    }

    /// Shows the popover without the toggle's close half: a link asking to show something must
    /// not hide it because it happened to be up already.
    private func showPopover() {
        guard let pop = popover, !pop.isShown else { return }
        togglePopover(nil)
    }

    // Defensive: this is an accessory/LSUIElement app that must stay resident via the status item
    // even with no windows open, so closing Settings must never be able to quit it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// A reopen (a second `open`, a Finder/Launchpad click, a login-item relaunch racing the
    /// running instance) otherwise falls through to SwiftUI, which shows the app's only scene: the
    /// empty 900x450 placeholder Settings window (#26). There is nothing to reopen but the popover.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        closePlaceholderSettingsWindows()
        if let pop = popover, !pop.isShown, let button = statusItem?.button { togglePopover(button) }
        return false
    }

    /// The placeholder scene exists only so the `App` has a body; it must never be on screen. The
    /// scene modifiers that would say so (`restorationBehavior`, `defaultLaunchBehavior`) need
    /// macOS 15 and the target is 13, so any path that still surfaces it is caught here. Live
    /// (2026-09-25) the window exists hidden from launch and a reopen did not show it, so the
    /// trigger is unknown: sweep at launch, once more on the next turn, when the app activates,
    /// and whenever any window comes on screen or takes key.
    private func suppressPlaceholderSettingsWindow() {
        closePlaceholderSettingsWindows()
        DispatchQueue.main.async { [weak self] in self?.closePlaceholderSettingsWindows() }
        let names = [NSWindow.didBecomeKeyNotification, NSWindow.didBecomeMainNotification,
                     NSWindow.didChangeOcclusionStateNotification,
                     NSApplication.didBecomeActiveNotification]
        placeholderObservers.forEach(NotificationCenter.default.removeObserver)
        placeholderObservers = names.map { name in
            // Re-scans NSApp.windows rather than acting on `note.object`: the notification is not
            // Sendable, and the scan is a handful of windows.
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.closePlaceholderSettingsWindows() }
            }
        }
    }

    private func closePlaceholderSettingsWindows() {
        let own = settingsController?.window
        NSApp.windows
            .filter { Self.isPlaceholderSettingsWindow($0, settingsWindow: own) && $0.isVisible }
            .forEach { $0.close() }
    }

    /// Any one marker is enough; the title alone would also match `settingsWindow`, the real
    /// settings window, so that one is never the placeholder.
    static func isPlaceholderSettingsWindow(_ w: NSWindow, settingsWindow: NSWindow?) -> Bool {
        if w.identifier?.rawValue == placeholderSettingsWindowID { return true }
        if w.frameAutosaveName == placeholderSettingsWindowID { return true }
        return w.title == settingsWindowTitle && w !== settingsWindow
    }

    private func setupStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        guard let button = statusItem?.button else { return }

        button.image = gaugeImage()
        button.imagePosition = .imageOnly
        button.setAccessibilityIdentifier("statusbar.item")
        button.action = #selector(togglePopover)
        button.target = self

        glanceCancellable = model.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateButton(self.model.glances)
            }

        let pop = NSPopover()
        let menuVC = NSHostingController(
            rootView: MenuView(model: model,
                               onOpenPanel: { [weak self] mode in self?.openSettings(mode: mode) },
                               onSignInAgain: { [weak self] p in self?.openSettings(mode: .add, provider: p) },
                               onOpenStats: { [weak self] in self?.openStats() },
                               onContentSize: { [weak pop] size in
                                   // Hop to the next main-loop turn: the report comes out of a
                                   // SwiftUI update, and resizing the popover inside that pass is
                                   // a resize driven from within a layout pass (2ddf93b).
                                   DispatchQueue.main.async {
                                       guard let pop, pop.contentSize != size else { return }
                                       pop.contentSize = size
                                       PopoverSizeLog.log("pop.contentSize <- \(PopoverSizeLog.fmt(size))")
                                   }
                               })
        )
        // MenuView already drives its own size via TrayResizer/WindowHeightSetter (needed to grow
        // the popover with account-row content — see 8499b02). Leaving NSHostingController's
        // default automatic sizing (.preferredContentSize) on top of that gives the popover's
        // window two independent resize drivers fighting over the same frame on every relayout —
        // the same 'already had more Update Constraints in Window passes than there are views in
        // the window' recursion fixed for the Settings window in 2ddf93b, just here on the
        // popover's window instead. Disabling it here removes the second driver.
        menuVC.sizingOptions = []
        pop.contentViewController = menuVC
        // …but with automatic sizing off, NSHostingController never publishes a
        // preferredContentSize either, and nothing else was ever setting pop.contentSize — so
        // NSPopover had no size of its own and fell back to something far below MenuView's own
        // floor: #23 measured 250x258 pt against a declared 362x303.5, clipping every row on both
        // sides. Seed it here, synchronously, with the same number MenuView lays out with, and let
        // onContentSize keep it current as the account list grows.
        //
        // Deliberately NOT also setting menuVC.preferredContentSize: NSPopover derives contentSize
        // from it, so writing both would be two hints for one frame — the two-drivers mistake this
        // file already carries two fixes for.
        //
        // TrayResizer keeps driving the popover's window (it only gained logging). It is not
        // redundant on the evidence available: the
        // popover renders below MenuView's floor in both axes, which means either TrayResizer never
        // reaches the popover's window or NSPopover overrides it afterwards, and those two branches
        // cannot be told apart without a live probe (PopoverSizeLog prints both sides). Dropping
        // the incumbent driver on the theory that the new one supersedes it is what caused
        // recurrence 3 (fd1a73f).
        pop.contentSize = MenuView.contentSize()
        PopoverSizeLog.log("pop.contentSize seeded \(PopoverSizeLog.fmt(pop.contentSize))")
        pop.behavior = .transient
        pop.animates = false
        popover = pop
    }

    /// The item is image-only in both states: the glance is a bar now, so there is no title to set
    /// and no second width driver fighting the `variableLength` item. The reading the bars replaced
    /// moves to the tooltip and the accessibility label, where it is still reachable.
    private func updateButton(_ glances: [StatusModel.Glance]) {
        guard let button = statusItem?.button else { return }
        button.attributedTitle = NSAttributedString(string: "")
        button.imagePosition = .imageOnly
        // A stalled snapshot updater (#36) rides along in the tooltip only: it fails closed, and a
        // transient Forgejo outage is not worth a notification. One ≤16 KB tail read per refresh.
        let updates = UpdateLogHealth.read(updateLogURL).summary
        let rows = glances.compactMap { g in
            StatusBarGlyph.Mark.of(g.provider).map {
                StatusBarGlyph.Row(mark: $0, segments: g.segments)
            }
        }
        guard !rows.isEmpty else {
            button.image = gaugeImage()
            button.toolTip = Self.toolTip(reading: nil, updates: updates)
            button.setAccessibilityLabel("AccountTray")
            return
        }
        button.image = StatusBarGlyph.image(rows)
        // Named per row: two anonymous bars would leave the tooltip saying which is which and the
        // accessibility label not saying it at all.
        let reading = glances
            .map { "\(ProviderInfo.of($0.provider).name) \($0.text)" }
            .joined(separator: " · ")
        button.toolTip = Self.toolTip(reading: reading, updates: updates)
        button.setAccessibilityLabel(reading)
    }

    /// The glance reading, then the updater line on a line of its own when there is one.
    static func toolTip(reading: String?, updates: String?) -> String? {
        let lines = [reading, updates].compactMap { $0 }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    /// Test seam: the status button's current tooltip, after a fresh `updateButton`.
    func refreshedStatusToolTip() -> String? {
        updateButton(model.glances)
        return statusItem?.button?.toolTip
    }

    private func gaugeImage() -> NSImage {
        let sz: CGFloat = 16
        let img = NSImage(size: NSSize(width: sz, height: sz))
        img.lockFocus()
        let s: CGFloat = sz / 16
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.setLineCap(.round)
            NSColor.black.setStroke()
            NSColor.black.setFill()
            let lw = 1.6 * s
            ctx.setLineWidth(lw)
            let cx = 8 * s, cy = 5 * s, r = 5.5 * s
            ctx.addArc(center: CGPoint(x: cx, y: cy), radius: r,
                       startAngle: .pi, endAngle: 0, clockwise: true)
            ctx.strokePath()
            ctx.setLineWidth(lw * 1.05)
            ctx.move(to: CGPoint(x: 8 * s, y: 7.5 * s))
            ctx.addLine(to: CGPoint(x: 11 * s, y: 9.9 * s))
            ctx.strokePath()
            let d = 1.2 * s
            ctx.fillEllipse(in: CGRect(x: cx - d / 2, y: 7.4 * s - d / 2, width: d, height: d))
        }
        img.unlockFocus()
        img.isTemplate = true
        return img
    }

    @objc private func togglePopover(_ sender: NSStatusBarButton?) {
        guard let pop = popover, let button = statusItem?.button else { return }
        if pop.isShown {
            pop.performClose(sender)
        } else {
            pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            // Without this, the popover's window isn't key yet when it first appears (this is an
            // accessory/LSUIElement app), so the *first* real click inside it — e.g. tapping "+"
            // — is consumed activating the window instead of being delivered to SwiftUI as a tap.
            NSApp.activate(ignoringOtherApps: true)
            pop.contentViewController?.view.window?.makeKey()
            logPopoverSize(pop, "after show")
            // Again once the run loop has settled: NSPopover does its own sizing pass after show(),
            // and the whole point of this instrumentation is to catch a value being overwritten
            // between the two.
            DispatchQueue.main.async { [weak pop] in
                guard let pop else { return }
                self.logPopoverSize(pop, "after show (settled)")
            }
        }
    }

    /// Everything needed to tell the two candidate causes of #23 apart in a single live run:
    /// what NSPopover thinks its size is, what the hosting view would size itself to
    /// (`fittingSize` — with `sizingOptions = []` this is what NSPopover may fall back on), and
    /// what the popover's window actually ended up with. Silent unless the debug flag is set.
    private func logPopoverSize(_ pop: NSPopover, _ stage: String) {
        guard PopoverSizeLog.isEnabled else { return }
        let view = pop.contentViewController?.view
        PopoverSizeLog.log("\(stage): pop.contentSize=\(PopoverSizeLog.fmt(pop.contentSize)) "
            + "fittingSize=\(view.map { PopoverSizeLog.fmt($0.fittingSize) } ?? "n/a") "
            + "viewFrame=\(view.map { PopoverSizeLog.fmt($0.frame.size) } ?? "n/a") "
            + "windowContentLayoutRect=\(view?.window.map { PopoverSizeLog.fmt($0.contentLayoutRect.size) } ?? "no window")")
    }

    /// `provider` preselects the add panel's provider; only a deep link passes one.
    func openSettings(mode: StatusModel.WindowMode, provider: ProviderID? = nil) {
        switch mode {
        case .add:      model.showAddPanel(preset: provider)
        case .settings: model.addPreset = nil; model.windowMode = .settings
        }
        NSApp.setActivationPolicy(.regular)
        if settingsController == nil {
            // Done goes through performClose, like the red button, so windowWillClose restores the
            // accessory policy. SwiftUI's dismiss() was reported a no-op in an AppKit window (#33).
            let vc = NSHostingController(rootView: WindowPanel(
                model: model,
                onDone: { [weak self] in self?.settingsController?.window?.performClose(nil) }))
            let window = NSWindow(contentViewController: vc)
            window.title = Self.settingsWindowTitle
            window.styleMask = [.titled, .closable]
            window.delegate = self
            // Stop NSHostingController's automatic content-driven window resize: it re-invokes
            // windowDidLayout -> updateAnimatedWindowSize -> setFrame on every SwiftUI relayout,
            // and on a non-resizable window that can recurse past AppKit's re-entrancy budget and
            // crash with "already had more Update Constraints in Window passes than there are
            // views in the window" on first show. We size the window ourselves instead.
            vc.sizingOptions = []
            let fixedSize = NSSize(width: Tray.popWidth, height: 440)
            window.contentMinSize = fixedSize
            window.contentMaxSize = fixedSize
            window.setContentSize(fixedSize)
            settingsController = NSWindowController(window: window)
        }
        settingsController?.showWindow(nil)
        settingsController?.window?.makeKeyAndOrderFront(nil)
        if #available(macOS 14, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
    }

    /// Global usage stats. Its own window rather than a third `WindowMode`: the settings window
    /// is pinned to the popover width and a fixed height, which a stats table cannot live in.
    func openStats() {
        NSApp.setActivationPolicy(.regular)
        if statsController == nil {
            let vc = NSHostingController(rootView: StatsView(model: statsModel))
            let window = NSWindow(contentViewController: vc)
            window.title = "AccountTray Usage"
            window.styleMask = [.titled, .closable, .resizable, .miniaturizable]
            window.delegate = self
            window.identifier = NSUserInterfaceItemIdentifier("stats")
            // Same reason as the settings window: NSHostingController's automatic content-driven
            // resize recurses through windowDidLayout on every relayout. We size once and let the
            // user resize from there (min only — a fixed min == max would make it unresizable).
            vc.sizingOptions = []
            window.contentMinSize = NSSize(width: 520, height: 420)
            window.setContentSize(NSSize(width: 620, height: 640))
            window.center()
            statsController = NSWindowController(window: window)
        }
        statsController?.showWindow(nil)
        statsController?.window?.makeKeyAndOrderFront(nil)
        if #available(macOS 14, *) { NSApp.activate() } else { NSApp.activate(ignoringOtherApps: true) }
        statsModel.loadIfNeeded()
    }

    /// The app leaves no crash log when another process simply *asks* it to quit (an
    /// `osascript … quit` hits every instance by name), which from the outside is
    /// indistinguishable from a crash: the menu-bar icon is just gone. Record who asked.
    ///
    /// This has to run here, not in `applicationWillTerminate`: the quit Apple event is still the
    /// current event while AppKit asks whether it may terminate, and is gone by the time the app
    /// actually tears down.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !AppEnv.isHermetic else { return .terminateNow }
        let event = NSAppleEventManager.shared().currentAppleEvent
        QuitLog.record(QuitLog.reason(event: event)
                       + " — " + QuitLog.context(senderPID: QuitLog.senderPID(event: event)))
        return .terminateNow
    }

    nonisolated func windowWillClose(_ notification: Notification) {
        // Only the closing window's identity crosses the isolation boundary; `Notification`
        // itself is not Sendable.
        let closing = (notification.object as AnyObject?).map(ObjectIdentifier.init)
        MainActor.assumeIsolated {
            func isClosing(_ w: NSWindow?) -> Bool {
                guard let w, let closing else { return false }
                return ObjectIdentifier(w) == closing
            }
            if isClosing(statsController?.window) { statsController = nil }
            if isClosing(settingsController?.window) { settingsController = nil }
            // Only drop back to accessory once no app window is left standing.
            let stillOpen = [settingsController?.window, statsController?.window]
                .compactMap { $0 }.contains { $0.isVisible && !isClosing($0) }
            if !stillOpen { NSApp.setActivationPolicy(.accessory) }
        }
    }
}

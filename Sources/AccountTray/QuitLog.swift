import AppKit
import Darwin

/// Records why the app went away, so a menu-bar icon that vanished can be explained after the
/// fact. The app has no window to report from and leaves no crash log when it is *asked* to quit,
/// so "it crashed" and "another process sent it a quit" look identical from the outside.
///
/// Appends one line per termination to `~/Library/Application Support/AccountTray/quit.log`,
/// naming the sender when the quit arrived as an Apple event (`keySenderPIDAttr` carries the
/// requesting process).
enum QuitLog {
    /// Not `~/Library/Logs`: that directory is swept. `~/Library/Logs/AccountTray` was deleted
    /// and recreated on 2026-09-20 at 15:38 (`btime`), taking a morning's worth of quit lines
    /// with it, and `~/Library/Logs/CrashReporter` went the same way five minutes later — some
    /// disk cleaner treats the whole tree as disposable. This log exists to be read days after
    /// the event it records, so it has to outlive a cleaner run. Application Support via
    /// `FileManager`, matching `AlertStateStore`, the app's only other on-disk writer.
    static var fileURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AccountTray/quit.log")
    }

    /// The wording that lands in the log: an external quit names its sender, anything else is
    /// the app quitting itself. Split from the descriptor so the classification is testable —
    /// `keySenderPIDAttr` can only be read off an event AppKit actually received.
    static func reason(isQuitEvent: Bool, senderPID: pid_t?,
                       senderName: (pid_t) -> String? = processName) -> String {
        guard isQuitEvent else { return "in-app (Quit button or ⌘Q)" }
        guard let senderPID else { return "Apple event from an unidentified sender" }
        return "Apple event from \(senderName(senderPID) ?? "unknown") (pid \(senderPID))"
    }

    static func reason(event: NSAppleEventDescriptor?) -> String {
        reason(isQuitEvent: event?.eventID == kAEQuitApplication,
               senderPID: event?.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value)
    }

    // MARK: - Why the sender sent it

    /// Naming the sender turned out not to settle the question that matters: whether a *person*
    /// clicked quit in that app, or one of its background timers did. The obvious tell — AppKit's
    /// `trackMouse send action on mouseUp` in the unified log — only exists for AppKit apps; a
    /// SwiftUI menu-bar app leaves no click trace at all, so its absence proves nothing.
    ///
    /// What a person cannot avoid leaving is an *activation*: clicking an app's panel brings it to
    /// the front. So keep a short trail of who came forward, and print it against the moment of the
    /// quit. "Vorssaint −1.4s" means someone was in Vorssaint when it happened; a trail with no
    /// sign of the sender means the quit came from a timer while the user was elsewhere.
    struct Activation {
        let name: String
        let at: Date
    }

    static let activationTrailLimit = 8
    @MainActor private(set) static var activations: [Activation] = []
    @MainActor private static var activationObserver: (any NSObjectProtocol)?
    /// Set by `startWatchingActivations`, so the log can say how long this instance had been up.
    @MainActor private(set) static var launchedAt = Date()

    @MainActor static func note(_ activation: Activation) {
        activations.append(activation)
        if activations.count > activationTrailLimit {
            activations.removeFirst(activations.count - activationTrailLimit)
        }
    }

    /// `NSWorkspace`'s own notification center, not `NotificationCenter.default` — app activation
    /// is only posted on the former. Replaces any earlier observer: tests launch the delegate more
    /// than once per process, and a second observer would note every activation twice.
    @MainActor static func startWatchingActivations() {
        launchedAt = Date()
        let center = NSWorkspace.shared.notificationCenter
        if let activationObserver { center.removeObserver(activationObserver) }
        activationObserver = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let name = app?.localizedName ?? app?.bundleIdentifier ?? "unknown"
            MainActor.assumeIsolated { QuitLog.note(Activation(name: name, at: Date())) }
        }
    }

    /// Newest first, each stamped with how long before the quit it happened.
    static func trail(_ activations: [Activation], now: Date) -> String {
        guard !activations.isEmpty else { return "none seen" }
        return activations.reversed()
            .map { "\($0.name) −\(String(format: "%.1f", now.timeIntervalSince($0.at)))s" }
            .joined(separator: ", ")
    }

    /// Split from the live AppKit lookups so the formatting is testable — `frontmostApplication`
    /// and the window list can only be read from a running app.
    static func context(frontmost: String?, senderActive: Bool?, windows: Int,
                        uptime: TimeInterval, trail: String) -> String {
        var parts = ["frontmost=\(frontmost ?? "none")"]
        if let senderActive { parts.append("senderActive=\(senderActive ? "yes" : "no")") }
        parts.append("windows=\(windows)")
        parts.append("uptime=\(Int(uptime.rounded()))s")
        parts.append("activations: \(trail)")
        return parts.joined(separator: "; ")
    }

    /// The live reading, for the one call site that has a real NSApplication behind it.
    @MainActor static func context(senderPID: pid_t?, now: Date = Date()) -> String {
        context(frontmost: NSWorkspace.shared.frontmostApplication?.localizedName,
                senderActive: senderPID.flatMap { NSRunningApplication(processIdentifier: $0)?.isActive },
                // `canBecomeMain` excludes the status item's own window and the popover's, which
                // are always there — leaving the count meaning "Settings/Usage windows open",
                // which is what an AutoQuit-style "last window closed" rule would be reacting to.
                windows: NSApp?.windows.filter { $0.isVisible && $0.canBecomeMain }.count ?? 0,
                uptime: now.timeIntervalSince(launchedAt),
                trail: trail(activations, now: now))
    }

    /// The sender PID again, separately from `reason`, because the context lookup needs it too.
    static func senderPID(event: NSAppleEventDescriptor?) -> pid_t? {
        guard event?.eventID == kAEQuitApplication else { return nil }
        return event?.attributeDescriptor(forKeyword: keySenderPIDAttr)?.int32Value
    }

    /// The sender is usually a command-line tool (`osascript`, a script runner), which
    /// `NSRunningApplication` does not know about — ask the kernel for the executable name.
    static func processName(_ pid: pid_t) -> String? {
        if let app = NSRunningApplication(processIdentifier: pid)?.localizedName { return app }
        var buf = [CChar](repeating: 0, count: 4096)
        guard proc_name(pid, &buf, UInt32(buf.count)) > 0 else { return nil }
        let name = String(cString: buf)
        return name.isEmpty ? nil : name
    }

    /// Local time with its UTC offset: the log is read against "the icon vanished around 15:55",
    /// and a UTC stamp would put a timezone conversion between the reader and that match.
    private static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ssZ"
        return f
    }()

    /// Kept alive for the process lifetime; main-actor isolated because installation and
    /// the handlers both run there.
    @MainActor private static var signalSources: [DispatchSourceSignal] = []

    /// A signalled death runs no delegate method — `applicationShouldTerminate` is never called
    /// and, unlike a crash, nothing lands in DiagnosticReports either, so an unrecorded SIGTERM
    /// is indistinguishable from the SIGKILL/jetsam case this log exists to separate out.
    /// The default disposition is suppressed so the dispatch source is the one that reacts.
    @MainActor static func installSignalHandlers() {
        for sig in [SIGTERM, SIGINT, SIGHUP] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler {
                record("killed by \(signalName(sig)) — some process signalled this one")
                exit(128 + sig)
            }
            src.resume()
            signalSources.append(src)
        }
    }

    static func signalName(_ sig: Int32) -> String {
        switch sig {
        case SIGTERM: return "SIGTERM"
        case SIGINT: return "SIGINT"
        case SIGHUP: return "SIGHUP"
        default: return "signal \(sig)"
        }
    }

    static func record(_ reason: String, to url: URL = fileURL, now: Date = Date()) {
        let stamp = stampFormatter.string(from: now)
        let line = "\(stamp) terminating — \(reason)\n"
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                 withIntermediateDirectories: true)
        guard let data = line.data(using: .utf8) else { return }
        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }
}

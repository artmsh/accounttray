import AppKit
import Darwin

/// Records why the app went away, so a menu-bar icon that vanished can be explained after the
/// fact. The app has no window to report from and leaves no crash log when it is *asked* to quit,
/// so "it crashed" and "another process sent it a quit" look identical from the outside.
///
/// Appends one line per termination to `~/Library/Logs/AccountTray/quit.log`, naming the sender
/// when the quit arrived as an Apple event (`keySenderPIDAttr` carries the requesting process).
enum QuitLog {
    static var fileURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/AccountTray/quit.log")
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

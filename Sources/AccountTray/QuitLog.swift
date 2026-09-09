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
        guard isQuitEvent else { return "in-app (Quit button, ⌘Q, or SIGTERM)" }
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

    static func record(_ reason: String, to url: URL = fileURL, now: Date = Date()) {
        let stamp = ISO8601DateFormatter().string(from: now)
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

import AppKit
import Foundation

/// Off unless `ACCOUNTTRAY_DEBUG_POPOVER_SIZE` is set in the environment.
///
/// The popover's size has now gone wrong four times (crash 2ddf93b, pinned-at-163.5 fd1a73f,
/// clipped-at-250 #23), and every diagnosis needed the same thing: **both sides of the transport**
/// printed next to each other — the size the view computed, the size the window driver applied and
/// achieved, and the size `NSPopover` ended up with. Measuring only the achieved size cannot tell
/// a bad measurement from a measurement lost in transit (see the "PreferenceKey does not escape a
/// ScrollView" wiki page). Keeping it in the shipping binary behind a flag means the next
/// recurrence is one relaunch from an answer instead of one more instrumented build.
///
///     ACCOUNTTRAY_DEBUG_POPOVER_SIZE=1 open -n "$PWD/AccountTray.app"
///     log stream --predicate 'eventMessage CONTAINS "popover-size"' --style compact
enum PopoverSizeLog {
    static let isEnabled = ProcessInfo.processInfo.environment["ACCOUNTTRAY_DEBUG_POPOVER_SIZE"] != nil

    static func log(_ message: @autoclosure () -> String) {
        guard isEnabled else { return }
        // "%@" with the string as an argument, never NSLog(msg): a message that happens to contain
        // a % sequence would otherwise be read as a printf format and print garbage.
        NSLog("%@", "accounttray popover-size: " + message())
    }

    static func fmt(_ s: CGSize) -> String { String(format: "%.1fx%.1f", s.width, s.height) }
}

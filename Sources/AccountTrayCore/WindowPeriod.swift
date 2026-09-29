import Foundation

/// What a `Window.label` says about the period it measures: how long the window is, and whether it
/// is scoped to one model.
///
/// One reading of the label for everything that has to interpret it — the popover's compact label
/// and detail title, the glance's pace length, the menu-bar gauge's choice of window. Each of those
/// used to run its own fuzzy `contains` match, and they disagreed: `contains("7")` swallowed
/// Claude's "7d Sonnet" and "7d Opus" into one "Weekly window", and "1d" fell through to a
/// first-number rule that made it one *hour*.
public struct WindowPeriod: Sendable, Equatable {
    public enum Length: Sendable, Equatable {
        case hours(Int)
        case day
        case week
        case month
    }

    /// Nil when the label names no length at all ("session") — callers keep their own fallback.
    public let length: Length?
    /// The model a window is limited to, as the label spells it ("Sonnet" in "7d Sonnet"), or nil
    /// for a window that meters the whole plan.
    public let scope: String?

    private static let lengthWords: Set<String> = [
        "hour", "hours", "hourly", "day", "days", "daily", "week", "weeks", "weekly",
        "month", "months", "monthly", "window",
    ]

    public init(label: String) {
        let tokens = label.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        let lower = tokens.map { $0.lowercased() }
        let length = Self.length(of: lower)
        self.length = length
        // Only a label that parsed as a window can carry a scope: an unknown label is not a
        // "model-scoped" anything, it is just unknown.
        var rest: [String] = []
        for t in tokens {
            if t.allSatisfy(\.isLetter) && !Self.lengthWords.contains(t.lowercased()) {
                rest.append(t)
            } else if Self.connectors.contains(t), let last = rest.last, !Self.connectors.contains(last) {
                rest.append(t)  // "Claude + GPT" (Antigravity's third-party pool, #38)
            }
        }
        while let last = rest.last, Self.connectors.contains(last) { rest.removeLast() }
        scope = length != nil && !rest.isEmpty ? rest.joined(separator: " ") : nil
    }

    /// Kept inside a scope only between two scope words, never leading or trailing.
    private static let connectors: Set<String> = ["+", "&", "/"]

    private static func length(of tokens: [String]) -> Length? {
        if tokens.contains(where: { $0.contains("month") || $0 == "1m" || $0 == "30d" }) { return .month }
        if tokens.contains(where: { $0.contains("week") || $0 == "1w" || $0 == "7d" }) { return .week }
        if tokens.contains(where: { $0.contains("day") || $0 == "daily" || $0 == "1d" || $0 == "24h" }) {
            return .day
        }
        // "5h", "5-hour", or "5 hour" — a count of hours, and only up to a day of them.
        for (i, t) in tokens.enumerated() {
            let digits = t.prefix(while: \.isNumber)
            guard let n = Int(digits), (1...24).contains(n) else { continue }
            let unit = t.dropFirst(digits.count)
            let next = i + 1 < tokens.count ? tokens[i + 1] : ""
            if unit == "h" || unit == "-hour" || unit == "-hours"
                || (unit.isEmpty && next.hasPrefix("hour")) {
                return n == 24 ? .day : .hours(n)
            }
        }
        return nil
    }

    public var seconds: TimeInterval? {
        switch length {
        case .hours(let n): return TimeInterval(n) * 3600
        case .day: return 86400
        case .week: return 7 * 86400
        case .month: return 30 * 86400
        case nil: return nil
        }
    }

    /// The popover's short form: "5h", "1d", "1w", "1m". Nil for an unknown label.
    public var compactLabel: String? {
        switch length {
        case .hours(let n): return "\(n)h"
        case .day: return "1d"
        case .week: return "1w"
        case .month: return "1m"
        case nil: return nil
        }
    }
}

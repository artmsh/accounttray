import Foundation

/// Menu-bar glance text: spent percentage plus a pace bracket.
///
/// The bracket compares what has been *spent* against what the elapsed share of the window
/// would predict: `expected - spent`, in percentage points. `15%[+5]` means a fifth of the
/// window is gone but only 15% of the quota is — 5 points of headroom against the clock.
/// `[-12]` means burning ahead of the clock. No reset time means no elapsed fraction, so the
/// bracket is dropped rather than guessed.
public enum GlanceFormat {
    /// Fallback length of the rolling window the glance tracks (Claude's 5-hour window).
    public static let defaultWindowSeconds: TimeInterval = 5 * 3600

    /// Window length implied by a provider's label ("5h", "1 week"), else `defaultWindowSeconds`.
    public static func windowSeconds(forLabel label: String) -> TimeInterval {
        let l = label.lowercased()
        if l.contains("week") || l.contains("1w") || l.contains("7d") { return 7 * 24 * 3600 }
        if let n = firstNumber(in: l), n > 0, n <= 24 { return n * 3600 }
        return defaultWindowSeconds
    }

    /// Elapsed share (0...1) of a window that resets at `resetsAt`, or nil when unknown.
    public static func elapsedFraction(resetsAt: Date?, windowSeconds: TimeInterval,
                                       now: Date = Date()) -> Double? {
        guard let resetsAt, windowSeconds > 0 else { return nil }
        let remaining = resetsAt.timeIntervalSince(now)
        return min(max(1 - remaining / windowSeconds, 0), 1)
    }

    /// "15%[+5]" — spent percent, then pace headroom in points. Bracket omitted without pace.
    public static func text(spentPercent: Double, elapsedFraction: Double?) -> String {
        let spent = Int(min(max(spentPercent, 0), 100).rounded())
        guard let e = elapsedFraction else { return "\(spent)%" }
        let delta = Int((min(max(e, 0), 1) * 100).rounded()) - spent
        return "\(spent)%[\(delta >= 0 ? "+" : "-")\(abs(delta))]"
    }

    private static func firstNumber(in s: String) -> Double? {
        var digits = ""
        for ch in s {
            if ch.isNumber { digits.append(ch) } else if !digits.isEmpty { break }
        }
        return Double(digits)
    }
}

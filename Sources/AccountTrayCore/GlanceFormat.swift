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

    /// Window length implied by a provider's label ("5h", "1 week", "30d"), else `defaultWindowSeconds`.
    public static func windowSeconds(forLabel label: String) -> TimeInterval {
        WindowPeriod(label: label).seconds ?? defaultWindowSeconds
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

    /// The three stretches of the menu-bar gauge, as fractions of the bar that always sum to 1.
    ///
    /// `[**---====]` — spend runs to `spent`, the clock's pace mark sits at `elapsed`, and the two
    /// are rarely equal. `lead` is the stretch both agree on, `gap` is the disagreement between
    /// them, and `tail` is what neither has reached. Which side the gap falls on is the whole
    /// signal, so it is reported rather than inferred from a sign: `aheadOfPace` means the gap is
    /// quota burnt faster than the clock (the alarming direction), otherwise it is unused headroom.
    ///
    /// Taking `min`/`max` rather than a signed difference is what keeps all three non-negative in
    /// both directions — a `elapsed - spent` bar goes negative the moment spending runs hot, which
    /// is exactly when the gauge has to stay readable.
    public struct Segments: Equatable {
        public let lead: Double
        public let gap: Double
        public let tail: Double
        public let aheadOfPace: Bool
        public init(lead: Double, gap: Double, tail: Double, aheadOfPace: Bool) {
            self.lead = lead; self.gap = gap; self.tail = tail; self.aheadOfPace = aheadOfPace
        }
    }

    /// No reset time means no pace mark: the bar degrades to spent-vs-remaining with an empty gap,
    /// rather than inventing a projection out of a window length nobody reported.
    public static func segments(spentPercent: Double, elapsedFraction: Double?) -> Segments {
        let s = min(max(spentPercent, 0), 100) / 100
        guard let e = elapsedFraction.map({ min(max($0, 0), 1) }) else {
            return Segments(lead: s, gap: 0, tail: 1 - s, aheadOfPace: false)
        }
        return Segments(lead: min(s, e), gap: abs(s - e), tail: 1 - max(s, e), aheadOfPace: s > e)
    }

    /// What one menu-bar row reads for one account: the window it speaks for, and that window's
    /// spend against the clock. `label` is the short form the tooltip names the window by.
    public struct Reading: Equatable {
        public let window: Window
        public let label: String
        public let spentPercent: Double
        public let text: String
        public let segments: Segments
    }

    /// The glance speaks for the account's *binding window* — the one that decides whether the
    /// account can serve — paced against that window's own length.
    ///
    /// - An exhausted window (≥ 100 %) wins. Of several, the one resetting last binds: the account
    ///   stays blocked until it rolls over.
    /// - `limitReached` (Codex's own verdict) fills the gauge even when no window reads 100 %.
    /// - Otherwise the most-used window; a tie goes to the shorter window, the one that moves first.
    /// - Model-scoped windows (Claude's "7d Sonnet", "7d Opus") only limit that model, so they are
    ///   passed over unless the account reports nothing else.
    ///
    /// Always showing the 5-hour window drew an idle, green 5h bar for an account whose weekly
    /// allowance was gone — an account that read as free and could not serve.
    public static func reading(windows: [Window], limitReached: Bool = false, now: Date = Date()) -> Reading? {
        guard let w = bindingWindow(in: windows) else { return nil }
        let spent = limitReached ? 100 : min(max(w.usedPercent, 0), 100)
        let elapsed = elapsedFraction(resetsAt: w.resetsAt,
                                      windowSeconds: windowSeconds(forLabel: w.label), now: now)
        return Reading(window: w,
                       label: WindowPeriod(label: w.label).compactLabel ?? w.label,
                       spentPercent: spent,
                       text: text(spentPercent: spent, elapsedFraction: elapsed),
                       segments: segments(spentPercent: spent, elapsedFraction: elapsed))
    }

    /// See `reading(windows:limitReached:now:)` for the rule.
    public static func bindingWindow(in windows: [Window]) -> Window? {
        let planWide = windows.filter { WindowPeriod(label: $0.label).scope == nil }
        let candidates = planWide.isEmpty ? windows : planWide
        let length = { (w: Window) in windowSeconds(forLabel: w.label) }
        let exhausted = candidates.filter { $0.usedPercent >= 100 }
        if !exhausted.isEmpty {
            return exhausted.max { a, b in
                let ra = a.resetsAt ?? .distantPast, rb = b.resetsAt ?? .distantPast
                return ra != rb ? ra < rb : length(a) < length(b)
            }
        }
        // Tie → shorter is said by the comparator itself (the longer of two equally used windows is
        // the lesser one) rather than left to `max(by:)`'s keep-the-first, which would make the
        // answer depend on the order the provider happened to list its windows in.
        return candidates.max { a, b in
            a.usedPercent != b.usedPercent ? a.usedPercent < b.usedPercent : length(a) > length(b)
        }
    }
}

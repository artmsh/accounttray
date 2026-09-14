import Foundation

public enum CodexRateLimitParser {
    /// Find the `"rate_limits":{...}` object inside a larger log body via brace matching.
    public static func extractRateLimits(from body: String) -> Data? {
        guard let r = body.range(of: "\"rate_limits\":") else { return nil }
        let after = body[r.upperBound...]
        guard let open = after.firstIndex(of: "{") else { return nil }
        var depth = 0
        var end: String.Index?
        var i = open
        while i < after.endIndex {
            let ch = after[i]
            if ch == "{" { depth += 1 }
            else if ch == "}" { depth -= 1; if depth == 0 { end = after.index(after: i); break } }
            i = after.index(after: i)
        }
        guard let e = end else { return nil }
        return Data(after[open..<e].utf8)
    }

    /// Everything one rate-limit reading says, not just its windows.
    public struct Snapshot: Sendable, Equatable {
        public var windows: [Window]
        /// `limit_reached: true` or `allowed: false` — blocked now, whatever the windows read.
        public var limitReached: Bool
        /// `/wham/usage` only; the log never carries it.
        public var resetCredits: ResetCredits?
        public init(windows: [Window] = [], limitReached: Bool = false, resetCredits: ResetCredits? = nil) {
            self.windows = windows; self.limitReached = limitReached; self.resetCredits = resetCredits
        }
    }

    public static func parse(_ data: Data) throws -> [Window] { try snapshot(fromLog: data).windows }

    /// The `rate_limits` object from the CLI's log: `primary` / `secondary` windows beside
    /// `allowed` / `limit_reached` (older rows; the current shape carries neither).
    public static func snapshot(fromLog data: Data) throws -> Snapshot {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return Snapshot() }
        let windows = [("primary", "5h"), ("secondary", "7d")].compactMap { key, defaultLabel in
            (obj[key] as? [String: Any]).flatMap { window(from: $0, defaultLabel: defaultLabel) }
        }
        return Snapshot(windows: windows, limitReached: limitReached(obj))
    }

    public static func parseUsageResponse(_ data: Data) throws -> [Window] {
        try snapshot(fromUsage: data).windows
    }

    /// `GET /wham/usage` response body (live fallback when the SQLite log scrape above finds
    /// nothing — the CLI's own logging format has drifted before). Shape per
    /// `codex-backend-openapi-models`: `rate_limit.{allowed,limit_reached,{primary,secondary}_window
    /// .{used_percent,limit_window_seconds,reset_after_seconds,reset_at}}` (snake_case on the wire,
    /// unlike the log-scrape's `primary`/`secondary` keys).
    ///
    /// Beside `rate_limit` sits `rate_limit_reset_credits: { available_count }`, the banked
    /// usage-limit resets. Not `credits` — that is the purchased balance, a different thing.
    public static func snapshot(fromUsage data: Data) throws -> Snapshot {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return Snapshot() }
        let resetCredits = ((obj["rate_limit_reset_credits"] as? [String: Any])?["available_count"] as? NSNumber)
            .map { ResetCredits(count: $0.intValue, nextExpiry: nil) }
        guard let rateLimit = obj["rate_limit"] as? [String: Any] else {
            return Snapshot(resetCredits: resetCredits)
        }
        let windows = [("primary_window", "5h"), ("secondary_window", "7d")].compactMap { key, defaultLabel in
            (rateLimit[key] as? [String: Any]).flatMap { window(from: $0, defaultLabel: defaultLabel) }
        }
        return Snapshot(windows: windows, limitReached: limitReached(rateLimit), resetCredits: resetCredits)
    }

    /// `GET /wham/rate-limit-reset-credits`: `{ available_count, credits: [{ id, reset_type, status,
    /// granted_at, expires_at?, title? }] }`, timestamps RFC 3339. Only `status == "available"`
    /// resets count toward the soonest expiry; a consumed or expired one is history.
    public static func resetCreditDetails(_ data: Data) throws -> ResetCredits {
        let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        let credits = obj["credits"] as? [[String: Any]] ?? []
        let available = credits.filter { ($0["status"] as? String)?.lowercased() == "available" }
        let count = (obj["available_count"] as? NSNumber)?.intValue ?? available.count
        let nextExpiry = available.compactMap { ($0["expires_at"] as? String).flatMap(DateParse.iso) }.min()
        return ResetCredits(count: count, nextExpiry: nextExpiry)
    }

    /// Absent is not reached: only an explicit `limit_reached: true` or `allowed: false` counts.
    private static func limitReached(_ obj: [String: Any]) -> Bool {
        (obj["limit_reached"] as? Bool) == true || (obj["allowed"] as? Bool) == false
    }

    /// One window object, from either path. The reset instant is an epoch under `resets_at`
    /// (current rollouts, per the CLI's own `RateLimitWindow`) or `reset_at` (older log rows and
    /// `/wham/usage`), failing both `now + reset_after_seconds`.
    static func window(from w: [String: Any], defaultLabel: String) -> Window? {
        guard let pct = (w["used_percent"] as? NSNumber)?.doubleValue else { return nil }
        let reset: Date?
        // Per key, not `w["resets_at"] ?? w["reset_at"]`: the CLI serialises an unknown reset as
        // `"resets_at": null`, which is present and would shadow the other spelling.
        if let epoch = ((w["resets_at"] as? NSNumber) ?? (w["reset_at"] as? NSNumber))?.doubleValue, epoch > 0 {
            reset = Date(timeIntervalSince1970: epoch)
        } else if let secs = (w["reset_after_seconds"] as? NSNumber)?.doubleValue {
            reset = Date().addingTimeInterval(secs)
        } else { reset = nil }
        return Window(label: windowLabel(from: w, defaultLabel: defaultLabel),
                      usedPercent: pct, resetsAt: reset)
    }

    /// Derives the window label ("5h", "7d", "30d") from the window's *length*, else `defaultLabel`.
    ///
    /// Deliberately not from `reset_after_seconds`: that is the time left until the reset, not how
    /// long the window is, so a monthly window with ten days to go used to read as weekly.
    public static func windowLabel(from dict: [String: Any], defaultLabel: String) -> String {
        if let unit = (dict["window_unit"] as? String ?? dict["unit"] as? String)?.lowercased() {
            if unit.contains("month") { return "30d" }
            if unit.contains("week") { return "7d" }
            if unit.contains("day") { return "1d" }
            if unit.contains("hour") { return defaultLabel }
        }

        let seconds: Double
        if let limitSeconds = (dict["limit_window_seconds"] as? NSNumber)?.doubleValue, limitSeconds > 0 {
            seconds = limitSeconds
        } else if let minutes = (dict["window_minutes"] as? NSNumber)?.doubleValue, minutes > 0 {
            seconds = minutes * 60
        } else {
            return defaultLabel
        }

        if seconds > 14 * 86400 {
            return "30d"
        } else if seconds > 24 * 3600 {
            return "7d"
        }
        let hours = Int((seconds / 3600).rounded())
        return hours > 0 ? "\(hours)h" : defaultLabel
    }
}

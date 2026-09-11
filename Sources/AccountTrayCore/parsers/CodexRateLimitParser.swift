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

    public static func parse(_ data: Data) throws -> [Window] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return [("primary", "5h"), ("secondary", "7d")].compactMap { key, defaultLabel in
            guard let w = obj[key] as? [String: Any],
                  let pct = (w["used_percent"] as? NSNumber)?.doubleValue else { return nil }
            let reset: Date?
            if let epoch = (w["reset_at"] as? NSNumber)?.doubleValue, epoch > 0 {
                reset = Date(timeIntervalSince1970: epoch)
            } else if let secs = (w["reset_after_seconds"] as? NSNumber)?.doubleValue {
                reset = Date().addingTimeInterval(secs)
            } else { reset = nil }
            let label = windowLabel(from: w, defaultLabel: defaultLabel)
            return Window(label: label, usedPercent: pct, resetsAt: reset)
        }
    }

    /// `GET /wham/usage` response body (live fallback when the SQLite log scrape above finds
    /// nothing — the CLI's own logging format has drifted before). Shape per
    /// `codex-backend-openapi-models`: `rate_limit.{primary,secondary}_window.{used_percent,
    /// reset_after_seconds,reset_at}` (snake_case on the wire, unlike the log-scrape's `primary`/
    /// `secondary` keys).
    public static func parseUsageResponse(_ data: Data) throws -> [Window] {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rateLimit = obj["rate_limit"] as? [String: Any] else { return [] }
        return [("primary_window", "5h"), ("secondary_window", "7d")].compactMap { key, defaultLabel in
            guard let w = rateLimit[key] as? [String: Any],
                  let pct = (w["used_percent"] as? NSNumber)?.doubleValue else { return nil }
            let reset: Date?
            if let epoch = (w["reset_at"] as? NSNumber)?.doubleValue, epoch > 0 {
                reset = Date(timeIntervalSince1970: epoch)
            } else if let secs = (w["reset_after_seconds"] as? NSNumber)?.doubleValue {
                reset = Date().addingTimeInterval(secs)
            } else { reset = nil }
            let label = windowLabel(from: w, defaultLabel: defaultLabel)
            return Window(label: label, usedPercent: pct, resetsAt: reset)
        }
    }

    /// Derives the window label ("5h", "7d", "30d") from the window's duration or reset interval.
    public static func windowLabel(from dict: [String: Any], defaultLabel: String) -> String {
        if let unit = (dict["window_unit"] as? String ?? dict["unit"] as? String)?.lowercased() {
            if unit.contains("month") { return "30d" }
            if unit.contains("week") { return "7d" }
            if unit.contains("day") { return "1d" }
            if unit.contains("hour") { return defaultLabel }
        }

        let seconds: Double?
        if let limitSeconds = (dict["limit_window_seconds"] as? NSNumber)?.doubleValue, limitSeconds > 0 {
            seconds = limitSeconds
        } else if let minutes = (dict["window_minutes"] as? NSNumber)?.doubleValue, minutes > 0 {
            seconds = minutes * 60
        } else if let resetAfter = (dict["reset_after_seconds"] as? NSNumber)?.doubleValue, resetAfter > 0 {
            seconds = resetAfter
        } else {
            seconds = nil
        }

        guard let seconds else { return defaultLabel }

        if seconds > 14 * 86400 {
            return "30d"
        } else if seconds > 24 * 3600 {
            return "7d"
        } else if seconds > 0 {
            let hours = Int((seconds / 3600).rounded())
            return hours > 0 ? "\(hours)h" : defaultLabel
        }
        return defaultLabel
    }
}

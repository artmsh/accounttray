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
        return [("primary", "5h"), ("secondary", "7d")].compactMap { key, label in
            guard let w = obj[key] as? [String: Any],
                  let pct = (w["used_percent"] as? NSNumber)?.doubleValue else { return nil }
            let reset: Date?
            if let epoch = (w["reset_at"] as? NSNumber)?.doubleValue {
                reset = Date(timeIntervalSince1970: epoch)
            } else if let secs = (w["reset_after_seconds"] as? NSNumber)?.doubleValue {
                reset = Date().addingTimeInterval(secs)
            } else { reset = nil }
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
        return [("primary_window", "5h"), ("secondary_window", "7d")].compactMap { key, label in
            guard let w = rateLimit[key] as? [String: Any],
                  let pct = (w["used_percent"] as? NSNumber)?.doubleValue else { return nil }
            let reset: Date?
            if let epoch = (w["reset_at"] as? NSNumber)?.doubleValue, epoch > 0 {
                reset = Date(timeIntervalSince1970: epoch)
            } else if let secs = (w["reset_after_seconds"] as? NSNumber)?.doubleValue {
                reset = Date().addingTimeInterval(secs)
            } else { reset = nil }
            return Window(label: label, usedPercent: pct, resetsAt: reset)
        }
    }
}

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
}

import Foundation

public enum ClaudeUsageParser {
    /// Known window keys -> display label. Unknown/codename keys are ignored.
    private static let known: [(key: String, label: String)] = [
        ("five_hour", "5h"),
        ("seven_day", "7d"),
        ("seven_day_sonnet", "7d Sonnet"),
        ("seven_day_opus", "7d Opus"),
    ]

    public static func parse(_ data: Data) throws -> (windows: [Window], extra: ExtraUsage?) {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ([], nil)
        }
        var windows: [Window] = []
        for (key, label) in known {
            guard let w = obj[key] as? [String: Any],
                  let util = (w["utilization"] as? NSNumber)?.doubleValue else { continue }
            let reset = (w["resets_at"] as? String).flatMap(DateParse.iso)
            windows.append(Window(label: label, usedPercent: util, resetsAt: reset))
        }
        var extra: ExtraUsage?
        if let e = obj["extra_usage"] as? [String: Any] {
            extra = ExtraUsage(
                isEnabled: (e["is_enabled"] as? Bool) ?? false,
                usedCredits: (e["used_credits"] as? NSNumber)?.doubleValue,
                monthlyLimit: (e["monthly_limit"] as? NSNumber)?.doubleValue,
                currency: e["currency"] as? String)
        }
        return (windows, extra)
    }
}

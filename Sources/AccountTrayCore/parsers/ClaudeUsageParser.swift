import Foundation

public enum ClaudeUsageParser {
    /// Known window keys -> display label. Unknown/codename keys are ignored.
    private static let known: [(key: String, label: String)] = [
        ("five_hour", "5h"),
        ("seven_day", "7d"),
        ("seven_day_sonnet", "7d Sonnet"),
        ("seven_day_opus", "7d Opus"),
    ]

    /// `limits[]` kinds that mirror a legacy key, for when that key is missing.
    private static let limitKinds: [String: String] = ["session": "5h", "weekly_all": "7d"]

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
        windows = merged(windows, with: limitWindows(obj["limits"]))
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

    /// The newer generic `limits[]` array. Model-scoped weekly quotas (Fable on Max plans, #31)
    /// exist only here, as `weekly_scoped` entries naming the model, never as a top-level key. So
    /// read the model name rather than keep adding keys. `session`/`weekly_all` duplicate
    /// `five_hour`/`seven_day` and serve only as a fallback.
    static func limitWindows(_ raw: Any?) -> [Window] {
        guard let entries = raw as? [[String: Any]] else { return [] }
        return entries.compactMap { e in
            guard let kind = e["kind"] as? String,
                  let pct = (e["percent"] as? NSNumber)?.doubleValue else { return nil }
            let label: String
            if kind == "weekly_scoped" {
                let scope = e["scope"] as? [String: Any]
                let model = (scope?["model"] as? [String: Any])?["display_name"] as? String
                guard let name = model?.trimmingCharacters(in: .whitespaces), !name.isEmpty else {
                    return nil // scoped to something other than a model (e.g. a surface): unknown
                }
                label = "7d \(name)"
            } else if let base = limitKinds[kind] {
                label = base
            } else {
                return nil
            }
            let reset = (e["resets_at"] as? String).flatMap(DateParse.iso)
            return Window(label: label, usedPercent: pct, resetsAt: reset)
        }
    }

    /// Legacy windows win on a label clash (`seven_day_opus` vs a scoped "Opus" entry). A
    /// fallback 5h/7d goes where the legacy one would have been; new scoped windows go last.
    private static func merged(_ legacy: [Window], with limits: [Window]) -> [Window] {
        var out = legacy
        var seen = Set(legacy.map(\.label))
        for w in limits where !seen.contains(w.label) {
            seen.insert(w.label)
            switch w.label {
            case "5h": out.insert(w, at: 0)
            case "7d": out.insert(w, at: out.first?.label == "5h" ? 1 : 0)
            default: out.append(w)
            }
        }
        return out
    }
}

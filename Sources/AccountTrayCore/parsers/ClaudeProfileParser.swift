import Foundation

public struct ClaudeProfile: Sendable, Equatable {
    public let email: String?
    public let accountUUID: String?
    public let plan: String?
    public let nextBilling: Date?
}

public enum ClaudeProfileParser {
    public static func parse(_ data: Data) throws -> ClaudeProfile {
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let account = obj["account"] as? [String: Any] ?? [:]
        let org = obj["organization"] as? [String: Any] ?? [:]

        let email = account["email"] as? String
        let uuid = account["uuid"] as? String

        let plan = planLabel(hasMax: (account["has_claude_max"] as? Bool) == true,
                             hasPro: (account["has_claude_pro"] as? Bool) == true,
                             tier: org["rate_limit_tier"] as? String)

        let next = (org["subscription_created_at"] as? String).flatMap(nextBillingDay)
        return ClaudeProfile(email: email, accountUUID: uuid, plan: plan, nextBilling: next)
    }

    /// "Max 5x" / "Max 20x" rather than a bare "Max" (#31): the two Max tiers differ 4× in quota,
    /// and only `rate_limit_tier` ("default_claude_max_5x") carries the multiplier. The account
    /// flags stay authoritative for *which* plan; the tier only refines it, or stands in when
    /// both flags are missing.
    static func planLabel(hasMax: Bool, hasPro: Bool, tier: String?) -> String? {
        let t = tier?.lowercased() ?? ""
        let multiplier = t.range(of: #"_(\d+)x$"#, options: .regularExpression)
            .map { " " + t[$0].dropFirst() }  // "_5x" -> " 5x"
        if hasMax || t.contains("claude_max") { return "Max" + (multiplier ?? "") }
        if hasPro || t.contains("claude_pro") { return "Pro" }
        return tier
    }

    /// Next monthly billing date = same day-of-month as subscription_created_at, next occurrence.
    static func nextBillingDay(_ createdAt: String) -> Date? {
        guard let created = DateParse.iso(createdAt) else { return nil }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let billDay = cal.component(.day, from: created)
        let now = Date()
        let today = cal.component(.day, from: now)
        var comps = cal.dateComponents([.year, .month], from: now)
        if today >= billDay { comps.month! += 1 }
        comps.day = billDay
        return cal.date(from: comps)
    }
}

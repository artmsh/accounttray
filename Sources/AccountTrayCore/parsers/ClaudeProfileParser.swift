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

        let plan: String?
        if (account["has_claude_max"] as? Bool) == true { plan = "Max" }
        else if (account["has_claude_pro"] as? Bool) == true { plan = "Pro" }
        else { plan = (org["rate_limit_tier"] as? String) }

        let next = (org["subscription_created_at"] as? String).flatMap(nextBillingDay)
        return ClaudeProfile(email: email, accountUUID: uuid, plan: plan, nextBilling: next)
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

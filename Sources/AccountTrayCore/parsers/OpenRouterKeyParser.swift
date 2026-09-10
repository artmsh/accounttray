import Foundation

/// `GET /api/v1/key` and `GET /api/v1/credits` (OpenRouter).
///
/// Every number on the wire is USD credits, so nothing here converts units — it only keeps the
/// two meanings apart: `limit`/`limit_remaining` are THIS KEY's spending cap (null when the key is
/// uncapped) and say nothing about the account's balance, which only a management key can read.
public enum OpenRouterKeyParser {
    public enum ParseError: Error { case malformed }

    public struct KeyInfo: Sendable, Equatable {
        public let label: String?
        /// The key's own spending cap in USD, or nil when uncapped.
        public let limit: Double?
        public let limitRemaining: Double?
        /// How often the cap refills, verbatim ("daily", "monthly", …), or nil when uncapped.
        public let limitReset: String?
        public let usage: Double
        public let usageDaily: Double
        public let usageWeekly: Double
        public let usageMonthly: Double
        public let isFreeTier: Bool
        public let isManagementKey: Bool
        public init(label: String?, limit: Double?, limitRemaining: Double?, limitReset: String?,
                    usage: Double, usageDaily: Double, usageWeekly: Double, usageMonthly: Double,
                    isFreeTier: Bool, isManagementKey: Bool) {
            self.label = label; self.limit = limit; self.limitRemaining = limitRemaining
            self.limitReset = limitReset; self.usage = usage; self.usageDaily = usageDaily
            self.usageWeekly = usageWeekly; self.usageMonthly = usageMonthly
            self.isFreeTier = isFreeTier; self.isManagementKey = isManagementKey
        }
    }

    public static func parseKey(_ data: Data) throws -> KeyInfo {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let d = obj["data"] as? [String: Any] else { throw ParseError.malformed }
        func num(_ k: String) -> Double? { (d[k] as? NSNumber)?.doubleValue }
        return KeyInfo(label: d["label"] as? String,
                       limit: num("limit"), limitRemaining: num("limit_remaining"),
                       limitReset: d["limit_reset"] as? String,
                       usage: num("usage") ?? 0, usageDaily: num("usage_daily") ?? 0,
                       usageWeekly: num("usage_weekly") ?? 0, usageMonthly: num("usage_monthly") ?? 0,
                       isFreeTier: (d["is_free_tier"] as? Bool) ?? false,
                       isManagementKey: (d["is_management_key"] as? Bool) ?? false)
    }

    /// `{"data":{"total_credits":…,"total_usage":…}}` → the remaining balance, purchased total.
    /// OpenRouter reports no separate promotional grant, so `granted` stays zero rather than
    /// guessing one out of the difference.
    public static func parseCredits(_ data: Data) throws -> BalanceLine {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let d = obj["data"] as? [String: Any],
              let purchased = d["total_credits"] as? NSNumber,
              let used = d["total_usage"] as? NSNumber else { throw ParseError.malformed }
        let bought = Decimal(string: purchased.stringValue) ?? 0
        let spent = Decimal(string: used.stringValue) ?? 0
        return BalanceLine(currency: "USD", total: bought - spent, granted: 0, toppedUp: bought)
    }
}

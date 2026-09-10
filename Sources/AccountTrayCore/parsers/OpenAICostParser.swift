import Foundation

/// `GET /v1/organization/costs` and `GET /v1/organization/spend_limit` (OpenAI Admin API).
///
/// The two endpoints disagree about units, which is the whole reason they are parsed here rather
/// than inline: `costs` reports `amount.value` in DOLLARS, while `spend_limit.threshold_amount` is
/// an integer in CENTS (the schema says so in as many words). Both come out of this file in whole
/// currency units.
public enum OpenAICostParser {
    public enum ParseError: Error { case malformed }

    /// Total spend across every daily bucket. `amount.value` is already in dollars.
    public static func totalSpend(_ data: Data) throws -> (amount: Decimal, currency: String) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let buckets = obj["data"] as? [[String: Any]] else { throw ParseError.malformed }
        var total: Decimal = 0
        var currency = "USD"
        for bucket in buckets {
            for r in (bucket["results"] as? [[String: Any]] ?? []) {
                guard let amount = r["amount"] as? [String: Any],
                      let v = amount["value"] as? NSNumber else { continue }
                total += Decimal(string: v.stringValue) ?? 0
                if let c = amount["currency"] as? String, !c.isEmpty { currency = c.uppercased() }
            }
        }
        return (total, currency)
    }

    /// The cursor for the next page, when the response says there is one.
    public static func nextPage(_ data: Data) -> String? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (obj["has_more"] as? Bool) == true,
              let page = obj["next_page"] as? String, !page.isEmpty else { return nil }
        return page
    }

    public struct SpendLimit: Sendable, Equatable {
        /// The ceiling in whole currency units (the wire value is cents).
        public let amount: Decimal
        public let currency: String
        /// `enforcement.status == "enforcing"` — a limit that is merely configured does not stop
        /// requests, so the row must not present it as a hard ceiling.
        public let isEnforcing: Bool
        public init(amount: Decimal, currency: String, isEnforcing: Bool) {
            self.amount = amount; self.currency = currency; self.isEnforcing = isEnforcing
        }
    }

    public static func spendLimit(_ data: Data) throws -> SpendLimit {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let cents = obj["threshold_amount"] as? NSNumber else { throw ParseError.malformed }
        let status = (obj["enforcement"] as? [String: Any])?["status"] as? String
        return SpendLimit(amount: (Decimal(string: cents.stringValue) ?? 0) / 100,
                          currency: ((obj["currency"] as? String) ?? "USD").uppercased(),
                          isEnforcing: status == "enforcing")
    }
}

import Foundation

/// `GET /v1/organizations/cost_report` (Anthropic Admin API).
///
/// Shape: `{"data":[{"starting_at":…,"ending_at":…,"results":[{"amount":"123.78912",
/// "currency":"USD","cost_type":"tokens",…}]}],"has_more":…}` — one bucket per day.
public enum AnthropicCostReportParser {
    public enum ParseError: Error { case malformed }

    /// Total spend across every bucket in the response, in whole currency units.
    ///
    /// UNITS TRAP: `amount` is a decimal *string* in the currency's LOWEST unit — the API docs
    /// spell out that `"123.45"` in `"USD"` means $1.23 — so the sum is divided by 100 exactly
    /// once, here, and nothing downstream ever sees cents. Decimal, not Double: these are money
    /// strings and the division is exact.
    public static func totalSpend(_ data: Data) throws -> (amount: Decimal, currency: String) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let buckets = obj["data"] as? [[String: Any]] else { throw ParseError.malformed }
        var cents: Decimal = 0
        var currency = "USD"
        for bucket in buckets {
            for r in (bucket["results"] as? [[String: Any]] ?? []) {
                guard let s = r["amount"] as? String, let v = Decimal(string: s) else { continue }
                cents += v
                if let c = r["currency"] as? String, !c.isEmpty { currency = c.uppercased() }
            }
        }
        return (cents / 100, currency)
    }

    /// The cursor for the next page, when the response says there is one. A month of daily buckets
    /// can exceed one page, and a page-limited sum is a wrong number that looks right.
    public static func nextPage(_ data: Data) -> String? {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (obj["has_more"] as? Bool) == true,
              let page = obj["next_page"] as? String, !page.isEmpty else { return nil }
        return page
    }
}

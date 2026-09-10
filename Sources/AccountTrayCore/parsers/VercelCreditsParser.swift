import Foundation

/// `GET /v1/credits` (Vercel AI Gateway).
///
/// `{"balance":"95.50","total_used":"4.50"}` — both are USD *strings*, and both describe the team
/// the key belongs to, not the key. The free monthly allowance and purchased credit are not
/// separable here, so `granted` / `toppedUp` stay zero instead of being invented.
public enum VercelCreditsParser {
    public enum ParseError: Error { case malformed }

    public static func parse(_ data: Data) throws -> (balance: BalanceLine, totalUsed: Decimal) {
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let balance = decimal(obj["balance"]) else { throw ParseError.malformed }
        return (BalanceLine(currency: "USD", total: balance, granted: 0, toppedUp: 0),
                decimal(obj["total_used"]) ?? 0)
    }

    /// Documented as a string; a number is accepted too rather than reading as "no balance".
    private static func decimal(_ v: Any?) -> Decimal? {
        if let s = v as? String { return Decimal(string: s) }
        if let n = v as? NSNumber { return Decimal(string: n.stringValue) }
        return nil
    }
}

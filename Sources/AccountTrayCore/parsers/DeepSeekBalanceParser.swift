import Foundation

public enum DeepSeekBalanceParser {
    public static func parse(_ data: Data) throws -> [BalanceLine] {
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let infos = obj["balance_infos"] as? [[String: Any]] ?? []
        return infos.compactMap { i in
            guard let cur = i["currency"] as? String else { return nil }
            func dec(_ k: String) -> Decimal { Decimal(string: (i[k] as? String) ?? "0") ?? 0 }
            return BalanceLine(currency: cur, total: dec("total_balance"),
                               granted: dec("granted_balance"), toppedUp: dec("topped_up_balance"))
        }
    }
}

import Foundation

public struct GeminiLoad: Sendable, Equatable {
    public let tier: String?
    public let project: String?
}

public enum GeminiQuotaParser {
    private static let tierLabels = ["free-tier": "Free", "legacy-tier": "Legacy", "standard-tier": "Paid"]

    public static func parseLoad(_ data: Data) throws -> GeminiLoad {
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let id = (obj["currentTier"] as? [String: Any])?["id"] as? String
        let tier = id.flatMap { tierLabels[$0] } ?? id
        let project = obj["cloudaicompanionProject"] as? String
        return GeminiLoad(tier: tier, project: project)
    }

    public static func parseQuota(_ data: Data) throws -> [Bucket] {
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let raw = obj["buckets"] as? [[String: Any]] ?? []
        return raw.compactMap { b in
            // remainingFraction is the reliable field (remainingAmount omitted at 100%).
            guard let frac = (b["remainingFraction"] as? NSNumber)?.doubleValue else { return nil }
            let reset = (b["resetTime"] as? String).flatMap(DateParse.iso)
            return Bucket(model: (b["modelId"] as? String) ?? "model",
                          remainingFraction: frac, resetsAt: reset,
                          tokenType: b["tokenType"] as? String)
        }
    }
}

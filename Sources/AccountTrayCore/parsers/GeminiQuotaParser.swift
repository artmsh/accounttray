import Foundation

public struct GeminiLoad: Sendable, Equatable {
    public let tier: String?
    public let project: String?
}

public enum GeminiQuotaParser {
    private static let tierLabels = ["free-tier": "Free", "legacy-tier": "Legacy", "standard-tier": "Paid"]

    /// A consumer subscription (Google AI Pro / Ultra) is reported in `paidTier`, while
    /// `currentTier` stays `free-tier` — the Code Assist tier, not what the user pays for. So the
    /// badge prefers the paid tier: `g1-pro-tier` "Google AI Pro" reads "Pro".
    public static func parseLoad(_ data: Data) throws -> GeminiLoad {
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let paid = obj["paidTier"] as? [String: Any]
        let paidLabel = ((paid?["name"] as? String) ?? (paid?["id"] as? String))
            .map { $0.replacingOccurrences(of: "Google AI ", with: "") }
            .flatMap { $0.isEmpty ? nil : $0 }
        let id = (obj["currentTier"] as? [String: Any])?["id"] as? String
        let tier = paidLabel ?? id.flatMap { tierLabels[$0] } ?? id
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

    /// Antigravity's authoritative merged-pool response. The endpoint returns four stable bucket
    /// ids: Gemini and third-party (Claude/GPT), each with a 5-hour and weekly window. Unknown
    /// buckets are deliberately ignored so an image or future quota cannot silently become a
    /// blocking text-model meter. A disabled bucket's fraction and reset are inactive.
    /// `nil` permits the enterprise or legacy fallback. An empty array means the summary
    /// has no active text-model windows.
    public static func parseQuotaSummary(_ data: Data) -> [Window]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let payload = (root["response"] as? [String: Any]) ?? root
        guard let groups = payload["groups"] as? [[String: Any]] else { return nil }
        let specs: [String: String] = [
            "gemini-5h": "5h Gemini", "gemini-weekly": "7d Gemini",
            "3p-5h": "5h Claude + GPT", "3p-weekly": "7d Claude + GPT",
        ]
        var found: [String: Window] = [:]
        for bucket in groups.flatMap({ $0["buckets"] as? [[String: Any]] ?? [] }) {
            guard let id = bucket["bucketId"] as? String, let label = specs[id], found[id] == nil,
                  bucket["disabled"] as? Bool != true,
                  let fraction = (bucket["remainingFraction"] as? NSNumber)?.doubleValue,
                  fraction.isFinite else { continue }
            let reset = (bucket["resetTime"] as? String).flatMap(DateParse.iso)
            found[id] = Window(label: label, usedPercent: (1 - min(1, max(0, fraction))) * 100,
                               resetsAt: reset)
        }
        return ["gemini-5h", "gemini-weekly", "3p-5h", "3p-weekly"].compactMap { found[$0] }
    }

    /// Fallback for accounts whose quota-summary RPC is not enabled. Model rows collapse into
    /// Antigravity's two real pools; the most constrained model in each pool wins.
    public static func parseAvailableModels(_ data: Data) -> [Window] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let models = root["models"] as? [String: Any] else { return [] }
        var remaining: [String: Double] = [:]
        for (key, raw) in models {
            guard let model = raw as? [String: Any], model["isInternal"] as? Bool != true,
                  let quota = model["quotaInfo"] as? [String: Any],
                  let fraction = (quota["remainingFraction"] as? NSNumber)?.doubleValue,
                  fraction.isFinite else { continue }
            let name = (model["displayName"] as? String) ?? (model["label"] as? String) ?? key
            let pool = name.localizedCaseInsensitiveContains("gemini") ? "5h Gemini" : "5h Claude + GPT"
            remaining[pool] = min(remaining[pool] ?? 1, fraction)
        }
        return ["5h Gemini", "5h Claude + GPT"].compactMap { label in
            remaining[label].map { Window(label: label, usedPercent: (1 - min(1, max(0, $0))) * 100,
                                          resetsAt: nil) }
        }
    }
}

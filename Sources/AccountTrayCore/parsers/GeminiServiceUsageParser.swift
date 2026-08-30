import Foundation

/// Parses `serviceusage.googleapis.com` `consumerQuotaMetrics` (GCP-project
/// static RPM/RPD/TPM/TPD ceilings for `generativelanguage.googleapis.com`) —
/// port of `gemini-quota.clj`'s `extract-model-quotas`.
public enum GeminiServiceUsageParser {
    private enum Label { case rpm, rpd, tpm, tpd }

    /// `metrics` is the concatenation of every page's `metrics` array
    /// (`consumerQuotaMetrics?view=FULL`, paginated via `nextPageToken`).
    public static func parseMetrics(_ metrics: [[String: Any]]) -> [StaticLimit] {
        var byModel: [String: (rpm: Int?, rpd: Int?, tpm: Int?, tpd: Int?)] = [:]

        for metric in metrics {
            let metricName = metric["metric"] as? String ?? ""
            let quotaLimits = metric["consumerQuotaLimits"] as? [[String: Any]] ?? []
            for limit in quotaLimits {
                let unit = limit["unit"] as? String ?? ""
                guard let label = unitLabel(unit: unit, metric: metricName) else { continue }
                let buckets = limit["quotaBuckets"] as? [[String: Any]] ?? []
                for bucket in buckets {
                    guard let n = number(bucket["effectiveLimit"]), n > 0 else { continue }
                    let dims = bucket["dimensions"] as? [String: Any]
                    let model = (dims?["model"] as? String) ?? "project-wide"
                    var entry = byModel[model] ?? (nil, nil, nil, nil)
                    switch label {
                    case .rpm: entry.rpm = n
                    case .rpd: entry.rpd = n
                    case .tpm: entry.tpm = n
                    case .tpd: entry.tpd = n
                    }
                    byModel[model] = entry
                }
            }
        }

        return byModel
            .map { StaticLimit(model: $0.key, rpm: $0.value.rpm, rpd: $0.value.rpd,
                                tpm: $0.value.tpm, tpd: $0.value.tpd) }
            .sorted { $0.model < $1.model }
    }

    public static func parseMetrics(_ data: Data) -> [[String: Any]] {
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return obj["metrics"] as? [[String: Any]] ?? []
    }

    public static func nextPageToken(_ data: Data) -> String? {
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        return obj["nextPageToken"] as? String
    }

    private static func unitLabel(unit: String, metric: String) -> Label? {
        let isToken = metric.lowercased().contains("token")
        if isToken && unit.contains("min") { return .tpm }
        if isToken && unit.contains("/d/") { return .tpd }
        if unit.contains("min") { return .rpm }
        if unit.contains("/d/") { return .rpd }
        return nil
    }

    /// `effectiveLimit` comes back as a JSON string (Google's int64 convention).
    private static func number(_ v: Any?) -> Int? {
        if let s = v as? String { return Int(s) }
        if let n = v as? NSNumber { return n.intValue }
        return nil
    }
}

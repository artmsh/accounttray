import Foundation

public enum ClaudeMerge {
    /// Produce the merged keychain blob: replace only `claudeAiOauth`, keep all sibling keys.
    public static func merge(existing: Data?, newCred: ClaudeCred) throws -> Data {
        var root: [String: Any] = [:]
        if let existing, let obj = try? JSONSerialization.jsonObject(with: existing) as? [String: Any] {
            root = obj
        }
        var inner: [String: Any] = ["accessToken": newCred.accessToken,
                                     "scopes": newCred.scopes]
        if let rt = newCred.refreshToken { inner["refreshToken"] = rt }
        if let ex = newCred.expiresAt { inner["expiresAt"] = ex }
        if let st = newCred.subscriptionType { inner["subscriptionType"] = st }
        if let rl = newCred.rateLimitTier { inner["rateLimitTier"] = rl }
        root["claudeAiOauth"] = inner
        return try JSONSerialization.data(withJSONObject: root, options: [.sortedKeys])
    }

    /// Read the claudeAiOauth sub-object out of a stored blob (for the pool / identity).
    public static func extractCred(from blob: Data) -> ClaudeCred? {
        guard let obj = try? JSONSerialization.jsonObject(with: blob) as? [String: Any],
              let c = obj["claudeAiOauth"] as? [String: Any],
              let at = c["accessToken"] as? String else { return nil }
        return ClaudeCred(
            accessToken: at,
            refreshToken: c["refreshToken"] as? String,
            expiresAt: (c["expiresAt"] as? NSNumber)?.int64Value,
            scopes: (c["scopes"] as? [String]) ?? [],
            subscriptionType: c["subscriptionType"] as? String,
            rateLimitTier: c["rateLimitTier"] as? String)
    }
}

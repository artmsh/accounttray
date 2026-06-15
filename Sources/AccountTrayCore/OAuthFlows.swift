import Foundation

public enum OAuthFlows {
    public static func parseManualCode(_ pasted: String) -> (code: String, state: String?) {
        let parts = pasted.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "#", maxSplits: 1)
        return (String(parts.first ?? ""), parts.count > 1 ? String(parts[1]) : nil)
    }

    public static func claudeCred(fromTokenJSON data: Data, nowMs: Int64, subscriptionType: String?) -> ClaudeCred? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let at = o["access_token"] as? String else { return nil }
        let exp = (o["expires_in"] as? NSNumber)?.int64Value
        return ClaudeCred(
            accessToken: at,
            refreshToken: o["refresh_token"] as? String,
            expiresAt: exp.map { nowMs + $0 * 1000 },
            scopes: (o["scope"] as? String)?.split(separator: " ").map(String.init) ?? [],
            subscriptionType: subscriptionType)
    }

    public static func geminiCred(fromTokenJSON data: Data) -> GeminiCred? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let at = o["access_token"] as? String else { return nil }
        return GeminiCred(
            accessToken: at,
            refreshToken: (o["refresh_token"] as? String) ?? "",
            idToken: (o["id_token"] as? String) ?? "",
            expiryDate: (o["expiry_date"] as? NSNumber)?.int64Value ?? 0,
            scope: (o["scope"] as? String) ?? "",
            tokenType: (o["token_type"] as? String) ?? "Bearer")
    }

    public static func codexCred(fromTokenJSON data: Data, lastRefresh: String) -> CodexCred? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let at = o["access_token"] as? String,
              let id = o["id_token"] as? String else { return nil }
        let accountId = (JWT.openAIAuth(id)?["chatgpt_account_id"] as? String) ?? ""
        return CodexCred(accessToken: at, accountId: accountId, idToken: id,
                         refreshToken: (o["refresh_token"] as? String) ?? "", lastRefresh: lastRefresh)
    }
}

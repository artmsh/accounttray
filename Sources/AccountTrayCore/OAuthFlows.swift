import Foundation

public enum OAuthFlows {
    /// `nowMs + expiresIn * 1000` on a network-supplied value traps on overflow.
    static func expiresAtMs(nowMs: Int64, expiresInSec: Int64) -> Int64? {
        let (ms, mulOverflow) = expiresInSec.multipliedReportingOverflow(by: 1000)
        guard !mulOverflow else { return nil }
        let (at, addOverflow) = nowMs.addingReportingOverflow(ms)
        return addOverflow ? nil : at
    }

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
            expiresAt: exp.flatMap { expiresAtMs(nowMs: nowMs, expiresInSec: $0) },
            scopes: (o["scope"] as? String)?.split(separator: " ").map(String.init) ?? [],
            subscriptionType: subscriptionType)
    }

    /// - Note: `refresh_token` is deliberately optional. Google only returns one on the *first*
    ///   consent for a client, so rejecting a response without it would break every re-login of
    ///   an already-consented account.
    public static func geminiCred(fromTokenJSON data: Data, nowMs: Int64,
                                  clientID: String? = nil) -> GeminiCred? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let at = o["access_token"] as? String else { return nil }
        // Gemini CLI's creds file carries `expiry_date` (ms epoch); Google's token endpoint
        // returns `expires_in` (seconds). Accept the stored form, else derive it — persisting 0
        // would store a credential that reads as permanently expired.
        let expiry: Int64
        if let ms = (o["expiry_date"] as? NSNumber)?.int64Value {
            expiry = ms
        } else if let secs = (o["expires_in"] as? NSNumber)?.int64Value,
                  let at = expiresAtMs(nowMs: nowMs, expiresInSec: secs) {
            expiry = at
        } else {
            expiry = 0
        }
        return GeminiCred(
            accessToken: at,
            refreshToken: (o["refresh_token"] as? String) ?? "",
            idToken: (o["id_token"] as? String) ?? "",
            expiryDate: expiry,
            scope: (o["scope"] as? String) ?? "",
            tokenType: (o["token_type"] as? String) ?? "Bearer",
            clientID: clientID)
    }

    public static func codexCred(fromTokenJSON data: Data, lastRefresh: String) -> CodexCred? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let at = o["access_token"] as? String,
              let id = o["id_token"] as? String else { return nil }
        // Without a chatgpt_account_id the credential cannot fetch usage, and ActiveDetector
        // matches accounts on this id — an empty one would collide with every other empty one.
        guard let accountId = JWT.openAIAuth(id)?["chatgpt_account_id"] as? String,
              !accountId.isEmpty else { return nil }
        return CodexCred(accessToken: at, accountId: accountId, idToken: id,
                         refreshToken: (o["refresh_token"] as? String) ?? "", lastRefresh: lastRefresh)
    }
}

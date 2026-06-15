import Foundation

public enum CodexAuthFile {
    public enum ParseError: Error { case malformed }

    /// Serialize to the exact ~/.codex/auth.json shape, with OPENAI_API_KEY explicitly null.
    public static func serialize(_ c: CodexCred) -> Data {
        let dict: [String: Any] = [
            "OPENAI_API_KEY": NSNull(),
            "auth_mode": "chatgpt",
            "last_refresh": c.lastRefresh,
            "tokens": [
                "access_token": c.accessToken,
                "account_id": c.accountId,
                "id_token": c.idToken,
                "refresh_token": c.refreshToken,
            ],
        ]
        return (try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys])) ?? Data()
    }

    public static func parse(_ data: Data) throws -> CodexCred {
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = obj["tokens"] as? [String: Any],
              let at = tokens["access_token"] as? String,
              let acc = tokens["account_id"] as? String,
              let id = tokens["id_token"] as? String,
              let rt = tokens["refresh_token"] as? String
        else { throw ParseError.malformed }
        let last = (obj["last_refresh"] as? String) ?? ""
        return CodexCred(accessToken: at, accountId: acc, idToken: id, refreshToken: rt, lastRefresh: last)
    }
}

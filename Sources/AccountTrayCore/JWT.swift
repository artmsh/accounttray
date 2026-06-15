import Foundation

public enum JWT {
    /// Decode the JWT payload segment. Signature is NOT verified (display use only).
    public static func decodePayload(_ token: String) -> [String: Any]? {
        let parts = token.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var s = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while s.count % 4 != 0 { s += "=" }
        guard let data = Data(base64Encoded: s),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return obj
    }

    /// Codex plan/identity claims live under this namespaced key.
    public static func openAIAuth(_ token: String) -> [String: Any]? {
        decodePayload(token)?["https://api.openai.com/auth"] as? [String: Any]
    }
}

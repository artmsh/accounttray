import Foundation

/// Reads the credential owned and rotated by `agy`. AccountTray never refreshes or writes this
/// grant: doing so could race agy's rotating token, while embedding an extracted OAuth client has
/// caused Google account bans. Go keyring wraps its JSON as base64 in service `gemini`, account
/// `antigravity`.
struct AntigravityCredentialSource {
    static let service = "gemini"
    static let account = "antigravity"
    let store: SecretStore

    struct Credential { let accessToken: String; let idToken: String?; let expiry: Date? }

    func read() -> Credential? {
        guard let raw = store.get(service: Self.service, account: Self.account),
              var text = String(data: raw, encoding: .utf8) else { return nil }
        let prefix = "go-keyring-base64:"
        if text.hasPrefix(prefix) {
            text.removeFirst(prefix.count)
            guard let decoded = Data(base64Encoded: text) else { return nil }
            return Self.decode(decoded)
        }
        return Self.decode(raw)
    }

    private static func decode(_ data: Data) -> Credential? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = root["token"] as? [String: Any],
              let access = token["access_token"] as? String, !access.isEmpty else { return nil }
        return Credential(accessToken: access, idToken: root["id_token"] as? String,
                          expiry: (token["expiry"] as? String).flatMap(DateParse.iso))
    }
}

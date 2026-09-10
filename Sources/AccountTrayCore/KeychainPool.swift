import Foundation

/// Typed wrapper over a SecretStore: one item per Account, value = encoded Credential.
public struct KeychainPool: @unchecked Sendable {
    public static let service = "dev.corevector.accounttray"
    let store: SecretStore
    public init(store: SecretStore = KeychainSecretStore()) { self.store = store }

    public func save(_ cred: Credential, for account: Account) throws {
        try store.set(encode(cred), service: Self.service, account: account.poolKey)
    }

    public func load(for account: Account) -> Credential? {
        store.get(service: Self.service, account: account.poolKey).flatMap(decode)
    }

    public func delete(_ account: Account) throws {
        try store.delete(service: Self.service, account: account.poolKey)
    }

    // Tagged JSON envelope so we can decode the right Credential case.
    private func encode(_ c: Credential) -> Data {
        let enc = JSONEncoder()
        switch c {
        case .claude(let v):   return wrap("claude", try? enc.encode(v))
        case .codex(let v):    return wrap("codex", try? enc.encode(v))
        case .gemini(let v):   return wrap("gemini", try? enc.encode(v))
        case .deepseek(let k): return wrap("deepseek", try? enc.encode(["apiKey": k]))
        case .apiKey(let k):   return wrap("apiKey", try? enc.encode(["apiKey": k]))
        }
    }
    private func wrap(_ tag: String, _ payload: Data?) -> Data {
        var o: [String: Any] = ["tag": tag]
        if let payload, let j = try? JSONSerialization.jsonObject(with: payload) { o["v"] = j }
        return (try? JSONSerialization.data(withJSONObject: o)) ?? Data()
    }
    private func decode(_ data: Data) -> Credential? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = o["tag"] as? String, let v = o["v"],
              let vData = try? JSONSerialization.data(withJSONObject: v) else { return nil }
        let dec = JSONDecoder()
        switch tag {
        case "claude":   return (try? dec.decode(ClaudeCred.self, from: vData)).map(Credential.claude)
        case "codex":    return (try? dec.decode(CodexCred.self, from: vData)).map(Credential.codex)
        case "gemini":   return (try? dec.decode(GeminiCred.self, from: vData)).map(Credential.gemini)
        case "deepseek": return (try? dec.decode([String: String].self, from: vData))?["apiKey"].map { .deepseek(apiKey: $0) }
        case "apiKey":   return (try? dec.decode([String: String].self, from: vData))?["apiKey"].map { Credential.apiKey($0) }
        default: return nil
        }
    }
}

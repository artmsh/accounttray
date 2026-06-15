import Foundation

public struct ActiveDetector {
    let pool: KeychainPool
    let nativeStore: SecretStore
    let claudeService: String
    let claudeAccount: String
    let codexAuthURL: URL

    public init(pool: KeychainPool,
                nativeStore: SecretStore = KeychainSecretStore(),
                claudeService: String = "Claude Code-credentials",
                claudeAccount: String = NSUserName(),
                codexAuthURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/auth.json")) {
        self.pool = pool; self.nativeStore = nativeStore
        self.claudeService = claudeService; self.claudeAccount = claudeAccount; self.codexAuthURL = codexAuthURL
    }

    public func activeEmail(provider: ProviderID, candidates: [Account]) -> String? {
        switch provider {
        case .claude:
            // Only read the protected native keychain item ("Claude Code-credentials", created by
            // the Claude CLI) when we actually have a pooled credential to compare against. Reading
            // it from a dev-signed app triggers a keychain-access prompt, so skip it when the pool
            // has no Claude account to match — no candidate, no read, no prompt.
            let pooled: [(email: String, token: String)] = candidates.compactMap { a in
                if case let .claude(c)? = pool.load(for: a) { return (a.email, c.accessToken) }
                return nil
            }
            guard !pooled.isEmpty else { return nil }
            guard let blob = nativeStore.get(service: claudeService, account: claudeAccount),
                  let active = ClaudeMerge.extractCred(from: blob)?.accessToken else { return nil }
            return pooled.first { $0.token == active }?.email
        case .codex:
            let pooled: [(email: String, id: String)] = candidates.compactMap { a in
                if case let .codex(c)? = pool.load(for: a) { return (a.email, c.accountId) }
                return nil
            }
            guard !pooled.isEmpty else { return nil }
            guard let data = try? Data(contentsOf: codexAuthURL),
                  let cred = try? CodexAuthFile.parse(data) else { return nil }
            return pooled.first { $0.id == cred.accountId }?.email
        case .gemini, .deepseek:
            return nil // not switchable; no active marker
        }
    }
}

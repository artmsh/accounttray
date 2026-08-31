import Foundation

public struct ActiveDetector: Sendable {
    let pool: KeychainPool
    let nativeStore: SecretStore
    let http: HTTPClient
    let claudeService: String
    let claudeAccount: String
    let codexAuthURL: URL

    public init(pool: KeychainPool,
                nativeStore: SecretStore = KeychainSecretStore(),
                http: HTTPClient = URLSessionHTTPClient(),
                claudeService: String = "Claude Code-credentials",
                claudeAccount: String = NSUserName(),
                codexAuthURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/auth.json")) {
        self.pool = pool; self.nativeStore = nativeStore; self.http = http
        self.claudeService = claudeService; self.claudeAccount = claudeAccount; self.codexAuthURL = codexAuthURL
    }

    public func activeEmail(provider: ProviderID, candidates: [Account]) async -> String? {
        switch provider {
        case .claude:
            // Only read the protected native keychain item ("Claude Code-credentials", created by
            // the Claude CLI) when we actually have a Claude account configured to match against.
            // Reading it from a dev-signed app triggers a keychain-access prompt, so skip it when
            // there's no candidate — no candidate, no read, no prompt.
            guard candidates.contains(where: { $0.provider == .claude }) else { return nil }
            guard let blob = nativeStore.get(service: claudeService, account: claudeAccount),
                  let active = ClaudeMerge.extractCred(from: blob) else { return nil }
            // Identity match via /api/oauth/profile, per spec — NOT raw accessToken equality.
            // The app-pool copy and the CLI's native copy are independently refreshed (each
            // rotates its own access+refresh token pair), so byte comparison breaks permanently
            // the instant either side refreshes on its own, well before the next explicit "Use".
            let h = ["Authorization": "Bearer \(active.accessToken)", "anthropic-beta": "oauth-2025-04-20"]
            guard let (data, status) = try? await http.send(HTTPRequest(method: "GET",
                    url: URL(string: "https://api.anthropic.com/api/oauth/profile")!, headers: h)),
                  status == 200,
                  let email = try? ClaudeProfileParser.parse(data).email
            else { return nil }
            return candidates.first { $0.provider == .claude && $0.email == email }?.email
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

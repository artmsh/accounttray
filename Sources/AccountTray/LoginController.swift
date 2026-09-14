import Foundation
import AppKit
import AccountTrayCore

@MainActor
final class LoginController {
    let pool = KeychainPool(store: AppEnv.secretStore)
    let http = URLSessionHTTPClient()

    enum LoginError: Error { case cancelled, exchangeFailed, stateMismatch, notAnAPIKeyProvider }

    func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    /// Claude: open browser, user pastes code#state, exchange, save.
    /// `expectedState` is the value handed to the authorize URL — a paste whose state does not
    /// match it is not the response to *this* request and must not be exchanged.
    func loginClaude(email: String, pastedCode: String, verifier: String, expectedState: String) async throws {
        let (code, state) = OAuthFlows.parseManualCode(pastedCode)
        guard !code.isEmpty, let state, state == expectedState else { throw LoginError.stateMismatch }
        let req = OAuthBuilders.claudeTokenExchange(code: code, verifier: verifier, state: state)
        let (data, status) = try await http.send(req)
        guard status == 200, let cred = OAuthFlows.claudeCred(fromTokenJSON: data, nowMs: nowMs(), subscriptionType: "max")
        else { throw LoginError.exchangeFailed }
        try pool.save(.claude(cred), for: Account(provider: .claude, email: email))
    }

    /// Returns the authorize URL to open before the user pastes (manual-code).
    func claudeAuthorizeURL(verifier: String, state: String) -> URL {
        OAuthBuilders.claudeAuthorize(challenge: PKCE.challenge(verifier), state: state)
    }

    /// Gemini: loopback, no PKCE.
    func loginGemini(email: String) async throws {
        let server = try LoopbackServer(path: "/oauth2callback")
        let state = PKCE.state()
        NSWorkspace.shared.open(OAuthBuilders.geminiAuthorize(port: server.port, state: state))
        let cb = try await server.waitForCallback(timeout: 180)
        guard let code = cb.code, cb.state == state else { throw LoginError.cancelled }
        let (data, status) = try await http.send(OAuthBuilders.geminiTokenExchange(code: code, port: server.port))
        guard status == 200, let cred = OAuthFlows.geminiCred(fromTokenJSON: data, nowMs: nowMs())
        else { throw LoginError.exchangeFailed }
        try pool.save(.gemini(cred), for: Account(provider: .gemini, email: email))
    }

    /// Codex: loopback PKCE.
    func loginCodex(email: String) async throws {
        let server = try LoopbackServer(path: "/auth/callback", port: 1455)
        let verifier = PKCE.verifier(); let state = PKCE.state()
        NSWorkspace.shared.open(OAuthBuilders.codexAuthorize(challenge: PKCE.challenge(verifier), state: state, port: server.port))
        let cb = try await server.waitForCallback(timeout: 180)
        guard let code = cb.code, cb.state == state else { throw LoginError.cancelled }
        let form = "grant_type=authorization_code&client_id=\(OAuthBuilders.codexClientID)&code=\(code)&redirect_uri=http://localhost:\(server.port)/auth/callback&code_verifier=\(verifier)"
        let req = HTTPRequest(method: "POST", url: URL(string: "https://auth.openai.com/oauth/token")!,
                              headers: ["Content-Type": "application/x-www-form-urlencoded"], body: Data(form.utf8))
        let (data, status) = try await http.send(req)
        guard status == 200,
              let cred = OAuthFlows.codexCred(fromTokenJSON: data, lastRefresh: ISO8601DateFormatter().string(from: Date()))
        else { throw LoginError.exchangeFailed }
        try pool.save(.codex(cred), for: Account(provider: .codex, email: email))
    }

    /// DeepSeek: store the pasted API key.
    func loginDeepSeek(email: String, apiKey: String) throws {
        try pool.save(.deepseek(apiKey: apiKey), for: Account(provider: .deepseek, email: email))
    }

    /// The API-key providers: prove the key works *before* storing it, using the provider's
    /// cheapest authenticated GET, so a mistyped key fails in the panel instead of becoming an
    /// account that silently never reports.
    func loginAPIKey(provider: ProviderID, email: String, apiKey: String) async throws {
        guard let p = ProviderRegistry.all(poolStore: AppEnv.secretStore, nativeStore: AppEnv.nativeStore,
                                     http: AppEnv.http, locations: AppEnv.nativeLocations)[provider] as? any APIKeyProvider
        else { throw LoginError.notAnAPIKeyProvider }
        try await p.validateKey(apiKey)
        try pool.save(.apiKey(apiKey), for: Account(provider: provider, email: email))
    }
}

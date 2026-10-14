import Foundation
import AppKit
import AccountTrayCore

@MainActor
final class LoginController {
    let pool = KeychainPool(store: AppEnv.secretStore)
    let http = URLSessionHTTPClient()

    enum LoginError: Error, CustomStringConvertible {
        case cancelled, exchangeFailed, stateMismatch, notAnAPIKeyProvider
        case wrongAccount(String)
        /// The provider redirected back without a code — its `error` parameter, e.g. access_denied.
        case refused(String)

        var description: String {
            switch self {
            case .cancelled: return "cancelled"
            case .exchangeFailed: return "exchangeFailed"
            case .stateMismatch: return "stateMismatch"
            case .notAnAPIKeyProvider: return "notAnAPIKeyProvider"
            case .wrongAccount(let email): return "Signed in as \(email) — pick the account you entered"
            case .refused(let reason): return "Google refused the sign-in: \(reason)"
            }
        }
    }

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

    /// Antigravity: loopback, no PKCE, Antigravity's own client — AccountTray owns the grant.
    func loginGemini(email: String) async throws {
        let server = try LoopbackServer(path: OAuthBuilders.antigravityCallbackPath)
        let state = PKCE.state()
        NSWorkspace.shared.open(OAuthBuilders.antigravityAuthorize(port: server.port, state: state,
                                                                   loginHint: email))
        let cb = try await server.waitForCallback(timeout: 180)
        guard cb.state == state else { throw LoginError.stateMismatch }
        guard let code = cb.code else { throw LoginError.refused(cb.error ?? "no code") }
        let (data, status) = try await http.send(OAuthBuilders.antigravityTokenExchange(code: code, port: server.port))
        guard status == 200,
              let cred = OAuthFlows.geminiCred(fromTokenJSON: data, nowMs: nowMs(),
                                               clientID: OAuthBuilders.antigravityClientID)
        else {
            // Only Google's error code: the body of a token response is not fit for a log.
            let code = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
            NSLog("antigravity: token exchange failed (HTTP %d, %@)", status, code ?? "-")
            throw LoginError.exchangeFailed
        }
        // Google's chooser lets the user pick any signed-in account; a grant for another one must
        // not be stored under this email.
        if let signedIn = JWT.decodePayload(cred.idToken)?["email"] as? String,
           signedIn.caseInsensitiveCompare(email) != .orderedSame {
            throw LoginError.wrongAccount(signedIn)
        }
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

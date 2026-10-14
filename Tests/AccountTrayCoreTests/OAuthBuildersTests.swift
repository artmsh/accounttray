import Testing
import Foundation
@testable import AccountTrayCore

@Test func claudeAuthorizeURLHasPkceAndScopes() {
    let url = OAuthBuilders.claudeAuthorize(challenge: "CHAL", state: "STATE")
    let s = url.absoluteString
    #expect(s.hasPrefix("https://claude.com/cai/oauth/authorize?"))
    #expect(s.contains("client_id=9d1c250a-e61b-44d9-88ed-5944d1962f5e"))
    #expect(s.contains("code_challenge=CHAL"))
    #expect(s.contains("code_challenge_method=S256"))
    #expect(s.contains("state=STATE"))
}

@Test func codexTokenRefreshIsFormEncoded() {
    let req = OAuthBuilders.codexRefresh(refreshToken: "RT")
    #expect(req.url.absoluteString == "https://auth.openai.com/oauth/token")
    #expect(req.headers["Content-Type"] == "application/x-www-form-urlencoded")
    let body = String(decoding: req.body ?? Data(), as: UTF8.self)
    #expect(body.contains("grant_type=refresh_token"))
    #expect(body.contains("client_id=app_EMoamEEZ73f0CkXaXp7hrann"))
    #expect(body.contains("refresh_token=RT"))
}

@Test func codexAuthorizeUsesFixedPortAndAuthCallbackPath() {
    // auth.openai.com only allow-lists this exact redirect_uri for the Codex client — any other
    // port or path is rejected with invalid_authorize_request ("Invalid authorize request").
    let url = OAuthBuilders.codexAuthorize(challenge: "CHAL", state: "STATE", port: 1455)
    let s = url.absoluteString
    #expect(s.hasPrefix("https://auth.openai.com/oauth/authorize?"))
    #expect(s.contains("client_id=app_EMoamEEZ73f0CkXaXp7hrann"))
    #expect(s.contains("redirect_uri=http://localhost:1455/auth/callback"))
    #expect(s.contains("code_challenge=CHAL"))
    #expect(s.contains("code_challenge_method=S256"))
    #expect(s.contains("state=STATE"))
}

@Test func antigravityAuthorizeForcesConsentForARefreshToken() {
    let url = OAuthBuilders.antigravityAuthorize(port: 51000, state: "ST", loginHint: "a+b@x.com")
    let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
    func q(_ n: String) -> String? { items.first { $0.name == n }?.value }
    #expect(q("client_id") == OAuthBuilders.antigravityClientID)
    #expect(q("login_hint") == "a+b@x.com")
    #expect(q("redirect_uri") == "http://localhost:51000/oauth-callback")
    #expect(q("access_type") == "offline")
    // Without it an already-consented account gets no refresh token — a one-hour login.
    #expect(q("prompt") == "consent")
    #expect(q("code_challenge") == nil)
}

/// A refresh presents the client that minted the grant; a pre-Antigravity credential (no client
/// recorded) was minted by Gemini CLI's.
@Test func googleRefreshPresentsTheMintingClient() {
    func form(_ r: HTTPRequest) -> [String: String] {
        let pairs = String(decoding: r.body ?? Data(), as: UTF8.self).split(separator: "&")
        return Dictionary(uniqueKeysWithValues: pairs.map {
            let kv = $0.split(separator: "=", maxSplits: 1)
            return (String(kv[0]), String(kv[1]).removingPercentEncoding ?? "")
        })
    }
    let ag = form(OAuthBuilders.googleRefresh(refreshToken: "1//r+t", clientID: OAuthBuilders.antigravityClientID))
    #expect(ag["client_id"] == OAuthBuilders.antigravityClientID)
    #expect(ag["client_secret"] == OAuthBuilders.antigravityClientSecret)
    #expect(ag["refresh_token"] == "1//r+t")   // percent-encoded on the wire, intact after decoding
    #expect(ag["grant_type"] == "refresh_token")
    let legacy = form(OAuthBuilders.googleRefresh(refreshToken: "r", clientID: nil))
    #expect(legacy["client_id"] == OAuthBuilders.geminiClientID)
}

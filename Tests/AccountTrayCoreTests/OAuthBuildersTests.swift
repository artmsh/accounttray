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

@Test func geminiAuthorizeHasNoPkce() {
    let url = OAuthBuilders.geminiAuthorize(port: 51000, state: "ST")
    let s = url.absoluteString
    #expect(s.contains("redirect_uri=http://localhost:51000/oauth2callback"))
    #expect(!s.contains("code_challenge")) // loopback flow omits PKCE to match the CLI
    #expect(s.contains("access_type=offline"))
}

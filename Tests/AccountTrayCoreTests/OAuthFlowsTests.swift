import Testing
import Foundation
@testable import AccountTrayCore

@Test func parsesClaudeTokenResponseIntoCred() {
    let json = #"{"access_token":"AT","refresh_token":"RT","expires_in":3600,"scope":"user:profile user:inference"}"#
    let now: Int64 = 1_781_000_000_000
    let cred = OAuthFlows.claudeCred(fromTokenJSON: Data(json.utf8), nowMs: now, subscriptionType: "max")
    #expect(cred?.accessToken == "AT")
    #expect(cred?.refreshToken == "RT")
    #expect(cred?.expiresAt == now + 3_600_000)   // ms
    #expect(cred?.scopes == ["user:profile", "user:inference"])
}

@Test func splitsManualCodeOnHash() {
    let (code, state) = OAuthFlows.parseManualCode("ABC#XYZ")
    #expect(code == "ABC"); #expect(state == "XYZ")
    let (bare, none) = OAuthFlows.parseManualCode("ONLYCODE")
    #expect(bare == "ONLYCODE"); #expect(none == nil)
}

@Test func parsesGoogleTokenResponse() {
    let json = #"{"access_token":"A","refresh_token":"R","id_token":"I","expiry_date":123,"scope":"s","token_type":"Bearer"}"#
    let cred = OAuthFlows.geminiCred(fromTokenJSON: Data(json.utf8), nowMs: 1_000)
    #expect(cred?.accessToken == "A")
    #expect(cred?.idToken == "I")
    #expect(cred?.expiryDate == 123)
}

/// Google's token endpoint returns `expires_in`, not the `expiry_date` the Gemini CLI file uses.
@Test func derivesGeminiExpiryFromExpiresIn() {
    let json = #"{"access_token":"A","refresh_token":"R","id_token":"I","expires_in":3600}"#
    let now: Int64 = 1_781_000_000_000
    let cred = OAuthFlows.geminiCred(fromTokenJSON: Data(json.utf8), nowMs: now)
    #expect(cred?.expiryDate == now + 3_600_000)
}

private func jwt(_ payload: String) -> String {
    let b64 = Data(payload.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
    return "hdr.\(b64).sig"
}

@Test func codexCredRequiresAccountId() {
    let withId = jwt(#"{"https://api.openai.com/auth":{"chatgpt_account_id":"acc-1"}}"#)
    let withoutId = jwt(#"{"https://api.openai.com/auth":{"chatgpt_plan_type":"plus"}}"#)

    let good = #"{"access_token":"AT","id_token":"\#(withId)","refresh_token":"RT"}"#
    #expect(OAuthFlows.codexCred(fromTokenJSON: Data(good.utf8), lastRefresh: "now")?.accountId == "acc-1")

    // Without it the credential cannot fetch usage and collides with every other empty id in
    // ActiveDetector, so it must not be saved at all.
    let bad = #"{"access_token":"AT","id_token":"\#(withoutId)","refresh_token":"RT"}"#
    #expect(OAuthFlows.codexCred(fromTokenJSON: Data(bad.utf8), lastRefresh: "now") == nil)
}

/// `expires_in` is network-supplied; `nowMs + expiresIn * 1000` traps on overflow.
@Test func expiryMathSurvivesAbsurdExpiresIn() {
    let json = #"{"access_token":"AT","expires_in":9223372036854775807}"#
    let cred = OAuthFlows.claudeCred(fromTokenJSON: Data(json.utf8), nowMs: 1_000, subscriptionType: nil)
    #expect(cred?.accessToken == "AT")
    #expect(cred?.expiresAt == nil)   // dropped rather than trapped
}

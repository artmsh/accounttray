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
    let cred = OAuthFlows.geminiCred(fromTokenJSON: Data(json.utf8))
    #expect(cred?.accessToken == "A")
    #expect(cred?.idToken == "I")
}

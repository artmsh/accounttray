import Testing
@testable import AccountTrayCore

@Test func challengeMatchesRFC7636Vector() {
    // RFC 7636 B.1/B.2 known answer
    let verifier = "dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk"
    #expect(PKCE.challenge(verifier) == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
}

@Test func verifierAndStateAreUrlSafe() {
    let v = PKCE.verifier()
    #expect(v.count == 64) // 32 bytes hex
    #expect(v.allSatisfy { $0.isHexDigit })
    let s = PKCE.state()
    #expect(s.count == 32)
}

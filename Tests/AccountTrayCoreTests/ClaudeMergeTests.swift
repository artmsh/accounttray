import Testing
import Foundation
@testable import AccountTrayCore

@Test func mergePreservesMcpOAuthAndUnknownKeys() throws {
    let existing = #"""
    {"claudeAiOauth":{"accessToken":"OLD","expiresAt":1},
     "mcpOAuth":{"github":{"token":"keep-me"}},
     "futureKey":{"x":1}}
    """#
    let newCred = ClaudeCred(accessToken: "NEW", refreshToken: "rt", expiresAt: 2,
                             scopes: ["user:profile"], subscriptionType: "max",
                             rateLimitTier: "default_claude_max_5x")
    let merged = try ClaudeMerge.merge(existing: Data(existing.utf8), newCred: newCred)
    let obj = try JSONSerialization.jsonObject(with: merged) as! [String: Any]

    // claudeAiOauth replaced
    let cao = obj["claudeAiOauth"] as! [String: Any]
    #expect(cao["accessToken"] as? String == "NEW")
    #expect(cao["rateLimitTier"] as? String == "default_claude_max_5x")
    // siblings preserved
    #expect(((obj["mcpOAuth"] as? [String: Any])?["github"] as? [String: Any])?["token"] as? String == "keep-me")
    #expect(obj["futureKey"] != nil)
}

@Test func mergeIntoEmptyCreatesClaudeAiOauth() throws {
    let cred = ClaudeCred(accessToken: "NEW", scopes: [])
    let merged = try ClaudeMerge.merge(existing: nil, newCred: cred)
    let obj = try JSONSerialization.jsonObject(with: merged) as! [String: Any]
    #expect((obj["claudeAiOauth"] as? [String: Any])?["accessToken"] as? String == "NEW")
}

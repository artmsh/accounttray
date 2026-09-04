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

/// A blob that is present but unreadable must abort the merge: writing over it would delete the
/// sibling credentials the merge exists to preserve.
@Test func refusesToMergeOverAMalformedBlob() {
    let cred = ClaudeCred(accessToken: "AT", refreshToken: nil, expiresAt: nil,
                          scopes: [], subscriptionType: nil, rateLimitTier: nil)
    #expect(throws: ClaudeMerge.MergeError.self) {
        _ = try ClaudeMerge.merge(existing: Data("not json".utf8), newCred: cred)
    }
    #expect(throws: ClaudeMerge.MergeError.self) {
        _ = try ClaudeMerge.merge(existing: Data("[1,2,3]".utf8), newCred: cred)
    }
}

import Testing
import Foundation
@testable import AccountTrayCore

@Test func serializesWithNullApiKeyAndParsesBack() throws {
    let cred = CodexCred(accessToken: "at", accountId: "acc", idToken: "id",
                         refreshToken: "rt", lastRefresh: "2026-06-08T16:45:26Z")
    let data = try CodexAuthFile.serialize(cred)
    let s = String(decoding: data, as: UTF8.self)
    #expect(s.contains("\"OPENAI_API_KEY\":null"))   // present as null, not omitted
    #expect(s.contains("\"auth_mode\":\"chatgpt\""))

    let back = try CodexAuthFile.parse(data)
    #expect(back == cred)
}

import Testing
import Foundation
@testable import AccountTrayCore

private func b64url(_ s: String) -> String {
    Data(s.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-")
        .replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
}

@Test func decodesNestedOpenAIClaim() {
    let payload = #"{"email":"a@b.com","https://api.openai.com/auth":{"chatgpt_plan_type":"plus","chatgpt_account_id":"acc-1"}}"#
    let token = "hdr.\(b64url(payload)).sig"
    let claims = JWT.decodePayload(token)
    #expect(claims?["email"] as? String == "a@b.com")
    let auth = JWT.openAIAuth(token)
    #expect(auth?["chatgpt_plan_type"] as? String == "plus")
    #expect(auth?["chatgpt_account_id"] as? String == "acc-1")
}

@Test func decodeRejectsGarbage() {
    #expect(JWT.decodePayload("not-a-jwt") == nil)
}

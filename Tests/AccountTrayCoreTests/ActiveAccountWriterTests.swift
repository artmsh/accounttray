import Testing
import Foundation
@testable import AccountTrayCore

@Test func activateClaudeMergesIntoNativeKeychain() throws {
    let store = InMemorySecretStore()
    // simulate Claude Code's existing item with mcpOAuth
    let existing = #"{"claudeAiOauth":{"accessToken":"OLD"},"mcpOAuth":{"gh":1}}"#
    try store.set(Data(existing.utf8), service: "Claude Code-credentials", account: "art")

    let writer = ActiveAccountWriter(secretStore: store, claudeAccount: "art")
    try writer.activateClaude(ClaudeCred(accessToken: "NEW", scopes: []))

    let blob = store.get(service: "Claude Code-credentials", account: "art")!
    let obj = try JSONSerialization.jsonObject(with: blob) as! [String: Any]
    #expect((obj["claudeAiOauth"] as! [String: Any])["accessToken"] as? String == "NEW")
    #expect(obj["mcpOAuth"] != nil) // preserved
}

@Test func activateCodexWritesAtomicAuthJson() throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("codex-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let authPath = dir.appendingPathComponent("auth.json")

    let writer = ActiveAccountWriter(secretStore: InMemorySecretStore(),
                                     claudeAccount: "art", codexAuthURL: authPath)
    let cred = CodexCred(accessToken: "at", accountId: "acc", idToken: "id",
                         refreshToken: "rt", lastRefresh: "2026-06-08T16:45:26Z")
    try writer.activateCodex(cred)

    let written = try Data(contentsOf: authPath)
    let back = try CodexAuthFile.parse(written)
    #expect(back.accessToken == "at")
    #expect(back.lastRefresh == "2026-06-08T16:45:26Z") // carried verbatim
}

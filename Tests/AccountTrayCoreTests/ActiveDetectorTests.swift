import Testing
import Foundation
@testable import AccountTrayCore

private func profileJSON(email: String) -> String {
    #"{"account":{"email":"\#(email)"}}"#
}

/// Identity match via /api/oauth/profile — NOT raw accessToken equality. The app-pool copy and
/// the CLI's native copy rotate independently on refresh, so byte comparison would break the
/// instant either side refreshes on its own, well before the next explicit "Use".
@Test func detectsActiveClaudeByProfileIdentity() async throws {
    let store = InMemorySecretStore()
    // native Claude item points at token "AT2", whose /profile identity is "two@x".
    try store.set(Data(#"{"claudeAiOauth":{"accessToken":"AT2"}}"#.utf8),
                  service: "Claude Code-credentials", account: "art")
    let http = StubHTTPClient()
    http.responses["https://api.anthropic.com/api/oauth/profile"] = .init(status: 200, body: Data(profileJSON(email: "two@x").utf8))
    let pool = KeychainPool(store: InMemorySecretStore())
    let a1 = Account(provider: .claude, email: "one@x")
    let a2 = Account(provider: .claude, email: "two@x")

    let det = ActiveDetector(pool: pool, nativeStore: store, http: http, claudeAccount: "art")
    #expect(await det.activeEmail(provider: .claude, candidates: [a1, a2]) == "two@x")
}

/// Regression: the token comparison this replaced would silently and permanently break the
/// "Active" marker the moment either side (app pool or the external CLI) refreshed on its own —
/// identity match must keep working across that rotation because it never compares token bytes.
@Test func survivesIndependentTokenRotationOnBothSides() async throws {
    let store = InMemorySecretStore()
    try store.set(Data(#"{"claudeAiOauth":{"accessToken":"ROTATED-NATIVE"}}"#.utf8),
                  service: "Claude Code-credentials", account: "art")
    let http = StubHTTPClient()
    http.responses["https://api.anthropic.com/api/oauth/profile"] = .init(status: 200, body: Data(profileJSON(email: "two@x").utf8))
    let pool = KeychainPool(store: InMemorySecretStore())
    let a1 = Account(provider: .claude, email: "one@x")
    let a2 = Account(provider: .claude, email: "two@x")
    // App pool's own copy has also since rotated to a different value than the native item —
    // this must not matter, since identity is resolved via /profile, not by comparing them.
    try pool.save(.claude(ClaudeCred(accessToken: "ROTATED-POOL", scopes: [])), for: a2)

    let det = ActiveDetector(pool: pool, nativeStore: store, http: http, claudeAccount: "art")
    #expect(await det.activeEmail(provider: .claude, candidates: [a1, a2]) == "two@x")
}

@Test func detectsActiveCodexByAccountId() async throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cdx-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let authURL = dir.appendingPathComponent("auth.json")
    try CodexAuthFile.serialize(CodexCred(accessToken: "x", accountId: "ACC-9", idToken: "i", refreshToken: "r", lastRefresh: "t")).write(to: authURL)

    let pool = KeychainPool(store: InMemorySecretStore())
    let a = Account(provider: .codex, email: "c@x")
    try pool.save(.codex(CodexCred(accessToken: "x", accountId: "ACC-9", idToken: "i", refreshToken: "r", lastRefresh: "t")), for: a)

    let det = ActiveDetector(pool: pool, nativeStore: InMemorySecretStore(), codexAuthURL: authURL)
    #expect(await det.activeEmail(provider: .codex, candidates: [a]) == "c@x")
}

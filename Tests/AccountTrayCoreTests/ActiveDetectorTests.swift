import Testing
import Foundation
@testable import AccountTrayCore

@Test func detectsActiveClaudeByAccessToken() throws {
    let store = InMemorySecretStore()
    // native Claude item points at token "AT2"
    try store.set(Data(#"{"claudeAiOauth":{"accessToken":"AT2"}}"#.utf8),
                  service: "Claude Code-credentials", account: "art")
    let pool = KeychainPool(store: InMemorySecretStore())
    let a1 = Account(provider: .claude, email: "one@x")
    let a2 = Account(provider: .claude, email: "two@x")
    try pool.save(.claude(ClaudeCred(accessToken: "AT1", scopes: [])), for: a1)
    try pool.save(.claude(ClaudeCred(accessToken: "AT2", scopes: [])), for: a2)

    let det = ActiveDetector(pool: pool, nativeStore: store, claudeAccount: "art")
    #expect(det.activeEmail(provider: .claude, candidates: [a1, a2]) == "two@x")
}

/// Regression: the Claude native item is owned by the external CLI and rotates independently,
/// so detection must read it live every call. A switch made outside AccountTray (here: rewriting
/// the native blob between calls) must be reflected on the next `activeEmail`. This is the contract
/// AppEnv honors by giving the detector an *uncached* native store; caching it freezes the marker.
@Test func reflectsExternalClaudeSwitchBetweenCalls() throws {
    let store = InMemorySecretStore()
    let pool = KeychainPool(store: InMemorySecretStore())
    let a1 = Account(provider: .claude, email: "one@x")
    let a2 = Account(provider: .claude, email: "two@x")
    try pool.save(.claude(ClaudeCred(accessToken: "AT1", scopes: [])), for: a1)
    try pool.save(.claude(ClaudeCred(accessToken: "AT2", scopes: [])), for: a2)
    let det = ActiveDetector(pool: pool, nativeStore: store, claudeAccount: "art")

    try store.set(Data(#"{"claudeAiOauth":{"accessToken":"AT1"}}"#.utf8),
                  service: "Claude Code-credentials", account: "art")
    #expect(det.activeEmail(provider: .claude, candidates: [a1, a2]) == "one@x")

    // External CLI switches the active account → native blob now points at AT2.
    try store.set(Data(#"{"claudeAiOauth":{"accessToken":"AT2"}}"#.utf8),
                  service: "Claude Code-credentials", account: "art")
    #expect(det.activeEmail(provider: .claude, candidates: [a1, a2]) == "two@x")
}

@Test func detectsActiveCodexByAccountId() throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("cdx-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let authURL = dir.appendingPathComponent("auth.json")
    try CodexAuthFile.serialize(CodexCred(accessToken: "x", accountId: "ACC-9", idToken: "i", refreshToken: "r", lastRefresh: "t")).write(to: authURL)

    let pool = KeychainPool(store: InMemorySecretStore())
    let a = Account(provider: .codex, email: "c@x")
    try pool.save(.codex(CodexCred(accessToken: "x", accountId: "ACC-9", idToken: "i", refreshToken: "r", lastRefresh: "t")), for: a)

    let det = ActiveDetector(pool: pool, nativeStore: InMemorySecretStore(), codexAuthURL: authURL)
    #expect(det.activeEmail(provider: .codex, candidates: [a]) == "c@x")
}

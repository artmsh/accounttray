import Testing
import Foundation
@testable import AccountTrayCore

private func profileJSON(email: String) -> String {
    #"{"account":{"email":"\#(email)"}}"#
}

/// Paths under a per-test directory that does not exist, so the marker fast path finds nothing
/// and the test exercises the keychain+profile fallback it is about. Without this the detector
/// would read the developer's own `~/.claude.json`.
private func absentMarkerURLs() -> (config: URL, record: URL) {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nomarker-\(UUID().uuidString)")
    return (dir.appendingPathComponent(".claude.json"), dir.appendingPathComponent("active-claude.json"))
}

/// Resolves /profile identity by the bearer token presented, so a test can assert the native
/// item is re-read *live* each call (token changes → answer changes) instead of one fixed body.
private struct TokenKeyedProfileClient: HTTPClient {
    let emailByToken: [String: String]
    func send(_ req: HTTPRequest) async throws -> (Data, Int) {
        let bearer = (req.headers["Authorization"] ?? "").replacingOccurrences(of: "Bearer ", with: "")
        guard let email = emailByToken[bearer] else { return (Data(), 401) }
        return (Data(profileJSON(email: email).utf8), 200)
    }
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

    let absent = absentMarkerURLs()
    let det = ActiveDetector(pool: pool, nativeStore: store, http: http, claudeAccount: "art",
                             claudeConfigURL: absent.config, claudeSwitchRecordURL: absent.record)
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

    let absent = absentMarkerURLs()
    let det = ActiveDetector(pool: pool, nativeStore: store, http: http, claudeAccount: "art",
                             claudeConfigURL: absent.config, claudeSwitchRecordURL: absent.record)
    #expect(await det.activeEmail(provider: .claude, candidates: [a1, a2]) == "two@x")
}

/// Regression: the Claude native item is owned by the external CLI and rotates independently,
/// so detection must read it live every call. A switch made outside AccountTray (here: rewriting
/// the native blob between calls) must be reflected on the next `activeEmail`. This is the contract
/// AppEnv honors by giving the detector an *uncached* native store; caching it freezes the marker.
@Test func reflectsExternalClaudeSwitchBetweenCalls() async throws {
    let store = InMemorySecretStore()
    let pool = KeychainPool(store: InMemorySecretStore())
    let a1 = Account(provider: .claude, email: "one@x")
    let a2 = Account(provider: .claude, email: "two@x")
    let http = TokenKeyedProfileClient(emailByToken: ["AT1": "one@x", "AT2": "two@x"])
    let absent = absentMarkerURLs()
    let det = ActiveDetector(pool: pool, nativeStore: store, http: http, claudeAccount: "art",
                             claudeConfigURL: absent.config, claudeSwitchRecordURL: absent.record)

    try store.set(Data(#"{"claudeAiOauth":{"accessToken":"AT1"}}"#.utf8),
                  service: "Claude Code-credentials", account: "art")
    #expect(await det.activeEmail(provider: .claude, candidates: [a1, a2]) == "one@x")

    // External CLI switches the active account → native blob now points at AT2.
    try store.set(Data(#"{"claudeAiOauth":{"accessToken":"AT2"}}"#.utf8),
                  service: "Claude Code-credentials", account: "art")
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

// MARK: - the prompt-free path

/// The whole point of the marker: once both halves are on disk, detection answers from them —
/// no read of the CLI's keychain item, and so no keychain prompt on an app whose signature
/// changes with every build. The native store here is empty and the HTTP client refuses
/// everything; a detector that touched either would return nil.
@Test func detectsActiveClaudeFromDiskWithoutTouchingTheKeychain() async throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("marker-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let cliConfig = dir.appendingPathComponent(".claude.json")
    let record = dir.appendingPathComponent("active-claude.json")
    try Data(#"{"oauthAccount":{"emailAddress":"two@x","profileFetchedAt":\#(Int(Date().timeIntervalSince1970 * 1000))}}"#.utf8)
        .write(to: cliConfig)
    try ClaudeActiveMarker.writeSwitchRecord(.init(email: "two@x", at: Date().addingTimeInterval(-60)), to: record)

    let det = ActiveDetector(pool: KeychainPool(store: InMemorySecretStore()),
                             nativeStore: InMemorySecretStore(),
                             http: StubHTTPClient(),           // answers 404 to everything
                             claudeAccount: "art",
                             claudeConfigURL: cliConfig,
                             claudeSwitchRecordURL: record)
    let candidates = [Account(provider: .claude, email: "one@x"), Account(provider: .claude, email: "two@x")]
    #expect(await det.activeEmail(provider: .claude, candidates: candidates) == "two@x")
}

/// With no `~/.claude.json` to age it against, a seeded record must not become permanently
/// authoritative: a switch made outside AccountTray would never be noticed again.
@Test func aRecordAloneIsNotTrustedWithoutACLIMarker() async throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("recordonly-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let record = dir.appendingPathComponent("active-claude.json")
    try ClaudeActiveMarker.writeSwitchRecord(.init(email: "one@x", at: Date()), to: record)

    let store = InMemorySecretStore()
    try store.set(Data(#"{"claudeAiOauth":{"accessToken":"AT2"}}"#.utf8),
                  service: "Claude Code-credentials", account: "art")
    let http = StubHTTPClient()
    http.responses["https://api.anthropic.com/api/oauth/profile"] = .init(status: 200, body: Data(profileJSON(email: "two@x").utf8))

    let det = ActiveDetector(pool: KeychainPool(store: InMemorySecretStore()), nativeStore: store, http: http,
                             claudeAccount: "art",
                             claudeConfigURL: dir.appendingPathComponent("absent.json"),
                             claudeSwitchRecordURL: record)
    let candidates = [Account(provider: .claude, email: "one@x"), Account(provider: .claude, email: "two@x")]
    #expect(await det.activeEmail(provider: .claude, candidates: candidates) == "two@x")
}

/// Right after AccountTray switches, the CLI's JSON still names the previous account — it only
/// changes when the CLI re-checks its profile. Our own switch record, being newer than
/// `profileFetchedAt`, is what the detector must believe.
@Test func ourOwnSwitchOutranksACLIMarkerTheCLIHasNotRefreshedSince() async throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("marker-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let cliConfig = dir.appendingPathComponent(".claude.json")
    let record = dir.appendingPathComponent("active-claude.json")
    let staleFetch = Date().addingTimeInterval(-3600)
    try Data(#"{"oauthAccount":{"emailAddress":"one@x","profileFetchedAt":\#(Int(staleFetch.timeIntervalSince1970 * 1000))}}"#.utf8)
        .write(to: cliConfig)
    try ClaudeActiveMarker.writeSwitchRecord(.init(email: "two@x", at: Date()), to: record)

    let det = ActiveDetector(pool: KeychainPool(store: InMemorySecretStore()),
                             nativeStore: InMemorySecretStore(), http: StubHTTPClient(),
                             claudeAccount: "art", claudeConfigURL: cliConfig, claudeSwitchRecordURL: record)
    let candidates = [Account(provider: .claude, email: "one@x"), Account(provider: .claude, email: "two@x")]
    #expect(await det.activeEmail(provider: .claude, candidates: candidates) == "two@x")
}

/// …and the CLI wins again the moment it has re-checked: by then the user may have run `/login`
/// in the terminal, and a stale switch record must not outvote what actually happened.
@Test func aCLIRefreshAfterOurSwitchWinsAgain() async throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("marker-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let cliConfig = dir.appendingPathComponent(".claude.json")
    let record = dir.appendingPathComponent("active-claude.json")
    try ClaudeActiveMarker.writeSwitchRecord(.init(email: "two@x", at: Date().addingTimeInterval(-3600)), to: record)
    try Data(#"{"oauthAccount":{"emailAddress":"one@x","profileFetchedAt":\#(Int(Date().timeIntervalSince1970 * 1000))}}"#.utf8)
        .write(to: cliConfig)

    let det = ActiveDetector(pool: KeychainPool(store: InMemorySecretStore()),
                             nativeStore: InMemorySecretStore(), http: StubHTTPClient(),
                             claudeAccount: "art", claudeConfigURL: cliConfig, claudeSwitchRecordURL: record)
    let candidates = [Account(provider: .claude, email: "one@x"), Account(provider: .claude, email: "two@x")]
    #expect(await det.activeEmail(provider: .claude, candidates: candidates) == "one@x")
}

/// The regression the record guards against: AccountTray switched to two@x, but the CLI's JSON
/// still names one@x because the CLI has not re-checked since. With no switch record — a fresh
/// install, or a switch made by a build older than the record — the marker must NOT be believed;
/// the authoritative read is what says two@x.
@Test func withoutASwitchRecordTheCLIMarkerIsNotTrusted() async throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("norecord-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let cliConfig = dir.appendingPathComponent(".claude.json")
    let record = dir.appendingPathComponent("active-claude.json")
    try Data(#"{"oauthAccount":{"emailAddress":"one@x","profileFetchedAt":1788923546004}}"#.utf8).write(to: cliConfig)

    let store = InMemorySecretStore()
    try store.set(Data(#"{"claudeAiOauth":{"accessToken":"AT2"}}"#.utf8),
                  service: "Claude Code-credentials", account: "art")
    let http = StubHTTPClient()
    http.responses["https://api.anthropic.com/api/oauth/profile"] = .init(status: 200, body: Data(profileJSON(email: "two@x").utf8))

    let det = ActiveDetector(pool: KeychainPool(store: InMemorySecretStore()), nativeStore: store, http: http,
                             claudeAccount: "art", claudeConfigURL: cliConfig, claudeSwitchRecordURL: record)
    let candidates = [Account(provider: .claude, email: "one@x"), Account(provider: .claude, email: "two@x")]
    #expect(await det.activeEmail(provider: .claude, candidates: candidates) == "two@x")

    // …and it seeds the record from what it just verified, so the next refresh needs no keychain
    // read at all. One prompt, not one per refresh.
    #expect(ClaudeActiveMarker.readSwitchRecord(at: record)?.email == "two@x")
    let offline = ActiveDetector(pool: KeychainPool(store: InMemorySecretStore()),
                                 nativeStore: InMemorySecretStore(), http: StubHTTPClient(),
                                 claudeAccount: "art", claudeConfigURL: cliConfig, claudeSwitchRecordURL: record)
    #expect(await offline.activeEmail(provider: .claude, candidates: candidates) == "two@x")
}

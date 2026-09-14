import Testing
import Foundation
@testable import AccountTrayCore

/// Who may exchange a Claude refresh token (#13). After a "Use", AccountTray's pool copy and Claude
/// Code's keychain item are one grant; the server here spends a refresh token on exchange and
/// revokes the grant when a spent one comes back, so every test can ask the one question that
/// matters: does Claude Code still hold a refresh token that works?
private struct Rig {
    let server = FakeClaudeOAuthServer()
    let poolStore: SecretStore
    let native = InMemorySecretStore()
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("shared-grant-\(UUID().uuidString)")
    let account = Account(provider: .claude, email: "cl@example.com")

    init(poolStore: SecretStore = InMemorySecretStore()) { self.poolStore = poolStore }

    var locations: NativeLocations { .sandbox(root) }
    var pool: KeychainPool { KeychainPool(store: poolStore) }
    var provider: ClaudeProvider {
        ClaudeProvider(http: server, pool: pool, nativeStore: native, locations: locations)
    }
    static var nowMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
    static var expired: Int64 { nowMs - 60_000 }

    /// Claude Code's item as the CLI writes it, with a sibling key the merge must keep.
    func installInClaudeCode(_ c: ClaudeCred) throws {
        let blob = try ClaudeMerge.merge(existing: Data(#"{"mcpOAuth":{"gh":1}}"#.utf8), newCred: c)
        try native.set(blob, service: locations.claudeService, account: locations.claudeAccount)
    }
    func claudeCode() -> ClaudeCred? {
        native.get(service: locations.claudeService, account: locations.claudeAccount).flatMap(ClaudeMerge.extractCred(from:))
    }
    func claudeCodeBlob() -> [String: Any]? {
        native.get(service: locations.claudeService, account: locations.claudeAccount)
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }
    func pooled() -> ClaudeCred? {
        if case .claude(let c)? = pool.load(for: account) { return c }
        return nil
    }
    /// Both halves of the two-marker resolution, naming `email` as active.
    func writeMarkers(naming email: String) throws {
        let switched = Date().addingTimeInterval(-3600)
        try ClaudeActiveMarker.writeSwitchRecord(.init(email: email, at: switched), to: locations.claudeSwitchRecordURL)
        let cli = #"{"oauthAccount":{"emailAddress":"\#(email)","profileFetchedAt":\#(Int64(switched.timeIntervalSince1970 * 1000) - 1000)}}"#
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(cli.utf8).write(to: locations.claudeConfigURL)
    }
    func cleanUp() { try? FileManager.default.removeItem(at: root) }
}

/// Claude Code refreshed its access token but kept the refresh token: the pool is merely behind.
/// Nothing to exchange — the fresh pair is adopted.
@Test func sharedGrantWithAFreshClaudeCodeCopyIsAdoptedWithoutAnExchange() async throws {
    let rig = Rig(); defer { rig.cleanUp() }
    let login = rig.server.login(email: rig.account.email)
    var stale = login; stale.expiresAt = Rig.expired
    try rig.pool.save(.claude(stale), for: rig.account)
    try rig.installInClaudeCode(login)

    let report = try await rig.provider.fetchUsage(.claude(stale), account: rig.account)

    #expect(!report.windows.isEmpty)
    #expect(rig.server.exchanges.isEmpty, "Claude Code owns rotation of a grant it holds")
    #expect(rig.pooled()?.expiresAt == login.expiresAt)
    #expect(rig.server.isLive(refreshToken: rig.claudeCode()?.refreshToken))
}

/// Claude Code rotated the shared grant, so the pool's refresh token is spent. Exchanging it would
/// be a reuse and revoke Claude Code's new token; the rotated pair is adopted instead, identified
/// through /profile rather than by comparing token bytes.
@Test func claudeCodeRotatedTheSharedGrantAndThePoolAdoptsItsPair() async throws {
    let rig = Rig(); defer { rig.cleanUp() }
    let login = rig.server.login(email: rig.account.email)
    var stale = login; stale.expiresAt = Rig.expired
    try rig.pool.save(.claude(stale), for: rig.account)
    let rotated = try #require(rig.server.rotateOutOfBand(login))   // Claude Code's own refresh
    try rig.installInClaudeCode(rotated)

    _ = try await rig.provider.fetchUsage(.claude(stale), account: rig.account)

    #expect(rig.server.reuses.isEmpty, "the pool presented a refresh token Claude Code had already spent")
    #expect(rig.server.exchanges.isEmpty)
    #expect(rig.pooled()?.refreshToken == rotated.refreshToken)
    #expect(rig.server.isLive(refreshToken: rig.claudeCode()?.refreshToken))
}

/// Both copies expired (Claude Code has not run): AccountTray exchanges the shared token once and
/// writes the new pair back into Claude Code's item, keeping its sibling keys and scopes.
@Test func sharedGrantExpiredOnBothSidesIsExchangedAndWrittenBack() async throws {
    let rig = Rig(); defer { rig.cleanUp() }
    let login = rig.server.login(email: rig.account.email, expiresAt: Rig.expired)
    try rig.pool.save(.claude(login), for: rig.account)
    try rig.installInClaudeCode(login)

    _ = try await rig.provider.fetchUsage(.claude(login), account: rig.account)

    let claudeCode = try #require(rig.claudeCode())
    #expect(rig.server.exchanges == [login.refreshToken!])
    #expect(claudeCode.refreshToken != login.refreshToken)
    #expect(rig.server.isLive(refreshToken: claudeCode.refreshToken))
    #expect(rig.pooled()?.refreshToken == claudeCode.refreshToken)
    #expect(!claudeCode.scopes.isEmpty)
    #expect(rig.claudeCodeBlob()?["mcpOAuth"] != nil, "write-back must merge, not overwrite")
}

/// Claude Code rotated, then sat idle past expiry: its access token cannot ask /profile, so the
/// markers attribute the item, and it is Claude Code's token — not the pool's spent one — that
/// gets exchanged.
@Test func claudeCodeRotatedThenExpiredIsIdentifiedByTheMarkers() async throws {
    let rig = Rig(); defer { rig.cleanUp() }
    let login = rig.server.login(email: rig.account.email)
    var stale = login; stale.expiresAt = Rig.expired
    try rig.pool.save(.claude(stale), for: rig.account)
    var rotated = try #require(rig.server.rotateOutOfBand(login))
    rotated.expiresAt = Rig.expired
    try rig.installInClaudeCode(rotated)
    try rig.writeMarkers(naming: rig.account.email)

    _ = try await rig.provider.fetchUsage(.claude(stale), account: rig.account)

    #expect(rig.server.reuses.isEmpty)
    #expect(rig.server.exchanges == [rotated.refreshToken!])
    #expect(rig.server.isLive(refreshToken: rig.claudeCode()?.refreshToken))
    #expect(rig.pooled()?.refreshToken == rig.claudeCode()?.refreshToken)
}

/// Claude Code is logged into another account: this account's grant is AccountTray's alone and is
/// exchanged from the pool, and Claude Code's item is not touched.
@Test func anotherAccountInClaudeCodeLeavesThisGrantToThePool() async throws {
    let rig = Rig(); defer { rig.cleanUp() }
    let mine = rig.server.login(email: rig.account.email, expiresAt: Rig.expired)
    try rig.pool.save(.claude(mine), for: rig.account)
    let theirs = rig.server.login(email: "other@example.com")
    try rig.installInClaudeCode(theirs)
    let before = rig.native.get(service: rig.locations.claudeService, account: rig.locations.claudeAccount)

    _ = try await rig.provider.fetchUsage(.claude(mine), account: rig.account)

    #expect(rig.server.exchanges == [mine.refreshToken!])
    #expect(rig.server.isLive(refreshToken: rig.pooled()?.refreshToken))
    #expect(rig.native.get(service: rig.locations.claudeService, account: rig.locations.claudeAccount) == before)
    #expect(rig.server.isLive(refreshToken: theirs.refreshToken))
}

/// A switch, the timer and a manual refresh overlap. Two fetches of one expiring credential must
/// share one exchange; two would spend the token twice.
@Test func concurrentFetchesExchangeARefreshTokenOnce() async throws {
    let rig = Rig(); defer { rig.cleanUp() }
    let mine = rig.server.login(email: rig.account.email, expiresAt: Rig.expired)
    try rig.pool.save(.claude(mine), for: rig.account)
    let provider = rig.provider

    async let a = provider.fetchUsage(.claude(mine), account: rig.account)
    async let b = provider.fetchUsage(.claude(mine), account: rig.account)
    _ = try await (a, b)
    // A third fetch from a stale pool read still presents the spent token; the ledger answers it.
    _ = try await provider.fetchUsage(.claude(mine), account: rig.account)

    #expect(rig.server.exchanges.count == 1)
    #expect(rig.server.reuses.isEmpty)
    #expect(rig.server.isLive(refreshToken: rig.pooled()?.refreshToken))
}

/// A refused refresh token is reported as such instead of falling through to a request with an
/// expired access token, and is not presented again.
@Test func aRejectedRefreshTokenFailsTheFetchAndIsNotRetried() async throws {
    let rig = Rig(); defer { rig.cleanUp() }
    let dead = ClaudeCred(accessToken: "at-dead", refreshToken: "rt-dead", expiresAt: Rig.expired, scopes: [])
    let provider = rig.provider

    await #expect(throws: ClaudeProvider.ProviderError.refreshRejected(400)) {
        _ = try await provider.fetchUsage(.claude(dead), account: rig.account)
    }
    await #expect(throws: ClaudeProvider.ProviderError.refreshRejected(400)) {
        _ = try await provider.fetchUsage(.claude(dead), account: rig.account)
    }
    #expect(rig.server.exchanges == ["rt-dead"])
}

/// The registry must hand `ClaudeProvider` the pool store the app reads. It used to build it over a
/// default `KeychainPool()` — the raw keychain — while the app's pool was the vault, so a rotated
/// pair was written where nothing read it and the vault kept the spent token.
@Test func theRegistryWritesARotatedPairIntoThePoolStoreItWasGiven() async throws {
    let rig = Rig(); defer { rig.cleanUp() }
    let mine = rig.server.login(email: rig.account.email, expiresAt: Rig.expired)
    try rig.pool.save(.claude(mine), for: rig.account)
    let registry = ProviderRegistry.all(poolStore: rig.poolStore, nativeStore: rig.native,
                                        http: rig.server, locations: rig.locations)

    _ = try await #require(registry[.claude]).fetchUsage(.claude(mine), account: rig.account)

    let stored = try #require(rig.pooled())
    #expect(stored.refreshToken != mine.refreshToken)
    #expect(rig.server.isLive(refreshToken: stored.refreshToken))
}

/// A pool store that refuses writes until told otherwise — a vault that is briefly unreachable.
private final class FlakyStore: SecretStore, @unchecked Sendable {
    let inner = InMemorySecretStore()
    private let lock = NSLock()
    private var _failing = false
    var failing: Bool {
        get { lock.withLock { _failing } }
        set { lock.withLock { _failing = newValue } }
    }
    struct Refused: Error {}
    func get(service: String, account: String) -> Data? { inner.get(service: service, account: account) }
    func set(_ data: Data, service: String, account: String) throws {
        if failing { throw Refused() }
        try inner.set(data, service: service, account: account)
    }
    func delete(service: String, account: String) throws { try inner.delete(service: service, account: account) }
}

/// After an exchange the old refresh token is dead, so a save that fails must neither fail the row
/// nor be forgotten: the next fetch still reads the old token from the pool, and must neither
/// present it again nor lose the pair once the store is back.
@Test func aRotatedPairTheStoreRefusedIsKeptAndSavedLater() async throws {
    let flaky = FlakyStore()
    let rig = Rig(poolStore: flaky); defer { rig.cleanUp() }
    let mine = rig.server.login(email: rig.account.email, expiresAt: Rig.expired)
    try rig.pool.save(.claude(mine), for: rig.account)
    let provider = rig.provider

    flaky.failing = true
    let first = try await provider.fetchUsage(.claude(mine), account: rig.account)
    #expect(!first.windows.isEmpty, "the refreshed token still serves this fetch")
    #expect(rig.pooled()?.refreshToken == mine.refreshToken)

    flaky.failing = false
    _ = try await provider.fetchUsage(.claude(try #require(rig.pooled())), account: rig.account)

    #expect(rig.server.exchanges.count == 1)
    #expect(rig.server.reuses.isEmpty)
    #expect(rig.server.isLive(refreshToken: rig.pooled()?.refreshToken))
}

/// The pool key is the email as the user typed it; /profile answers in the provider's casing. A
/// case-sensitive match would call Claude Code's rotated grant "another account" and exchange the
/// pool's spent refresh token — a reuse that revokes Claude Code's login.
@Test func profileEmailMatchesThePooledAccountIgnoringCase() async throws {
    let rig = Rig(); defer { rig.cleanUp() }
    let typed = Account(provider: .claude, email: "Cl@Example.com")
    let login = rig.server.login(email: "cl@example.com")
    var stale = login; stale.expiresAt = Rig.expired
    try rig.pool.save(.claude(stale), for: typed)
    let rotated = try #require(rig.server.rotateOutOfBand(login))
    try rig.installInClaudeCode(rotated)

    _ = try await rig.provider.fetchUsage(.claude(stale), account: typed)

    #expect(rig.server.reuses.isEmpty, "a casing difference must not read as a different account")
    if case .claude(let c)? = rig.pool.load(for: typed) { #expect(c.refreshToken == rotated.refreshToken) }
    else { Issue.record("pool lost the credential") }
    #expect(rig.server.isLive(refreshToken: rig.claudeCode()?.refreshToken))
}

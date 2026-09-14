import Testing
import Foundation
@testable import AccountTrayCore

/// A "Use" overwrites the provider-native location, and the native copy is the one its CLI has
/// kept refreshing. If the pool still holds the departing account's older tokens, switching back
/// later installs a refresh token the provider has already spent — Codex answers that with
/// `refresh_token_reused`, Claude by logging Claude Code out (#13). So the departing native copy is
/// adopted into the pool first, but only when it can be attributed to a pooled account.
private struct SwitchRig {
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("switcher-\(UUID().uuidString)")
    let poolStore = InMemorySecretStore()
    let native = InMemorySecretStore()
    let server = FakeClaudeOAuthServer()

    var locations: NativeLocations { .sandbox(root) }
    var pool: KeychainPool { KeychainPool(store: poolStore) }
    var switcher: AccountSwitcher {
        AccountSwitcher(pool: pool, nativeStore: native, locations: locations, http: server)
    }

    func codexAuth() throws -> CodexCred { try CodexAuthFile.parse(Data(contentsOf: locations.codexAuthURL)) }
    func writeCodexAuth(_ c: CodexCred) throws {
        try AtomicFile.write(CodexAuthFile.serialize(c), to: locations.codexAuthURL)
    }
    func claudeCode() -> ClaudeCred? {
        native.get(service: locations.claudeService, account: locations.claudeAccount).flatMap(ClaudeMerge.extractCred(from:))
    }
    func pooled(_ a: Account) -> Credential? { pool.load(for: a) }
    func cleanUp() { try? FileManager.default.removeItem(at: root) }
}

private func idToken(email: String, accountId: String) -> String {
    let payload = #"{"email":"\#(email)","https://api.openai.com/auth":{"chatgpt_account_id":"\#(accountId)","chatgpt_plan_type":"plus"}}"#
    let b64 = Data(payload.utf8).base64EncodedString()
        .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        .replacingOccurrences(of: "=", with: "")
    return "e30.\(b64).sig"
}

private func codexCred(email: String, accountId: String, rt: String) -> CodexCred {
    CodexCred(accessToken: "at-\(rt)", accountId: accountId, idToken: idToken(email: email, accountId: accountId),
              refreshToken: rt, lastRefresh: "2026-09-14T00:00:00Z")
}

@Test func switchingBackToACodexAccountInstallsTheTokensItsCLIRotated() async throws {
    let rig = SwitchRig(); defer { rig.cleanUp() }
    let one = Account(provider: .codex, email: "one@example.com")
    let two = Account(provider: .codex, email: "two@example.com")
    try rig.pool.save(.codex(codexCred(email: one.email, accountId: "acc-1", rt: "rt-1")), for: one)
    try rig.pool.save(.codex(codexCred(email: two.email, accountId: "acc-2", rt: "rt-2")), for: two)
    let rotatedByCLI = codexCred(email: one.email, accountId: "acc-1", rt: "rt-1b")
    try rig.writeCodexAuth(rotatedByCLI)

    try await rig.switcher.activate(two, candidates: [one, two])
    #expect(rig.pooled(one) == .codex(rotatedByCLI), "the departing account's rotated tokens were dropped")
    #expect(try rig.codexAuth().accountId == "acc-2")

    try await rig.switcher.activate(one, candidates: [one, two])
    #expect(try rig.codexAuth().refreshToken == "rt-1b")
}

/// ChatGPT workspace members can share an account id; the id token's email decides which pooled
/// account the file belongs to, and a file that matches none is not adopted anywhere.
@Test func codexAdoptionNeedsTheIdTokenEmailWhenAccountIdsCollide() async throws {
    let rig = SwitchRig(); defer { rig.cleanUp() }
    let alice = Account(provider: .codex, email: "alice@team.example")
    let bob = Account(provider: .codex, email: "bob@team.example")
    let other = Account(provider: .codex, email: "other@example.com")
    let aliceOld = codexCred(email: alice.email, accountId: "team", rt: "rt-a")
    let bobOld = codexCred(email: bob.email, accountId: "team", rt: "rt-b")
    try rig.pool.save(.codex(aliceOld), for: alice)
    try rig.pool.save(.codex(bobOld), for: bob)
    try rig.pool.save(.codex(codexCred(email: other.email, accountId: "solo", rt: "rt-o")), for: other)
    let bobLive = codexCred(email: bob.email, accountId: "team", rt: "rt-b2")
    try rig.writeCodexAuth(bobLive)

    try await rig.switcher.activate(other, candidates: [alice, bob, other])

    #expect(rig.pooled(alice) == .codex(aliceOld))
    #expect(rig.pooled(bob) == .codex(bobLive))
}

@Test func aCodexFileOfAnUnknownAccountIsNotAdopted() async throws {
    let rig = SwitchRig(); defer { rig.cleanUp() }
    let one = Account(provider: .codex, email: "one@example.com")
    let saved = codexCred(email: one.email, accountId: "acc-1", rt: "rt-1")
    try rig.pool.save(.codex(saved), for: one)
    try rig.writeCodexAuth(codexCred(email: "stranger@example.com", accountId: "acc-x", rt: "rt-x"))

    try await rig.switcher.activate(one, candidates: [one])

    #expect(rig.pooled(one) == .codex(saved))
    #expect(try rig.codexAuth().refreshToken == "rt-1")
}

/// Claude Code rotated the departing account's grant: its item holds the only live refresh token.
/// It is attributed through /profile, adopted, and is what switching back installs.
@Test func switchingAwayFromClaudeAdoptsTheGrantClaudeCodeRotated() async throws {
    let rig = SwitchRig(); defer { rig.cleanUp() }
    let a = Account(provider: .claude, email: "a@example.com")
    let b = Account(provider: .claude, email: "b@example.com")
    let aLogin = rig.server.login(email: a.email)
    try rig.pool.save(.claude(aLogin), for: a)
    try rig.pool.save(.claude(rig.server.login(email: b.email)), for: b)
    try await rig.switcher.activate(a, candidates: [a, b])
    let rotated = try #require(rig.server.rotateOutOfBand(aLogin))     // Claude Code refreshes
    let blob = try ClaudeMerge.merge(existing: rig.native.get(service: rig.locations.claudeService,
                                                              account: rig.locations.claudeAccount),
                                     newCred: rotated)
    try rig.native.set(blob, service: rig.locations.claudeService, account: rig.locations.claudeAccount)

    try await rig.switcher.activate(b, candidates: [a, b])
    guard case .claude(let pooledA)? = rig.pooled(a) else { Issue.record("no pooled A"); return }
    #expect(pooledA.refreshToken == rotated.refreshToken)

    try await rig.switcher.activate(a, candidates: [a, b])
    #expect(rig.server.isLive(refreshToken: rig.claudeCode()?.refreshToken),
            "switching back installed a refresh token Claude Code had already spent")
}

/// A Claude Code login AccountTray does not manage is overwritten by the switch, as before, but is
/// never written into some pooled account's slot.
@Test func aClaudeCodeLoginOfAnUnpooledAccountIsNotAdopted() async throws {
    let rig = SwitchRig(); defer { rig.cleanUp() }
    let a = Account(provider: .claude, email: "a@example.com")
    let aLogin = rig.server.login(email: a.email)
    try rig.pool.save(.claude(aLogin), for: a)
    let stranger = rig.server.login(email: "stranger@example.com")
    try rig.native.set(try ClaudeMerge.merge(existing: nil, newCred: stranger),
                       service: rig.locations.claudeService, account: rig.locations.claudeAccount)

    try await rig.switcher.activate(a, candidates: [a])

    #expect(rig.pooled(a) == .claude(aLogin))
    #expect(rig.claudeCode()?.refreshToken == aLogin.refreshToken)
}

/// Adoption that cannot be stored must stop the switch: the switch is about to overwrite the only
/// current copy of the departing account's tokens.
@Test func aSwitchWhoseAdoptionCannotBeSavedDoesNotOverwriteTheNativeCopy() async throws {
    struct ReadOnly: SecretStore {
        let inner: InMemorySecretStore
        struct Refused: Error {}
        func get(service: String, account: String) -> Data? { inner.get(service: service, account: account) }
        func set(_ data: Data, service: String, account: String) throws { throw Refused() }
        func delete(service: String, account: String) throws { throw Refused() }
    }
    let rig = SwitchRig(); defer { rig.cleanUp() }
    let one = Account(provider: .codex, email: "one@example.com")
    let two = Account(provider: .codex, email: "two@example.com")
    try rig.pool.save(.codex(codexCred(email: one.email, accountId: "acc-1", rt: "rt-1")), for: one)
    try rig.pool.save(.codex(codexCred(email: two.email, accountId: "acc-2", rt: "rt-2")), for: two)
    try rig.writeCodexAuth(codexCred(email: one.email, accountId: "acc-1", rt: "rt-1b"))
    let switcher = AccountSwitcher(pool: KeychainPool(store: ReadOnly(inner: rig.poolStore)),
                                   nativeStore: rig.native, locations: rig.locations, http: rig.server)

    await #expect(throws: (any Error).self) { try await switcher.activate(two, candidates: [one, two]) }
    #expect(try rig.codexAuth().refreshToken == "rt-1b")
}

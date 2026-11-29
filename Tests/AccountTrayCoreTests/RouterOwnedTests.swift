import Testing
import Foundation
@testable import AccountTrayCore

/// An account marked `refreshedBy: "switchyard"` belongs to the router, which imported the vault
/// item and is now the grant's only rotator (switchyard#186). Codex rotates refresh tokens and
/// treats a spent one presented again as reuse, so AccountTray must never exchange the pool copy's
/// refresh token, nor write anything back over the router's import source.

/// Counts every write and delete, so "zero pool writes" is asserted rather than inferred.
private final class CountingSecretStore: SecretStore, @unchecked Sendable {
    let inner = InMemorySecretStore()
    private let lock = NSLock()
    private var _writes = 0
    var writes: Int { lock.withLock { _writes } }
    func get(service: String, account: String) -> Data? { inner.get(service: service, account: account) }
    func set(_ data: Data, service: String, account: String) throws {
        lock.withLock { _writes += 1 }
        try inner.set(data, service: service, account: account)
    }
    func delete(service: String, account: String) throws {
        lock.withLock { _writes += 1 }
        try inner.delete(service: service, account: account)
    }
}

/// `/wham/usage` by bearer token (401 for anything else); counts refresh exchanges, which would
/// succeed if attempted — so a zero count is the code's choice, not the stub's.
private final class CodexHTTP: HTTPClient, @unchecked Sendable {
    let goodTokens: Set<String>
    let refusal: Int
    private let lock = NSLock()
    private var _refreshes = 0
    var refreshes: Int { lock.withLock { _refreshes } }
    init(goodTokens: Set<String>, refusal: Int = 401) { self.goodTokens = goodTokens; self.refusal = refusal }
    func send(_ req: HTTPRequest) async throws -> (Data, Int) {
        switch req.url.absoluteString {
        case "https://chatgpt.com/backend-api/wham/usage":
            let token = (req.headers["Authorization"] ?? "").replacingOccurrences(of: "Bearer ", with: "")
            return goodTokens.contains(token) ? (Data(Fixtures.codexUsageResponse.utf8), 200) : (Data(), refusal)
        case "https://auth.openai.com/oauth/token":
            lock.withLock { _refreshes += 1 }
            return (Data(#"{"access_token":"new","id_token":"\#(idToken)","refresh_token":"rt-2"}"#.utf8), 200)
        default:
            return (Data(), 404)
        }
    }
}

private func jwt(_ payload: String) -> String {
    func b64(_ s: String) -> String {
        Data(s.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    return "\(b64(#"{"alg":"none"}"#)).\(b64(payload)).sig"
}

private let idToken = jwt(#"{"email":"a@x","https://api.openai.com/auth":{"chatgpt_account_id":"acct-1"}}"#)
private let stale = CodexCred(accessToken: "old", accountId: "acct-1", idToken: idToken,
                              refreshToken: "rt-spent", lastRefresh: "")
private let owned = Account(provider: .codex, email: "a@x", refreshedBy: Account.switchyard)
private let noAuthFile = URL(fileURLWithPath: "/nonexistent/auth.json")
private let noLog = CodexUsageStore(dbPath: "/nonexistent/logs_2.sqlite")

private func rig(_ http: CodexHTTP, authURL: URL = noAuthFile) throws -> (CodexProvider, CountingSecretStore) {
    let store = CountingSecretStore()
    try KeychainPool(store: store.inner).save(.codex(stale), for: owned)   // seeded behind the counter
    return (CodexProvider(usageStore: noLog, http: http, authURL: authURL, pool: KeychainPool(store: store)), store)
}

@Test func routerOwnedCodexRefusedTokenIsNeverRefreshedOrWritten() async throws {
    let http = CodexHTTP(goodTokens: ["new"])
    let (p, store) = try rig(http)
    for _ in 0..<2 {   // a timer fetch after a manual one: still no exchange
        await #expect(throws: RouterOwnedTokenRefused(owner: "switchyard", status: 401)) {
            _ = try await p.fetchUsage(.codex(stale), account: owned)
        }
    }
    #expect(http.refreshes == 0)
    #expect(store.writes == 0)
    #expect(KeychainPool(store: store).load(for: owned) == .codex(stale))
}

@Test func routerOwnedCodexCarriesTheRefusalStatus() async throws {
    let (p, _) = try rig(CodexHTTP(goodTokens: [], refusal: 403))
    await #expect(throws: RouterOwnedTokenRefused(owner: "switchyard", status: 403)) {
        _ = try await p.fetchUsage(.codex(stale), account: owned)
    }
}

/// A token the router has not yet outlived still reads usage, with nothing written.
@Test func routerOwnedCodexReadsUsageWithTheStoredToken() async throws {
    let http = CodexHTTP(goodTokens: ["old"])
    let (p, store) = try rig(http)
    let report = try await p.fetchUsage(.codex(stale), account: owned)
    #expect(report.windows.count == 2)
    #expect(http.refreshes == 0)
    #expect(store.writes == 0)
}

/// The CLI signed in as the same account: its `auth.json` is read for the fetch but is not copied
/// into the router's pool slot.
@Test func routerOwnedCodexReadsAuthJsonButDoesNotAdoptIt() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let authURL = dir.appendingPathComponent("auth.json")
    try CodexAuthFile.serialize(CodexCred(accessToken: "cli", accountId: "acct-1", idToken: idToken,
                                          refreshToken: "rt-cli", lastRefresh: "")).write(to: authURL)
    let http = CodexHTTP(goodTokens: ["cli"])
    let (p, store) = try rig(http, authURL: authURL)
    let report = try await p.fetchUsage(.codex(stale), account: owned)
    #expect(report.windows.count == 2)
    #expect(http.refreshes == 0)
    #expect(store.writes == 0)
}

@Test func theMarkerCountsOnlyWhereSwitchyardImports() {
    #expect(Account(provider: .gemini, email: "a@x", refreshedBy: "switchyard").isRouterOwned)
    #expect(Account(provider: .codex, email: "a@x", refreshedBy: "some-future-router").isRouterOwned)
    #expect(!Account(provider: .claude, email: "a@x", refreshedBy: "switchyard").isRouterOwned)
}

@Test func routerOwnedRefusalIsNotASignOut() {
    #expect(!FetchFailure.needsLogin(RouterOwnedTokenRefused(owner: "switchyard", status: 401)))
}

/// The unmarked path is unchanged: the same refusal on an AccountTray-owned account refreshes.
@Test func unmarkedCodexStillRefreshes() async throws {
    let http = CodexHTTP(goodTokens: ["new"])
    let store = CountingSecretStore()
    let p = CodexProvider(usageStore: noLog, http: http, authURL: noAuthFile, pool: KeychainPool(store: store))
    _ = try await p.fetchUsage(.codex(stale), account: Account(provider: .codex, email: "a@x"))
    #expect(http.refreshes == 1)
    #expect(store.writes == 1)
}

// MARK: - Switching

/// "Use" would install the pool's spent refresh token into `~/.codex/auth.json`, and the CLI
/// would present it — reuse against the router's grant.
@Test func routerOwnedCodexCannotBeSwitchedTo() async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ro-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let locations = NativeLocations.sandbox(root)
    let pool = KeychainPool(store: InMemorySecretStore())
    try pool.save(.codex(stale), for: owned)
    let s = AccountSwitcher(pool: pool, nativeStore: InMemorySecretStore(), locations: locations,
                            http: StubHTTPClient())
    await #expect(throws: AccountSwitcher.SwitchError.routerOwned) {
        try await s.activate(owned, candidates: [owned])
    }
    #expect(!FileManager.default.fileExists(atPath: locations.codexAuthURL.path))
}

/// Switching away from the CLI's account adopts `auth.json` into that account's pool slot — but
/// not into a router-owned one.
@Test func switchingAwayDoesNotAdoptIntoARouterOwnedSlot() async throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("ro-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let locations = NativeLocations.sandbox(root)
    let poolStore = InMemorySecretStore()
    let pool = KeychainPool(store: poolStore)
    let other = Account(provider: .codex, email: "b@x")
    let otherID = jwt(#"{"email":"b@x","https://api.openai.com/auth":{"chatgpt_account_id":"acct-2"}}"#)
    try pool.save(.codex(stale), for: owned)
    try pool.save(.codex(CodexCred(accessToken: "b", accountId: "acct-2", idToken: otherID,
                                   refreshToken: "rt-b", lastRefresh: "")), for: other)
    try AtomicFile.write(CodexAuthFile.serialize(CodexCred(accessToken: "cli", accountId: "acct-1", idToken: idToken,
                                                           refreshToken: "rt-cli", lastRefresh: "")),
                         to: locations.codexAuthURL)
    let s = AccountSwitcher(pool: pool, nativeStore: InMemorySecretStore(), locations: locations,
                            http: StubHTTPClient())
    try await s.activate(other, candidates: [owned, other])
    #expect(pool.load(for: owned) == .codex(stale))
}

// MARK: - Antigravity

private let googleToken = "https://oauth2.googleapis.com/token"
private let loadCodeAssist = "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist"
private let quotaSummary = "https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary"

/// Google refresh tokens do not rotate, so refreshing alongside the router is safe; writing the
/// result (or the project/tier `loadCodeAssist` reports) over the router's import source is not.
/// The refreshed token is kept in memory so the next poll does not exchange again.
@Test func routerOwnedAntigravityRefreshesInMemoryOnly() async throws {
    let http = StubHTTPClient()
    http.responses[googleToken] = .init(status: 200,
        body: Data(#"{"access_token":"fresh","expires_in":3600,"token_type":"Bearer"}"#.utf8))
    http.responses[loadCodeAssist] = .init(status: 200, body: Data(Fixtures.geminiLoad.utf8))
    http.responses[quotaSummary] = .init(status: 200, body: Data(Fixtures.antigravityQuotaSummary.utf8))
    let store = CountingSecretStore()
    let acc = Account(provider: .gemini, email: "a@x", refreshedBy: Account.switchyard)
    let expired = GeminiCred(accessToken: "stale", refreshToken: "r", idToken: "i", expiryDate: 1,
                             scope: "s", tokenType: "Bearer", clientID: OAuthBuilders.antigravityClientID)
    let p = GeminiProvider(http: http, pool: KeychainPool(store: store))
    let first = try await p.fetchUsage(.gemini(expired), account: acc)
    let second = try await p.fetchUsage(.gemini(expired), account: acc)
    #expect(first.windows.count == 4)
    #expect(second.windows.count == 4)
    #expect(http.seen.filter { $0 == googleToken }.count == 1)
    #expect(store.writes == 0)
}

// MARK: - Config

@Test func configWithoutTheMarkerStillDecodes() throws {
    let json = #"{"refreshIntervalSec":300,"accounts":[{"provider":"codex","email":"a@x"}]}"#
    let cfg = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
    #expect(cfg.accounts == [Account(provider: .codex, email: "a@x")])
    #expect(cfg.unreadableAccounts.isEmpty)
    #expect(!cfg.accounts[0].isRouterOwned)
}

@Test func theMarkerRoundTripsAndIsOmittedWhenOff() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("ro-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    try AppConfig(accounts: [owned, Account(provider: .codex, email: "b@x")]).save(to: url)
    let text = try String(contentsOf: url, encoding: .utf8)
    #expect(text.components(separatedBy: "refreshedBy").count == 2)   // once: off is not written
    #expect(text.contains(#""refreshedBy" : "switchyard""#))
    let back = try AppConfig.load(from: url)
    #expect(back.accounts.first?.isRouterOwned == true)
    #expect(back.accounts.last?.isRouterOwned == false)
}

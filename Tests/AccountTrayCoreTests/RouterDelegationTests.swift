import Testing
import Foundation
@testable import AccountTrayCore

/// A router-owned Codex account with `switchyard` configured holds a router-minted delegation
/// (`sycdx_…`) and refreshes it at switchyard, never at OpenAI (switchyard dk 1107, accounttray
/// dk 1108). The stub below is a router that checks what it is sent: bearer key, label, the CLI's
/// JSON refresh body. A request it does not expect is a 404 and recorded, so "never called" is
/// asserted from the log.

private let base = "https://sy.test"
private let surrogate = "sycdx_" + String(repeating: "A", count: 43)
private let delegationKey = "dk-secret"

private func jwt(_ payload: String) -> String {
    func b64(_ s: String) -> String {
        Data(s.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    return "\(b64(#"{"alg":"none"}"#)).\(b64(payload)).sig"
}
private let idToken = jwt(#"{"email":"a@x","https://api.openai.com/auth":{"chatgpt_account_id":"acct-1"}}"#)
private let realPair = CodexCred(accessToken: "old", accountId: "acct-1", idToken: idToken,
                                 refreshToken: "rt-real", lastRefresh: "")
private let delegated = CodexCred(accessToken: "dead", accountId: "acct-1", idToken: idToken,
                                  refreshToken: surrogate, lastRefresh: "")
private let owned = Account(provider: .codex, email: "a@x", refreshedBy: Account.switchyard)
private let noAuthFile = URL(fileURLWithPath: "/nonexistent/auth.json")
private let noLog = CodexUsageStore(dbPath: "/nonexistent/logs_2.sqlite")

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var t = Date(timeIntervalSince1970: 1_800_000_000)
    var now: Date { lock.withLock { t } }
    func advance(_ s: TimeInterval) { lock.withLock { t += s } }
}

private struct Sent { let method: String; let url: String; let headers: [String: String]; let body: Data? }

private final class Router: HTTPClient, @unchecked Sendable {
    private let lock = NSLock()
    private var _sent: [Sent] = []
    var sent: [Sent] { lock.withLock { _sent } }
    var goodTokens: Set<String> = ["at-router-1", "at-router-2"]
    var accountsJSON: (Int, String) = (200, #"[{"id":31,"email":"A@X","enabled":true,"grant_dead":false}]"#)
    var mintAnswer: (Int, String) = (201, #"{"OPENAI_API_KEY":null,"tokens":{"id_token":"\#(idToken)","access_token":"at-router-1","refresh_token":"\#(surrogate)","account_id":"acct-1"},"last_refresh":"2026-12-01T00:00:00Z"}"#)
    var tokenAnswer: (Int, String) = (200, #"{"access_token":"at-router-2","id_token":"\#(idToken)","refresh_token":"\#(surrogate)","token_type":"Bearer","expires_in":864000}"#)
    var dashboardHTML = ""

    func count(_ suffix: String) -> Int { sent.filter { $0.url.hasSuffix(suffix) }.count }
    func last(_ suffix: String) -> Sent? { sent.last { $0.url.hasSuffix(suffix) } }
    var openAIRefreshes: Int { sent.filter { $0.url.contains("auth.openai.com") }.count }

    func send(_ req: HTTPRequest) async throws -> (Data, Int) {
        lock.withLock { _sent.append(Sent(method: req.method, url: req.url.absoluteString, headers: req.headers, body: req.body)) }
        let url = req.url.absoluteString
        switch (req.method, url) {
        case ("GET", "https://chatgpt.com/backend-api/wham/usage"):
            let token = (req.headers["Authorization"] ?? "").replacingOccurrences(of: "Bearer ", with: "")
            return goodTokens.contains(token) ? (Data(Fixtures.codexUsageResponse.utf8), 200) : (Data(), 401)
        case ("GET", "\(base)/codex/accounts.json"):
            return (Data(accountsJSON.1.utf8), accountsJSON.0)
        case ("GET", "\(base)/provider-accounts?provider=codex"):
            return (Data(dashboardHTML.utf8), 200)
        case ("POST", "\(base)/codex/accounts/31/delegations"):
            guard req.headers["Authorization"] == "Bearer \(delegationKey)" else { return (Data(), 401) }
            return (Data(mintAnswer.1.utf8), mintAnswer.0)
        case ("POST", "\(base)/codex/oauth/token"):
            return (Data(tokenAnswer.1.utf8), tokenAnswer.0)
        case ("POST", "https://auth.openai.com/oauth/token"):
            // Would succeed, so a zero count is the code's choice.
            return (Data(#"{"access_token":"openai","id_token":"\#(idToken)","refresh_token":"rt-2"}"#.utf8), 200)
        default:
            return (Data(), 404)
        }
    }
}

private func json(_ data: Data?) -> [String: String]? {
    data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: String] }
}

private final class KeyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var key: String?
    init(_ key: String? = nil) { self.key = key }
    func set(_ k: String?) { lock.withLock { key = k } }
    func get() -> String? { lock.withLock { key } }
}

private struct Rig {
    let router = Router()
    let clock = Clock()
    let pool = KeychainPool(store: InMemorySecretStore())
    let broker: SwitchyardBroker
    init(key: String? = delegationKey) { self.init(keyBox: KeyBox(key)) }
    init(keyBox: KeyBox) {
        let clock = self.clock
        broker = SwitchyardBroker(settings: SwitchyardSettings(url: base + "/"), http: router,
                                  now: { clock.now }, hostName: "MBP.local", readKey: { _ in keyBox.get() })
    }
    func provider(authURL: URL = noAuthFile) -> CodexProvider {
        CodexProvider(usageStore: noLog, http: router, authURL: authURL, pool: pool, broker: broker)
    }
    var stored: CodexCred? { if case .codex(let c)? = pool.load(for: owned) { return c } else { return nil } }
}

// MARK: - Mint

@Test func aRealPoolCopyIsReplacedByAMintedDelegation() async throws {
    let rig = Rig()
    try rig.pool.save(.codex(realPair), for: owned)
    let report = try await rig.provider().fetchUsage(.codex(realPair), account: owned)
    #expect(report.windows.count == 2)
    #expect(rig.stored?.refreshToken == surrogate)
    #expect(rig.stored?.accessToken == "at-router-1")
    let mint = try #require(rig.router.last("/codex/accounts/31/delegations"))
    #expect(mint.headers["Authorization"] == "Bearer \(delegationKey)")
    #expect(mint.headers["Content-Type"] == "application/json")
    #expect(json(mint.body) == ["label": "accounttray@mbp"])
    #expect(rig.router.openAIRefreshes == 0)
}

@Test func aMissingPoolCopyIsMintedNotSignedOut() async throws {
    let rig = Rig()
    let pool = rig.pool
    let coord = UsageCoordinator(providers: [.codex: rig.provider()]) { pool.load(for: $0) }
    let results = await coord.fetchAll([owned])
    #expect(try results[owned]?.get().windows.count == 2)
    #expect(rig.stored?.refreshToken == surrogate)
}

@Test func theRouterAccountIsFoundOnTheDashboardWithoutTheJSONListing() async throws {
    let rig = Rig()
    rig.router.accountsJSON = (404, "")
    rig.router.dashboardHTML = #"<tr><button data-ping-choice="7" data-ping-choice-label="b@x"></button><button data-ping-choice="31" data-ping-choice-label="a@x">"#
    _ = try await rig.provider().fetchUsage(.codex(realPair), account: owned)
    #expect(rig.router.count("/codex/accounts/31/delegations") == 1)
}

@Test func aDeadRouterGrantIsNotMintedAndReadsQuietly() async throws {
    let rig = Rig()
    rig.router.accountsJSON = (200, #"[{"id":31,"email":"a@x","enabled":true,"grant_dead":true}]"#)
    rig.router.goodTokens = []
    try rig.pool.save(.codex(realPair), for: owned)
    await #expect(throws: RouterDelegationRefused(reason: "grant dead in switchyard")) {
        _ = try await rig.provider().fetchUsage(.codex(realPair), account: owned)
    }
    #expect(rig.router.count("/delegations") == 0)
    #expect(rig.stored == realPair)
    #expect(!FetchFailure.needsLogin(RouterDelegationRefused(reason: "x")))
}

/// Until a delegation exists, the real pair's access token still reads usage, and is never refreshed.
@Test func aFailedMintStillReadsWithTheRealAccessToken() async throws {
    let rig = Rig(key: nil)
    rig.router.goodTokens = ["old"]
    let report = try await rig.provider().fetchUsage(.codex(realPair), account: owned)
    #expect(report.windows.count == 2)
    #expect(rig.router.count("/delegations") == 0)
    #expect(rig.router.openAIRefreshes == 0)
}

/// Missing setup is said quietly and is not held against the hourly throttle: the key file (or the
/// router's key) is provisioned out of band, and the next fetch should pick it up.
@Test func missingSetupIsSaidQuietlyAndNotThrottled() async throws {
    let keyBox = KeyBox()
    let rig = Rig(keyBox: keyBox)
    rig.router.goodTokens = []
    await #expect(throws: RouterDelegationRefused.self) {
        _ = try await rig.provider().fetchUsage(.codex(realPair), account: owned)
    }
    #expect(rig.router.count("/delegations") == 0)
    keyBox.set(delegationKey)
    rig.router.mintAnswer = (503, #"{"error":"CODEX_DELEGATION_KEY is not set"}"#)
    await #expect(throws: RouterDelegationRefused(reason: "CODEX_DELEGATION_KEY is not set")) {
        _ = try await rig.provider().fetchUsage(.codex(realPair), account: owned)
    }
    rig.router.mintAnswer = Router().mintAnswer
    rig.router.goodTokens = ["at-router-1"]
    _ = try await rig.provider().fetchUsage(.codex(realPair), account: owned)
    #expect(rig.stored?.refreshToken == surrogate)
}

@Test func twoRouterAccountsUnderOneEmailAreNotGuessedBetween() async throws {
    let rig = Rig()
    rig.router.accountsJSON = (200, #"[{"id":31,"email":"a@x","enabled":true,"grant_dead":false},{"id":32,"email":"a@x","enabled":true,"grant_dead":false}]"#)
    rig.router.goodTokens = []
    await #expect(throws: RouterDelegationRefused(reason: "2 switchyard Codex accounts for a@x")) {
        _ = try await rig.provider().fetchUsage(.codex(realPair), account: owned)
    }
    #expect(rig.router.count("/delegations") == 0)
}

@Test func aDelegationForAnotherChatGPTAccountIsNotStored() async throws {
    let rig = Rig()
    rig.router.goodTokens = []
    try rig.pool.save(.codex(realPair), for: owned)
    let elsewhere = CodexCred(accessToken: "old", accountId: "acct-9", idToken: idToken, refreshToken: "rt-real", lastRefresh: "")
    await #expect(throws: RouterDelegationRefused.self) {
        _ = try await rig.provider().fetchUsage(.codex(elsewhere), account: owned)
    }
    #expect(rig.stored == realPair)
}

@Test func aMintThatAnswersARealPairIsRefusedAndNotStored() async throws {
    let rig = Rig()
    rig.router.mintAnswer = (201, #"{"OPENAI_API_KEY":null,"tokens":{"id_token":"\#(idToken)","access_token":"at-router-1","refresh_token":"rt-real-2","account_id":"acct-1"},"last_refresh":""}"#)
    rig.router.goodTokens = []
    try rig.pool.save(.codex(realPair), for: owned)
    await #expect(throws: RouterDelegationRefused(reason: "switchyard answered a non-delegated token")) {
        _ = try await rig.provider().fetchUsage(.codex(realPair), account: owned)
    }
    #expect(rig.stored == realPair)
}

/// switchyard omits `id_token` when its grant has none: the delegation is still taken, and keeps
/// the pool copy's id token so the plan and the CLI's `auth.json` keep one.
@Test func aDelegationWithoutAnIdTokenKeepsThePoolCopysOne() async throws {
    let rig = Rig()
    rig.router.mintAnswer = (201, #"{"OPENAI_API_KEY":null,"tokens":{"access_token":"at-router-1","refresh_token":"\#(surrogate)","account_id":"acct-1"},"last_refresh":"2026-12-01T00:00:00Z"}"#)
    try rig.pool.save(.codex(realPair), for: owned)
    _ = try await rig.provider().fetchUsage(.codex(realPair), account: owned)
    #expect(rig.stored?.refreshToken == surrogate)
    #expect(rig.stored?.idToken == idToken)
    let fresh = Rig()
    fresh.router.mintAnswer = rig.router.mintAnswer
    let pool = fresh.pool
    let coord = UsageCoordinator(providers: [.codex: fresh.provider()]) { pool.load(for: $0) }
    _ = await coord.fetchAll([owned])
    #expect(fresh.stored?.refreshToken == surrogate)
    #expect(fresh.stored?.idToken == "")
}

/// switchyard answers `503 temporarily_unavailable` when it cannot read or refresh its own grant
/// just now: a transient failure ("retrying"), not a refusal, and not held against the throttle.
@Test func aRouterThatIsTemporarilyUnavailableIsTransient() async throws {
    let rig = Rig()
    rig.router.goodTokens = []
    rig.router.mintAnswer = (503, #"{"error":"temporarily_unavailable","error_description":"the router could not read its grant; try again"}"#)
    let p = rig.provider()
    await #expect(throws: HTTPStatusError.self) {
        _ = try await p.fetchUsage(.codex(CodexCred(accessToken: "x", accountId: "acct-1", idToken: idToken, refreshToken: "rt", lastRefresh: "")), account: owned)
    }
    rig.router.tokenAnswer = (503, #"{"error":"temporarily_unavailable","error_description":"the router could not refresh its grant; try again"}"#)
    await #expect(throws: HTTPStatusError.self) {
        _ = try await p.fetchUsage(.codex(delegated), account: owned)
    }
    #expect(!FetchFailure.needsLogin(HTTPStatusError(status: 503)))
    rig.router.mintAnswer = Router().mintAnswer
    rig.router.goodTokens = ["at-router-1"]
    _ = try await p.fetchUsage(.codex(realPair), account: owned)
    #expect(rig.router.count("/delegations") == 2)
}

// MARK: - Refresh

@Test func aRefusedTokenIsRefreshedAtTheRouterNeverAtOpenAI() async throws {
    let rig = Rig()
    try rig.pool.save(.codex(delegated), for: owned)
    let report = try await rig.provider().fetchUsage(.codex(delegated), account: owned)
    #expect(report.windows.count == 2)
    let sent = try #require(rig.router.last("/codex/oauth/token"))
    #expect(sent.url == "\(base)/codex/oauth/token")
    #expect(sent.headers["Content-Type"] == "application/json")
    #expect(json(sent.body) == ["client_id": "app_EMoamEEZ73f0CkXaXp7hrann", "grant_type": "refresh_token",
                                "refresh_reason": "unauthorized_recovery", "refresh_token": surrogate])
    #expect(rig.router.count("/codex/oauth/token") == 1)
    #expect(rig.router.openAIRefreshes == 0)
    #expect(rig.router.count("/delegations") == 0)
    #expect(rig.stored?.accessToken == "at-router-2")
    #expect(rig.stored?.refreshToken == surrogate)
}

@Test func anExpiringTokenIsRefreshedProactively() async throws {
    let rig = Rig()
    let expiring = CodexCred(accessToken: jwt(#"{"exp":1799999990}"#), accountId: "acct-1", idToken: idToken,
                             refreshToken: surrogate, lastRefresh: "")
    _ = try await rig.provider().fetchUsage(.codex(expiring), account: owned)
    #expect(json(rig.router.last("/codex/oauth/token")?.body)?["refresh_reason"] == "proactive_expiry")
    #expect(rig.router.count("/codex/oauth/token") == 1)
    #expect(rig.stored?.accessToken == "at-router-2")
}

@Test func aTokenTheRouterCannotBetterReadsQuietly() async throws {
    let rig = Rig()
    rig.router.goodTokens = []
    await #expect(throws: RouterOwnedTokenRefused(owner: "switchyard", status: 401)) {
        _ = try await rig.provider().fetchUsage(.codex(delegated), account: owned)
    }
    #expect(rig.router.count("/codex/oauth/token") == 1)
}

/// The router no longer honours the surrogate: its `error_description` is the row's text, a new
/// delegation is asked for, and a refused one is not asked for again within the hour.
@Test func invalidGrantRemintsAtMostOnceAnHour() async throws {
    let rig = Rig()
    rig.router.tokenAnswer = (400, #"{"error":"invalid_grant","error_description":"delegation revoked"}"#)
    rig.router.mintAnswer = (409, #"{"error":"grant dead: CodexRefreshRefused"}"#)
    let p = rig.provider()
    await #expect(throws: RouterDelegationRefused(reason: "grant dead: CodexRefreshRefused")) {
        _ = try await p.fetchUsage(.codex(delegated), account: owned)
    }
    #expect(rig.router.count("/delegations") == 1)
    rig.clock.advance(3599)
    await #expect(throws: RouterDelegationRefused(reason: "delegation revoked")) {
        _ = try await p.fetchUsage(.codex(delegated), account: owned)
    }
    #expect(rig.router.count("/delegations") == 1)
    #expect(rig.router.count("/codex/oauth/token") == 2)
    rig.clock.advance(2)
    rig.router.mintAnswer = Router().mintAnswer
    let report = try await p.fetchUsage(.codex(delegated), account: owned)
    #expect(report.windows.count == 2)
    #expect(rig.router.count("/delegations") == 2)
    #expect(rig.stored?.accessToken == "at-router-1")
    #expect(rig.router.openAIRefreshes == 0)
}

/// AccountTray never revokes at the router: an access token there is the router's own, shared
/// with every holder, and revoking it would cut them all off.
@Test func nothingIsEverSentToTheRevokeEndpoint() async throws {
    let rig = Rig()
    try rig.pool.save(.codex(realPair), for: owned)
    let p = rig.provider()
    _ = try await p.fetchUsage(.codex(realPair), account: owned)
    _ = try await p.fetchUsage(.codex(delegated), account: owned)
    rig.router.tokenAnswer = (400, #"{"error":"invalid_grant","error_description":"this delegation was revoked; mint a new one"}"#)
    rig.clock.advance(4000)
    _ = try? await p.fetchUsage(.codex(delegated), account: owned)
    let (s, _, root) = switchRig(rig)
    defer { try? FileManager.default.removeItem(at: root) }
    try await s.activate(owned, candidates: [owned])
    #expect(!rig.router.sent.isEmpty)
    #expect(!rig.router.sent.contains { $0.url.contains("revoke") })
}

@Test func aRealRefreshTokenNeverReachesTheRouter() async throws {
    let rig = Rig()
    await #expect(throws: RouterDelegationRefused.self) {
        _ = try await rig.broker.refresh(realPair, account: owned, reason: .unauthorizedRecovery)
    }
    #expect(rig.router.sent.isEmpty)
}

/// Without `switchyard` configured the account stays read-only, as before delegation.
@Test func anUnconfiguredBrokerLeavesTheOldPath() async throws {
    let router = Router()
    router.goodTokens = []
    let p = CodexProvider(usageStore: noLog, http: router, authURL: noAuthFile,
                          pool: KeychainPool(store: InMemorySecretStore()), broker: SwitchyardBroker(http: router))
    await #expect(throws: RouterOwnedTokenRefused(owner: "switchyard", status: 401)) {
        _ = try await p.fetchUsage(.codex(realPair), account: owned)
    }
    #expect(!router.sent.contains { $0.method == "POST" })
}

/// Antigravity is untouched by the broker; an unmarked Codex account still refreshes at OpenAI.
@Test func theBrokerServesOnlyRouterOwnedCodex() async throws {
    let rig = Rig()
    rig.router.goodTokens = ["openai"]
    let plain = Account(provider: .codex, email: "a@x")
    _ = try await rig.provider().fetchUsage(.codex(realPair), account: plain)
    #expect(rig.router.openAIRefreshes == 1)
    #expect(rig.router.count("/delegations") == 0)
}

// MARK: - Use

private func switchRig(_ rig: Rig, configured: Bool = true) -> (AccountSwitcher, NativeLocations, URL) {
    let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("rd-\(UUID().uuidString)")
    let locations = NativeLocations.sandbox(root)
    if !configured { rig.broker.configure(nil) }
    return (AccountSwitcher(pool: rig.pool, nativeStore: InMemorySecretStore(), locations: locations,
                            http: rig.router, broker: rig.broker), locations, root)
}

@Test func useMintsThenInstallsTheDelegatedPair() async throws {
    let rig = Rig()
    try rig.pool.save(.codex(realPair), for: owned)
    let (s, locations, root) = switchRig(rig)
    defer { try? FileManager.default.removeItem(at: root) }
    try await s.activate(owned, candidates: [owned])
    let installed = try CodexAuthFile.parse(Data(contentsOf: locations.codexAuthURL))
    #expect(installed.refreshToken == surrogate)
    #expect(installed.accessToken == "at-router-1")
    #expect(rig.stored == installed)
    #expect(rig.router.openAIRefreshes == 0)
}

@Test func useOfAnAlreadyDelegatedAccountMintsNothing() async throws {
    let rig = Rig()
    try rig.pool.save(.codex(delegated), for: owned)
    let (s, locations, root) = switchRig(rig)
    defer { try? FileManager.default.removeItem(at: root) }
    try await s.activate(owned, candidates: [owned])
    #expect(try CodexAuthFile.parse(Data(contentsOf: locations.codexAuthURL)) == delegated)
    #expect(rig.router.sent.isEmpty)
}

@Test func aRefusedMintInstallsNothing() async throws {
    let rig = Rig()
    rig.router.mintAnswer = (409, #"{"error":"grant dead"}"#)
    try rig.pool.save(.codex(realPair), for: owned)
    let (s, locations, root) = switchRig(rig)
    defer { try? FileManager.default.removeItem(at: root) }
    await #expect(throws: RouterDelegationRefused(reason: "grant dead")) {
        try await s.activate(owned, candidates: [owned])
    }
    #expect(!FileManager.default.fileExists(atPath: locations.codexAuthURL.path))
    #expect(rig.stored == realPair)
}

@Test func useStaysOffWithoutSwitchyardConfigured() async throws {
    let rig = Rig()
    try rig.pool.save(.codex(delegated), for: owned)
    let (s, locations, root) = switchRig(rig, configured: false)
    defer { try? FileManager.default.removeItem(at: root) }
    await #expect(throws: AccountSwitcher.SwitchError.routerOwned) {
        try await s.activate(owned, candidates: [owned])
    }
    #expect(!FileManager.default.fileExists(atPath: locations.codexAuthURL.path))
}

private let other = Account(provider: .codex, email: "b@x")
private let otherCred = CodexCred(accessToken: "b", accountId: "acct-2",
    idToken: jwt(#"{"email":"b@x","https://api.openai.com/auth":{"chatgpt_account_id":"acct-2"}}"#),
    refreshToken: "rt-b", lastRefresh: "")

/// Switching away from a router-owned account the CLI ran as adopts its `auth.json` only when that
/// holds the delegation; a real pair there is a separate login the user made.
@Test func switchingAwayAdoptsOnlyADelegatedAuthJson() async throws {
    for (live, adopted) in [
        (CodexCred(accessToken: "cli-newer", accountId: "acct-1", idToken: idToken, refreshToken: surrogate, lastRefresh: "x"), true),
        (CodexCred(accessToken: "cli-own", accountId: "acct-1", idToken: idToken, refreshToken: "rt-cli", lastRefresh: "x"), false),
    ] {
        let rig = Rig()
        try rig.pool.save(.codex(delegated), for: owned)
        try rig.pool.save(.codex(otherCred), for: other)
        let (s, locations, root) = switchRig(rig)
        defer { try? FileManager.default.removeItem(at: root) }
        try AtomicFile.write(CodexAuthFile.serialize(live), to: locations.codexAuthURL)
        try await s.activate(other, candidates: [owned, other])
        #expect(rig.stored == (adopted ? live : delegated))
        #expect(try CodexAuthFile.parse(Data(contentsOf: locations.codexAuthURL)) == otherCred)
    }
}

// MARK: - Config

@Test func theSwitchyardBlockRoundTripsAndIsOmittedWhenAbsent() throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("sy-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: url) }
    let json = #"{"refreshIntervalSec":300,"accounts":[],"switchyard":{"url":"https://router.example","delegationKeyFile":"~/k"}}"#
    try Data(json.utf8).write(to: url)
    var cfg = try AppConfig.load(from: url)
    #expect(cfg.switchyard == SwitchyardSettings(url: "https://router.example", delegationKeyFile: "~/k"))
    #expect(cfg.switchyard?.keyFileURL.path == FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("k").path)
    cfg.alertsEnabled = false
    try cfg.save(to: url)
    #expect(try AppConfig.load(from: url).switchyard == cfg.switchyard)
    try AppConfig().save(to: url)
    #expect(!(try String(contentsOf: url, encoding: .utf8)).contains("switchyard"))
    #expect(SwitchyardSettings(url: "https://router.example").keyFileURL.path.hasSuffix(".config/account-tray/switchyard-delegation-key"))
}

@Test func theHolderLabelNamesTheShortHost() {
    #expect(SwitchyardBroker.holderLabel(hostName: "Arts-MBP.local") == "accounttray@arts-mbp")
    #expect(SwitchyardBroker.holderLabel(hostName: "") == "accounttray@mac")
    #expect(SwitchyardBroker.holderLabel(hostName: String(repeating: "h", count: 100)).count == 64)
}

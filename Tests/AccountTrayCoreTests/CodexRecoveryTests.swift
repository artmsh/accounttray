import Testing
import Foundation
@testable import AccountTrayCore

/// AccountTray never refreshes a Codex pool credential on a schedule, so `/wham/usage` refusing one
/// usually means an old access token, not a dead login. These pin that the row reads "Sign in
/// again" only once the freshest token there is has been refused too.

/// Answers `/wham/usage` by the bearer token it is shown, and counts refresh exchanges.
private final class TokenAwareHTTP: HTTPClient, @unchecked Sendable {
    let goodTokens: Set<String>
    let refresh: (status: Int, body: String)
    private let lock = NSLock()
    private var _refreshes = 0
    var refreshes: Int { lock.withLock { _refreshes } }
    init(goodTokens: Set<String>, refresh: (Int, String) = (404, "")) {
        self.goodTokens = goodTokens; self.refresh = refresh
    }
    func send(_ req: HTTPRequest) async throws -> (Data, Int) {
        switch req.url.absoluteString {
        case "https://chatgpt.com/backend-api/wham/usage":
            let token = (req.headers["Authorization"] ?? "").replacingOccurrences(of: "Bearer ", with: "")
            return goodTokens.contains(token) ? (Data(Fixtures.codexUsageResponse.utf8), 200) : (Data(), 401)
        case "https://auth.openai.com/oauth/token":
            lock.withLock { _refreshes += 1 }
            try await Task.sleep(nanoseconds: 20_000_000)   // keep racing callers in flight together
            return (Data(refresh.body.utf8), refresh.status)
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

private let idToken = jwt(#"{"https://api.openai.com/auth":{"chatgpt_account_id":"acct-1"}}"#)
private let stale = CodexCred(accessToken: "old", accountId: "acct-1", idToken: idToken,
                              refreshToken: "rt-1", lastRefresh: "")
private let account = Account(provider: .codex, email: "a@x")
private let noAuthFile = URL(fileURLWithPath: "/nonexistent/auth.json")
private let noLog = CodexUsageStore(dbPath: "/nonexistent/logs_2.sqlite")

@Test func codexRefreshesAnInactiveAccountsOldTokenAndStoresIt() async throws {
    let http = TokenAwareHTTP(goodTokens: ["new"],
        refresh: (200, #"{"access_token":"new","id_token":"\#(idToken)","refresh_token":"rt-2"}"#))
    let pool = KeychainPool(store: InMemorySecretStore())
    let p = CodexProvider(usageStore: noLog, http: http, authURL: noAuthFile, pool: pool)
    let report = try await p.fetchUsage(.codex(stale), account: account)
    #expect(report.windows.count == 2)
    guard case .codex(let stored)? = pool.load(for: account) else { Issue.record("not stored"); return }
    #expect(stored.accessToken == "new")
    #expect(stored.refreshToken == "rt-2")
}

/// The CLI's account is the CLI's to refresh: exchanging the pool's copy would spend the refresh
/// token `auth.json` holds. Its live pair is adopted instead, with no exchange at all.
@Test func codexActiveAccountAdoptsAuthJsonInsteadOfRefreshing() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let authURL = dir.appendingPathComponent("auth.json")
    let live = CodexCred(accessToken: "cli", accountId: "acct-1", idToken: idToken,
                         refreshToken: "rt-cli", lastRefresh: "2026-10-14T00:00:00Z")
    try CodexAuthFile.serialize(live).write(to: authURL)
    let http = TokenAwareHTTP(goodTokens: ["cli"])
    let pool = KeychainPool(store: InMemorySecretStore())
    let p = CodexProvider(usageStore: noLog, http: http, authURL: authURL, pool: pool)
    let report = try await p.fetchUsage(.codex(stale), account: account)
    #expect(report.windows.count == 2)
    #expect(http.refreshes == 0)
    guard case .codex(let stored)? = pool.load(for: account) else { Issue.record("not stored"); return }
    #expect(stored == live)
}

/// An idle CLI's own token expires too (ten days) while its refresh token stays good. That is the
/// CLI's to refresh, not a signed-out account: the row falls back to the log, with no exchange.
@Test func codexIdleCLITokenIsNotASignOut() async throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let authURL = dir.appendingPathComponent("auth.json")
    try CodexAuthFile.serialize(CodexCred(accessToken: "cli-expired", accountId: "acct-1", idToken: idToken,
                                          refreshToken: "rt-cli", lastRefresh: "")).write(to: authURL)
    let http = TokenAwareHTTP(goodTokens: [])
    let p = CodexProvider(usageStore: noLog, http: http, authURL: authURL)
    let report = try await p.fetchUsage(.codex(stale), account: account)
    #expect(report.windows.isEmpty)
    #expect(http.refreshes == 0)
}

@Test func codexRejectedRefreshNeedsASignIn() async {
    let http = TokenAwareHTTP(goodTokens: [], refresh: (400, #"{"error":"refresh_token_reused"}"#))
    let p = CodexProvider(usageStore: noLog, http: http, authURL: noAuthFile)
    do {
        _ = try await p.fetchUsage(.codex(stale), account: account)
        Issue.record("expected a rejection")
    } catch {
        #expect(error as? CodexProvider.ProviderError == .refreshRejected(400))
        #expect(FetchFailure.needsLogin(error))
    }
}

@Test func codexStillRefusedAfterRefreshNeedsASignIn() async {
    let http = TokenAwareHTTP(goodTokens: [],
        refresh: (200, #"{"access_token":"new","id_token":"\#(idToken)","refresh_token":"rt-2"}"#))
    let p = CodexProvider(usageStore: noLog, http: http, authURL: noAuthFile)
    await #expect(throws: CodexProvider.ProviderError.unauthorized(401)) {
        _ = try await p.fetchUsage(.codex(stale), account: account)
    }
}

/// A transient refresh failure is not a verdict: the row stays `.failed`, not "Sign in again".
@Test func codexTransientRefreshFailureIsNotASignOut() async {
    let http = TokenAwareHTTP(goodTokens: [], refresh: (503, ""))
    let p = CodexProvider(usageStore: noLog, http: http, authURL: noAuthFile)
    do {
        _ = try await p.fetchUsage(.codex(stale), account: account)
        Issue.record("expected a failure")
    } catch {
        #expect(!FetchFailure.needsLogin(error))
    }
}

/// Codex rotates refresh tokens and rejects a spent one, so racing fetches share one exchange.
@Test func codexConcurrentFetchesExchangeOnce() async throws {
    let http = TokenAwareHTTP(goodTokens: ["new"],
        refresh: (200, #"{"access_token":"new","id_token":"\#(idToken)","refresh_token":"rt-2"}"#))
    let p = CodexProvider(usageStore: noLog, http: http, authURL: noAuthFile,
                          pool: KeychainPool(store: InMemorySecretStore()))
    async let a = p.fetchUsage(.codex(stale), account: account)
    async let b = p.fetchUsage(.codex(stale), account: account)
    _ = try await (a, b)
    #expect(http.refreshes == 1)
}

@Test func revokedAPIKeysNeedANewKey() {
    #expect(FetchFailure.needsLogin(APIKeyError.invalidKey))
    #expect(FetchFailure.needsLogin(DeepSeekProvider.ProviderError.http(401)))
    #expect(!FetchFailure.needsLogin(APIKeyError.http(429)))
    #expect(!FetchFailure.needsLogin(DeepSeekProvider.ProviderError.http(503)))
}

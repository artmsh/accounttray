import Testing
import Foundation
import SQLite3
@testable import AccountTrayCore

/// A directory that is never created: the Claude markers read from it find nothing.
private func scratchRoot() -> URL {
    URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("providers-\(UUID().uuidString)")
}

@Test func claudeProviderBuildsReportFromStub() async throws {
    let http = StubHTTPClient()
    http.responses["https://api.anthropic.com/api/oauth/usage"] = .init(status: 200, body: Data(Fixtures.claudeUsage.utf8))
    http.responses["https://api.anthropic.com/api/oauth/profile"] = .init(status: 200, body: Data(Fixtures.claudeProfile.utf8))
    let p = ClaudeProvider(http: http, pool: KeychainPool(store: InMemorySecretStore()),
                           nativeStore: InMemorySecretStore(), locations: .sandbox(scratchRoot()))
    let acc = Account(provider: .claude, email: "a@x")
    let report = try await p.fetchUsage(.claude(ClaudeCred(accessToken: "t", scopes: [])), account: acc)
    #expect(report.plan == "Max 5x")
    #expect(report.windows.contains { $0.label == "5h" })
}

@Test func claudeProviderRefreshesExpiredTokenAndPersistsIt() async throws {
    let http = StubHTTPClient()
    http.responses["https://platform.claude.com/v1/oauth/token"] = .init(
        status: 200, body: Data(#"{"access_token":"NEW","refresh_token":"NEWR","expires_in":3600,"scope":"user:profile"}"#.utf8))
    http.responses["https://api.anthropic.com/api/oauth/usage"] = .init(status: 200, body: Data(Fixtures.claudeUsage.utf8))
    http.responses["https://api.anthropic.com/api/oauth/profile"] = .init(status: 200, body: Data(Fixtures.claudeProfile.utf8))
    let poolStore = InMemorySecretStore()
    let pool = KeychainPool(store: poolStore)
    let p = ClaudeProvider(http: http, pool: pool, nativeStore: InMemorySecretStore(), locations: .sandbox(scratchRoot()))
    let acc = Account(provider: .claude, email: "a@x")
    let expired = ClaudeCred(accessToken: "OLD", refreshToken: "OLDR",
                              expiresAt: Int64(Date().timeIntervalSince1970 * 1000) - 60_000, scopes: [])
    let report = try await p.fetchUsage(.claude(expired), account: acc)
    #expect(report.plan == "Max 5x") // proves the usage/profile calls succeeded post-refresh
    guard case let .claude(persisted)? = pool.load(for: acc) else {
        Issue.record("expected a refreshed credential persisted to the pool"); return
    }
    #expect(persisted.accessToken == "NEW")
    #expect(persisted.refreshToken == "NEWR")
}

@Test func claudeProviderSkipsRefreshWhenTokenStillFresh() async throws {
    let http = StubHTTPClient()
    // No refresh stub registered — a call to it would 404 and the whole fetch would throw.
    http.responses["https://api.anthropic.com/api/oauth/usage"] = .init(status: 200, body: Data(Fixtures.claudeUsage.utf8))
    http.responses["https://api.anthropic.com/api/oauth/profile"] = .init(status: 200, body: Data(Fixtures.claudeProfile.utf8))
    let p = ClaudeProvider(http: http, pool: KeychainPool(store: InMemorySecretStore()),
                           nativeStore: InMemorySecretStore(), locations: .sandbox(scratchRoot()))
    let acc = Account(provider: .claude, email: "a@x")
    let fresh = ClaudeCred(accessToken: "STILLGOOD", refreshToken: "R",
                            expiresAt: Int64(Date().timeIntervalSince1970 * 1000) + 3_600_000, scopes: [])
    let report = try await p.fetchUsage(.claude(fresh), account: acc)
    #expect(report.plan == "Max 5x")
}

@Test func deepseekProviderBuildsBalance() async throws {
    let http = StubHTTPClient()
    http.responses["https://api.deepseek.com/user/balance"] = .init(status: 200, body: Data(Fixtures.deepseekBalance.utf8))
    let p = DeepSeekProvider(http: http)
    let acc = Account(provider: .deepseek, email: "k")
    let report = try await p.fetchUsage(.deepseek(apiKey: "k"), account: acc)
    #expect(report.balance.first?.currency == "USD")
}

@Test func codexProviderFallsBackToLiveUsageWhenSqliteLogEmpty() async throws {
    let http = StubHTTPClient()
    http.responses["https://chatgpt.com/backend-api/wham/usage"] = .init(status: 200, body: Data(Fixtures.codexUsageResponse.utf8))
    // Nonexistent DB path → usageStore.latestWindows() returns [] → provider must fall back.
    let store = CodexUsageStore(dbPath: "/nonexistent/logs_2.sqlite")
    let p = CodexProvider(usageStore: store, http: http)
    let acc = Account(provider: .codex, email: "a@x")
    let cred = Credential.codex(CodexCred(accessToken: "t", accountId: "acct-1", idToken: "", refreshToken: "r", lastRefresh: ""))
    let report = try await p.fetchUsage(cred, account: acc)
    #expect(report.windows.count == 2)
    #expect(report.windows.first { $0.label == "5h" }?.usedPercent == 42)
    #expect(report.windows.first { $0.label == "7d" }?.usedPercent == 84)
}

@Test func codexProviderReportsLimitReached() async throws {
    let http = StubHTTPClient()
    http.responses["https://chatgpt.com/backend-api/wham/usage"] = .init(status: 200, body: Data(#"""
    {"plan_type":"plus","rate_limit":{"allowed":false,"limit_reached":true,
     "primary_window":{"used_percent":12,"limit_window_seconds":18000,"reset_at":1781437426},
     "secondary_window":{"used_percent":97,"limit_window_seconds":604800,"reset_at":1781889292}}}
    """#.utf8))
    let p = CodexProvider(usageStore: CodexUsageStore(dbPath: "/nonexistent/logs_2.sqlite"), http: http)
    let cred = Credential.codex(CodexCred(accessToken: "t", accountId: "acct-1", idToken: "", refreshToken: "r", lastRefresh: ""))
    let report = try await p.fetchUsage(cred, account: Account(provider: .codex, email: "a@x"))
    #expect(report.limitReached)
    #expect(report.windows.count == 2)
}

// MARK: - Codex banked resets

private let codexCred = Credential.codex(CodexCred(accessToken: "t", accountId: "acct-1", idToken: "",
                                                   refreshToken: "r", lastRefresh: ""))
private let whamUsage = "https://chatgpt.com/backend-api/wham/usage"
private let whamResetCredits = "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits"

@Test func codexProviderReportsBankedResetsWithSoonestExpiry() async throws {
    let http = StubHTTPClient()
    http.responses[whamUsage] = .init(status: 200, body: Data(Fixtures.codexUsageWithResetCredits.utf8))
    http.responses[whamResetCredits] = .init(status: 200, body: Data(Fixtures.codexResetCreditsDetails.utf8))
    let p = CodexProvider(usageStore: CodexUsageStore(dbPath: "/nonexistent/logs_2.sqlite"), http: http)
    let report = try await p.fetchUsage(codexCred, account: Account(provider: .codex, email: "a@x"))
    #expect(report.resetCredits == ResetCredits(count: 2, nextExpiry: DateParse.iso("2026-10-03T10:00:00Z")))
}

/// The expiry is a nicety: a failing details call keeps the count from `/wham/usage`.
@Test func codexProviderKeepsTheCountWhenDetailsFail() async throws {
    let http = StubHTTPClient()
    http.responses[whamUsage] = .init(status: 200, body: Data(Fixtures.codexUsageWithResetCredits.utf8))
    let p = CodexProvider(usageStore: CodexUsageStore(dbPath: "/nonexistent/logs_2.sqlite"), http: http)
    let report = try await p.fetchUsage(codexCred, account: Account(provider: .codex, email: "a@x"))
    #expect(report.resetCredits == ResetCredits(count: 2, nextExpiry: nil))
}

/// A throwaway `logs_2.sqlite` holding one `rate_limits` row, as the CLI writes it.
private func codexLogDB(body: String) throws -> (path: String, cleanup: () -> Void) {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("codexlogs-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let db = dir.appendingPathComponent("logs_2.sqlite")
    var handle: OpaquePointer?
    guard sqlite3_open(db.path, &handle) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    sqlite3_exec(handle, """
        CREATE TABLE logs (id INTEGER PRIMARY KEY AUTOINCREMENT, ts INTEGER NOT NULL,
          ts_nanos INTEGER NOT NULL, level TEXT NOT NULL, target TEXT NOT NULL, feedback_log_body TEXT);
        INSERT INTO logs (ts, ts_nanos, level, target, feedback_log_body)
          VALUES (1, 0, 'TRACE', 'x', '\(body.replacingOccurrences(of: "'", with: "''"))');
        """, nil, nil, nil)
    sqlite3_close(handle)
    return (db.path, { try? FileManager.default.removeItem(at: dir) })
}

/// Banked resets exist only on `/wham/usage`, so the live reading is asked for even when the log
/// has windows — and, being this credential's own reading rather than whichever account the CLI
/// last ran as, its windows are the ones reported.
@Test func codexProviderPrefersTheLiveReadingOverTheLog() async throws {
    let log = try codexLogDB(body: Fixtures.codexLogBody)
    defer { log.cleanup() }
    let http = StubHTTPClient()
    http.responses[whamUsage] = .init(status: 200, body: Data(Fixtures.codexUsageWithResetCredits.utf8))
    let p = CodexProvider(usageStore: CodexUsageStore(dbPath: log.path), http: http)
    let report = try await p.fetchUsage(codexCred, account: Account(provider: .codex, email: "a@x"))
    #expect(report.windows.first { $0.label == "5h" }?.usedPercent == 42)   // live, not the log's 18
    #expect(report.resetCredits?.count == 2)
}

/// Only a transient failure falls back to the log. A refused token is recovered or reported
/// instead (`CodexRecoveryTests`), since the log may be another account's reading.
@Test func codexProviderFallsBackToTheLogWhenLiveFails() async throws {
    let log = try codexLogDB(body: Fixtures.codexLogBody)
    defer { log.cleanup() }
    let http = StubHTTPClient()
    http.responses[whamUsage] = .init(status: 503, body: Data())
    let p = CodexProvider(usageStore: CodexUsageStore(dbPath: log.path), http: http,
                          authURL: URL(fileURLWithPath: "/nonexistent/auth.json"))
    let report = try await p.fetchUsage(codexCred, account: Account(provider: .codex, email: "a@x"))
    #expect(report.windows.first { $0.label == "5h" }?.usedPercent == 18)
    #expect(report.resetCredits == nil)
}

@Test func codexProviderSkipsDetailsWithNoBankedResets() async throws {
    let http = StubHTTPClient()
    http.responses[whamUsage] = .init(status: 200, body: Data(Fixtures.codexUsageResponse.utf8))
    let p = CodexProvider(usageStore: CodexUsageStore(dbPath: "/nonexistent/logs_2.sqlite"), http: http)
    let report = try await p.fetchUsage(codexCred, account: Account(provider: .codex, email: "a@x"))
    #expect(report.resetCredits == nil)
    #expect(!http.seen.contains(whamResetCredits))
}

/// Unexpired, so the provider fetches without a refresh round-trip; minted by Antigravity's client.
private let geminiCred = Credential.gemini(GeminiCred(
    accessToken: "t", refreshToken: "r", idToken: "i", expiryDate: .max / 2, scope: "", tokenType: "Bearer",
    clientID: OAuthBuilders.antigravityClientID))

private let googleToken = "https://oauth2.googleapis.com/token"
private let loadCodeAssist = "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist"
private let quotaSummary = "https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary"
private let availableModels = "https://cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels"

/// An expired grant is refreshed by AccountTray itself and the new token is written back to the
/// pool, keeping the refresh token (Google's refresh response carries none) and the minting client.
@Test func antigravityRefreshesExpiredGrantAndStoresIt() async throws {
    let http = StubHTTPClient()
    http.responses[googleToken] = .init(status: 200,
        body: Data(#"{"access_token":"fresh","expires_in":3600,"token_type":"Bearer"}"#.utf8))
    http.responses[loadCodeAssist] = .init(status: 200, body: Data(Fixtures.geminiLoad.utf8))
    http.responses[quotaSummary] = .init(status: 200, body: Data(Fixtures.antigravityQuotaSummary.utf8))
    let pool = KeychainPool(store: InMemorySecretStore())
    let acc = Account(provider: .gemini, email: "a@x")
    let expired = GeminiCred(accessToken: "stale", refreshToken: "r", idToken: "i", expiryDate: 1,
                             scope: "s", tokenType: "Bearer", clientID: OAuthBuilders.antigravityClientID)
    let report = try await GeminiProvider(http: http, pool: pool).fetchUsage(.gemini(expired), account: acc)
    #expect(report.windows.count == 4)
    #expect(http.seen.first == googleToken)
    guard case .gemini(let stored)? = pool.load(for: acc) else { Issue.record("not stored"); return }
    #expect(stored.accessToken == "fresh")
    #expect(stored.refreshToken == "r")
    #expect(stored.idToken == "i")
    #expect(stored.clientID == OAuthBuilders.antigravityClientID)
    #expect(stored.expiryDate > Int64(Date().timeIntervalSince1970 * 1000))
}

@Test func antigravityRejectedRefreshFailsTheRow() async {
    let http = StubHTTPClient()
    http.responses[googleToken] = .init(status: 400, body: Data(#"{"error":"invalid_grant"}"#.utf8))
    let expired = GeminiCred(accessToken: "stale", refreshToken: "r", idToken: "", expiryDate: 1,
                             scope: "", tokenType: "Bearer", clientID: OAuthBuilders.antigravityClientID)
    await #expect(throws: GeminiProvider.ProviderError.refreshRejected(400)) {
        _ = try await GeminiProvider(http: http).fetchUsage(.gemini(expired),
                                                            account: Account(provider: .gemini, email: "a@x"))
    }
    #expect(!http.seen.contains(loadCodeAssist))
}

/// A grant from Gemini CLI's client reads the plan but gets 403 from every quota RPC. That is a
/// login to redo, not an account with no quota — so the row fails instead of rendering empty.
@Test func antigravityQuotaDeniedEverywhereFailsTheRow() async {
    let http = StubHTTPClient()
    let denied = Data(#"{"error":{"code":403,"status":"PERMISSION_DENIED"}}"#.utf8)
    http.responses[quotaSummary] = .init(status: 403, body: denied)
    http.responses[availableModels] = .init(status: 403, body: denied)
    http.responses[loadCodeAssist] = .init(status: 200, body: Data(#"{"currentTier":{"id":"free-tier"}}"#.utf8))
    await #expect(throws: GeminiProvider.ProviderError.quotaDenied) {
        _ = try await GeminiProvider(http: http).fetchUsage(geminiCred, account: Account(provider: .gemini, email: "a@x"))
    }
}

@Test func antigravityDeadTokenFailsTheRow() async {
    let http = StubHTTPClient()
    http.responses[loadCodeAssist] = .init(status: 401, body: Data())
    await #expect(throws: GeminiProvider.ProviderError.http(401)) {
        _ = try await GeminiProvider(http: http).fetchUsage(geminiCred, account: Account(provider: .gemini, email: "a@x"))
    }
}

/// A grant fetched once records the Code Assist project and plan in the stored credential, so a
/// reader of the vault item (switchyard) needs no `loadCodeAssist` of its own. An account stored
/// before this existed gains them on its next fetch.
@Test func antigravityBackfillsProjectAndTierIntoTheStoredGrant() async throws {
    let http = StubHTTPClient()
    http.responses[loadCodeAssist] = .init(status: 200, body: Data(Fixtures.geminiLoad.utf8))
    http.responses[quotaSummary] = .init(status: 200, body: Data(Fixtures.antigravityQuotaSummary.utf8))
    let pool = KeychainPool(store: InMemorySecretStore())
    let acc = Account(provider: .gemini, email: "a@x")
    _ = try await GeminiProvider(http: http, pool: pool).fetchUsage(geminiCred, account: acc)
    guard case .gemini(let stored)? = pool.load(for: acc) else { Issue.record("not stored"); return }
    #expect(stored.project == "gen-lang-client-123")
    #expect(stored.tier == "Free")
    #expect(stored.accessToken == "t")
}

/// A refresh rebuilds the credential from Google's token response, which knows nothing of the
/// project. Without the carry-over every hourly refresh would erase it from the vault item.
@Test func antigravityRefreshKeepsTheStoredProject() async throws {
    let http = StubHTTPClient()
    http.responses[googleToken] = .init(status: 200,
        body: Data(#"{"access_token":"fresh","expires_in":3600,"token_type":"Bearer"}"#.utf8))
    // loadCodeAssist omits the project this time; the stored one must survive regardless.
    http.responses[loadCodeAssist] = .init(status: 200, body: Data(#"{"currentTier":{"id":"free-tier"}}"#.utf8))
    http.responses[quotaSummary] = .init(status: 200, body: Data(Fixtures.antigravityQuotaSummary.utf8))
    let pool = KeychainPool(store: InMemorySecretStore())
    let acc = Account(provider: .gemini, email: "a@x")
    let expired = GeminiCred(accessToken: "stale", refreshToken: "r", idToken: "i", expiryDate: 1,
                             scope: "s", tokenType: "Bearer", clientID: OAuthBuilders.antigravityClientID,
                             project: "proj-1", tier: "Pro")
    _ = try await GeminiProvider(http: http, pool: pool).fetchUsage(.gemini(expired), account: acc)
    guard case .gemini(let stored)? = pool.load(for: acc) else { Issue.record("not stored"); return }
    #expect(stored.accessToken == "fresh")
    #expect(stored.project == "proj-1")
    #expect(stored.tier == "Free")
}

/// A grant from Gemini CLI's client (`clientID == nil`) is never fetched: every RPC would 403.
@Test func antigravityLegacyGrantIsNotFetched() async {
    let http = StubHTTPClient()
    let legacy = GeminiCred(accessToken: "t", refreshToken: "r", idToken: "i", expiryDate: .max / 2,
                            scope: "", tokenType: "Bearer")
    await #expect(throws: GeminiProvider.ProviderError.legacyGrant) {
        _ = try await GeminiProvider(http: http).fetchUsage(.gemini(legacy), account: Account(provider: .gemini, email: "a@x"))
    }
    #expect(http.seen.isEmpty)
}

/// Only the failures a new sign-in fixes read as "sign in again"; a transient one does not.
@Test func fetchFailureNeedsLoginOnlyForDeadGrants() {
    #expect(FetchFailure.needsLogin(GeminiProvider.ProviderError.legacyGrant))
    #expect(FetchFailure.needsLogin(GeminiProvider.ProviderError.refreshRejected(400)))
    #expect(FetchFailure.needsLogin(GeminiProvider.ProviderError.quotaDenied))
    #expect(FetchFailure.needsLogin(GeminiProvider.ProviderError.http(401)))
    #expect(FetchFailure.needsLogin(ClaudeProvider.ProviderError.refreshRejected(401)))
    #expect(FetchFailure.needsLogin(CoordinatorError.noCredential))
    #expect(!FetchFailure.needsLogin(GeminiProvider.ProviderError.http(503)))
    #expect(!FetchFailure.needsLogin(ClaudeProvider.ProviderError.http(500)))
    #expect(!FetchFailure.needsLogin(URLError(.notConnectedToInternet)))
}

/// Credentials stored by older builds have no `clientID` key; they must still decode.
@Test func geminiCredWithoutClientIDStillDecodes() throws {
    let old = Data(#"{"accessToken":"a","refreshToken":"r","idToken":"i","expiryDate":1,"scope":"","tokenType":"Bearer"}"#.utf8)
    let cred = try JSONDecoder().decode(GeminiCred.self, from: old)
    #expect(cred.clientID == nil)
}

@Test func geminiProviderChainsLoadThenQuota() async throws {
    let http = StubHTTPClient()
    http.responses["https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist"] = .init(status: 200, body: Data(Fixtures.geminiLoad.utf8))
    http.responses["https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota"] = .init(status: 200, body: Data(Fixtures.geminiQuota.utf8))
    let p = GeminiProvider(http: http)
    let acc = Account(provider: .gemini, email: "a@x")
    let report = try await p.fetchUsage(geminiCred, account: acc)
    #expect(report.plan == "Free")
    #expect(report.buckets.count == 2)
    #expect(report.staticLimits.isEmpty)   // no gcpProject on the account → skipped
}

@Test func antigravityProviderPrefersMergedQuotaSummary() async throws {
    let http = StubHTTPClient()
    http.responses[loadCodeAssist] = .init(status: 200, body: Data(Fixtures.geminiLoad.utf8))
    http.responses[quotaSummary] =
        .init(status: 200, body: Data(Fixtures.antigravityQuotaSummary.utf8))
    let report = try await GeminiProvider(http: http).fetchUsage(
        geminiCred, account: Account(provider: .gemini, email: "a@x"))
    #expect(report.windows.map(\.label) ==
            ["5h Gemini", "7d Gemini", "5h Claude + GPT", "7d Claude + GPT"])
    #expect(report.windows.map(\.usedPercent) == [25, 50, 75, 0])
    #expect(report.buckets.isEmpty)
    #expect(!http.seen.contains("https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota"))
}

@Test func antigravityUsesDesktopQuotaAndOmitsDisabledFiveHourMeters() async throws {
    struct DesktopQuotaHTTP: HTTPClient {
        func send(_ req: HTTPRequest) async throws -> (Data, Int) {
            if req.url.absoluteString == quotaSummary {
                #expect(req.headers["User-Agent"] == "antigravity/2.36.0")
                return (Data(#"""
                {"groups":[
                  {"buckets":[
                    {"bucketId":"gemini-weekly","remainingFraction":0,"resetTime":"2026-12-03T08:00:00Z"},
                    {"bucketId":"gemini-5h","disabled":true,"remainingFraction":1,"resetTime":"2026-11-29T18:00:00Z"}]},
                  {"buckets":[
                    {"bucketId":"3p-weekly","remainingFraction":0,"resetTime":"2026-12-05T09:00:00Z"},
                    {"bucketId":"3p-5h","disabled":true,"remainingFraction":1}]}
                ]}
                """#.utf8), 200)
            }
            #expect(req.url.absoluteString == loadCodeAssist)
            return (Data(Fixtures.geminiLoad.utf8), 200)
        }
    }
    let report = try await GeminiProvider(http: DesktopQuotaHTTP()).fetchUsage(
        geminiCred, account: Account(provider: .gemini, email: "a@x"))
    #expect(report.windows.map(\.label) == ["7d Gemini", "7d Claude + GPT"])
    #expect(report.windows.map(\.usedPercent) == [100, 100])
    #expect(report.windows.map(\.resetsAt) == [
        DateParse.iso("2026-12-03T08:00:00Z"), DateParse.iso("2026-12-05T09:00:00Z"),
    ])
}

@Test func quotaSummaryIgnoresUnknownAndMalformedBuckets() throws {
    let data = Data(#"{"response":{"groups":[{"buckets":[{"bucketId":"gemini-image-5h","remainingFraction":0.1},{"bucketId":"gemini-5h","remainingFraction":"bad"},{"bucketId":"3p-weekly","remainingFraction":0.4}]}]}}"#.utf8)
    let windows = try #require(GeminiQuotaParser.parseQuotaSummary(data))
    #expect(windows.map(\.label) == ["7d Claude + GPT"])
    #expect(windows.first?.usedPercent == 60)
}

@Test func availableModelsCollapseIntoTwoAntigravityPools() throws {
    let data = Data(#"{"models":{"a":{"displayName":"Gemini Pro","quotaInfo":{"remainingFraction":0.8}},"b":{"displayName":"Gemini Flash","quotaInfo":{"remainingFraction":0.3}},"c":{"displayName":"Claude Sonnet","quotaInfo":{"remainingFraction":0.6}}}}"#.utf8)
    let windows = GeminiQuotaParser.parseAvailableModels(data)
    #expect(windows.map(\.label) == ["5h Gemini", "5h Claude + GPT"])
    #expect(windows.map(\.usedPercent) == [70, 40])
}

@Test func geminiProviderFetchesStaticLimitsWhenGcpProjectSet() async throws {
    let http = StubHTTPClient()
    http.responses["https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist"] = .init(status: 200, body: Data(Fixtures.geminiLoad.utf8))
    http.responses["https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota"] = .init(status: 200, body: Data(Fixtures.geminiQuota.utf8))
    let url = "https://serviceusage.googleapis.com/v1beta1/projects/proj-1" +
        "/services/generativelanguage.googleapis.com/consumerQuotaMetrics?view=FULL"
    http.responses[url] = .init(status: 200, body: Data(Fixtures.geminiServiceUsage.utf8))
    let p = GeminiProvider(http: http)
    let acc = Account(provider: .gemini, email: "a@x", gcpProject: "proj-1")
    let report = try await p.fetchUsage(geminiCred, account: acc)
    #expect(report.staticLimits.count == 1)
    #expect(report.staticLimits.first?.model == "gemini-1.5-pro")
    #expect(report.staticLimits.first?.rpm == 1000)
}

@Test func geminiProviderTolerates403OnStaticLimits() async throws {
    let http = StubHTTPClient()
    http.responses["https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist"] = .init(status: 200, body: Data(Fixtures.geminiLoad.utf8))
    http.responses["https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota"] = .init(status: 200, body: Data(Fixtures.geminiQuota.utf8))
    let url = "https://serviceusage.googleapis.com/v1beta1/projects/proj-1" +
        "/services/generativelanguage.googleapis.com/consumerQuotaMetrics?view=FULL"
    http.responses[url] = .init(status: 403, body: Data())
    let p = GeminiProvider(http: http)
    let acc = Account(provider: .gemini, email: "a@x", gcpProject: "proj-1")
    let report = try await p.fetchUsage(geminiCred, account: acc)
    #expect(report.staticLimits.isEmpty)
    #expect(report.buckets.count == 2)   // the primary report still succeeds
}

/// A 401/429/5xx body is not a balance document; parsing it would report a bogus figure.
@Test func deepSeekRejectsNon200() async throws {
    let http = StubHTTPClient()
    http.responses["https://ds.test/user/balance"] = .init(status: 401, body: Data(#"{"error":"unauthorized"}"#.utf8))
    let p = DeepSeekProvider(http: http, baseURL: "https://ds.test")
    await #expect(throws: DeepSeekProvider.ProviderError.self) {
        _ = try await p.fetchUsage(.deepseek(apiKey: "k"), account: Account(provider: .deepseek, email: "a@b.c"))
    }
}

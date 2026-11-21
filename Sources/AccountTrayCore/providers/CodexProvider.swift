import Foundation

public struct CodexProvider: Provider {
    public enum ProviderError: Error, Equatable {
        /// `auth.openai.com` turned the refresh token down (400/401): spent, revoked or expired.
        case refreshRejected(Int)
        /// `/wham/usage` still answered 401/403 with the freshest token there is. Only a new
        /// sign-in brings the account back.
        case unauthorized(Int)
    }

    public let id = ProviderID.codex
    let usageStore: CodexUsageStore
    let http: HTTPClient
    let authURL: URL
    /// Where a refreshed credential is written back. `nil` only in tests that never refresh.
    let pool: KeychainPool?
    let ledger = CodexRefreshLedger()
    public init(usageStore: CodexUsageStore = CodexUsageStore(),
                http: HTTPClient = URLSessionHTTPClient(),
                authURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/auth.json"),
                pool: KeychainPool? = nil) {
        self.usageStore = usageStore; self.http = http; self.authURL = authURL; self.pool = pool
    }

    public func fetchUsage(_ cred: Credential, account: Account) async throws -> UsageReport {
        guard case var .codex(c) = cred else { return UsageReport() }
        // The live status endpoint the CLI's own TUI reads comes first: it is this credential's own
        // reading (the SQLite log is whichever account the CLI last ran as, and current CLI versions
        // stopped logging `rate_limits` at all), and it is the only source of banked resets. A GET,
        // not a completion — no quota burn. Best-effort: a transient failure falls back to the log
        // rather than failing the whole report. A rejected token does not — see `recover`.
        var (live, status) = (try? await fetchLiveSnapshot(accessToken: c.accessToken, accountId: c.accountId)) ?? (nil, 0)
        if status == 401 || status == 403 {
            let fromCLI: Bool
            (c, fromCLI) = try await recover(c, account: account, refusedWith: status)
            (live, status) = (try? await fetchLiveSnapshot(accessToken: c.accessToken, accountId: c.accountId)) ?? (nil, 0)
            // The CLI refreshes its token only when it runs, and an access token lives ten days, so
            // an idle CLI's token being refused is not a dead login. It is the CLI's to refresh; the
            // log below is this account's own reading meanwhile.
            if (status == 401 || status == 403) && !fromCLI { throw ProviderError.unauthorized(status) }
        }
        let plan = (JWT.openAIAuth(c.idToken)?["chatgpt_plan_type"] as? String)?.capitalized
        let rates = live.flatMap { $0.windows.isEmpty ? nil : $0 }
            ?? (try? usageStore.latestSnapshot()) ?? .init()
        var resetCredits = live?.resetCredits
        // The count is on `/wham/usage`; the expiry dates need the details endpoint, and only a
        // non-zero count has an expiry worth asking for.
        if let count = resetCredits?.count, count > 0,
           let details = try? await fetchResetCreditDetails(accessToken: c.accessToken, accountId: c.accountId) {
            resetCredits = ResetCredits(count: count, nextExpiry: details.nextExpiry)
        }
        return UsageReport(plan: plan, windows: rates.windows, limitReached: rates.limitReached,
                           resetCredits: resetCredits)
    }

    /// Nil on a non-200, so the caller can tell "no reading" from "a reading with no windows"; the
    /// status says whether the token itself was refused.
    private func fetchLiveSnapshot(accessToken: String, accountId: String) async throws -> (CodexRateLimitParser.Snapshot?, Int) {
        let (data, status) = try await http.send(OAuthBuilders.codexUsage(accessToken: accessToken, accountId: accountId))
        guard status == 200 else { return (nil, status) }
        return (try CodexRateLimitParser.snapshot(fromUsage: data), status)
    }

    /// A fresher credential after `/wham/usage` refused this one. AccountTray never refreshes the
    /// pool copy on a schedule, so a refused token is usually just an old one, not a dead login.
    ///
    /// The account the CLI is signed in as is the CLI's to refresh: its `auth.json` holds the live
    /// pair, and exchanging the pool's copy of a rotating refresh token would spend the one the CLI
    /// holds (`refresh_token_reused`). So that account adopts `auth.json`. Any other account's
    /// pool copy is the only one there is, and is refreshed here, once per refresh token.
    ///
    /// A router-owned account (`Account.refreshedBy`, switchyard#186) is never refreshed and never
    /// written: the router rotated the pair after importing it, so the pool's refresh token is
    /// spent, and presenting it again is the reuse that can revoke the router's grant. Its
    /// `auth.json` may still be read when the CLI is signed in as it — the CLI's own login — but
    /// is not copied into the pool. Otherwise the refusal is final for this fetch:
    /// `RouterOwnedTokenRefused`, which the row shows as a quiet "refreshed by switchyard".
    ///
    /// - Returns: the credential, and whether it is the CLI's own copy.
    private func recover(_ c: CodexCred, account: Account,
                         refusedWith status: Int) async throws -> (CodexCred, fromCLI: Bool) {
        if let data = try? Data(contentsOf: authURL), let live = try? CodexAuthFile.parse(data),
           live.accountId == c.accountId {
            if live != c && !account.isRouterOwned { save(live, account) }
            return (live, true)
        }
        if account.isRouterOwned, let owner = account.refreshedBy {
            throw RouterOwnedTokenRefused(owner: owner, status: status)
        }
        guard !c.refreshToken.isEmpty else { throw ProviderError.refreshRejected(0) }
        let fresh = try await ledger.exchange(c.refreshToken) { [http] in
            let (data, status) = try await http.send(OAuthBuilders.codexRefresh(refreshToken: c.refreshToken))
            if status == 400 || status == 401 { throw ProviderError.refreshRejected(status) }
            let stamp = ISO8601DateFormatter().string(from: Date())
            guard status == 200, var next = OAuthFlows.codexCred(fromTokenJSON: data, lastRefresh: stamp)
            else { throw HTTPStatusError(status: status) }
            if next.refreshToken.isEmpty { next.refreshToken = c.refreshToken }
            return next
        }
        save(fresh, account)
        return (fresh, false)
    }

    private func save(_ c: CodexCred, _ account: Account) {
        // Belt and braces for `recover`: the router's vault item is not ours to rewrite.
        guard !account.isRouterOwned else { return }
        do { try pool?.save(.codex(c), for: account) }
        catch {
            NSLog("codex: could not store the refreshed credential for %@: %@",
                  account.poolKey, String(describing: error))
        }
    }

    private func fetchResetCreditDetails(accessToken: String, accountId: String) async throws -> ResetCredits? {
        let (data, status) = try await http.send(
            OAuthBuilders.codexResetCredits(accessToken: accessToken, accountId: accountId))
        guard status == 200 else { return nil }
        return try CodexRateLimitParser.resetCreditDetails(data)
    }

    public func currentActiveEmail() -> String? {
        guard let data = try? Data(contentsOf: authURL),
              let cred = try? CodexAuthFile.parse(data) else { return nil }
        return JWT.decodePayload(cred.idToken)?["email"] as? String
    }
}

/// A transient refresh failure (network, 5xx, rate limit), which the ledger forgets so the next
/// fetch retries.
struct HTTPStatusError: Error { let status: Int }

/// Codex refresh exchanges, one per refresh token, for the life of the process. Codex rotates the
/// refresh token and rejects a spent one, so a timer fetch and a manual refresh racing on the same
/// stale credential must share one exchange. A rejection is kept: presenting the token again
/// cannot succeed and may count as reuse.
actor CodexRefreshLedger {
    private var exchanges: [String: Task<CodexCred, Error>] = [:]

    func exchange(_ refreshToken: String,
                  _ run: @escaping @Sendable () async throws -> CodexCred) async throws -> CodexCred {
        if let running = exchanges[refreshToken] { return try await running.value }
        let task = Task { try await run() }
        exchanges[refreshToken] = task
        do {
            return try await task.value
        } catch {
            if !(error is CodexProvider.ProviderError), exchanges[refreshToken] == task {
                exchanges[refreshToken] = nil
            }
            throw error
        }
    }
}

import Foundation

public struct CodexProvider: Provider {
    public let id = ProviderID.codex
    let usageStore: CodexUsageStore
    let http: HTTPClient
    let authURL: URL
    public init(usageStore: CodexUsageStore = CodexUsageStore(),
                http: HTTPClient = URLSessionHTTPClient(),
                authURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/auth.json")) {
        self.usageStore = usageStore; self.http = http; self.authURL = authURL
    }

    public func fetchUsage(_ cred: Credential, account _: Account) async throws -> UsageReport {
        guard case let .codex(c) = cred else { return UsageReport() }
        let plan = (JWT.openAIAuth(c.idToken)?["chatgpt_plan_type"] as? String)?.capitalized
        // The live status endpoint the CLI's own TUI reads comes first: it is this credential's own
        // reading (the SQLite log is whichever account the CLI last ran as, and current CLI versions
        // stopped logging `rate_limits` at all), and it is the only source of banked resets. A GET,
        // not a completion — no quota burn. Best-effort throughout: a failure here must not fail the
        // whole report (plan/identity still resolved above).
        let live = try? await fetchLiveSnapshot(accessToken: c.accessToken, accountId: c.accountId)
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

    /// Nil on a non-200, so the caller can tell "no reading" from "a reading with no windows".
    private func fetchLiveSnapshot(accessToken: String, accountId: String) async throws -> CodexRateLimitParser.Snapshot? {
        let (data, status) = try await http.send(OAuthBuilders.codexUsage(accessToken: accessToken, accountId: accountId))
        guard status == 200 else { return nil }
        return try CodexRateLimitParser.snapshot(fromUsage: data)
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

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
        var snapshot = (try? usageStore.latestSnapshot()) ?? .init()
        // SQLite log scrape finds nothing on current CLI versions (its logging format has moved
        // on) — fall back to the live status endpoint the CLI's own TUI reads. Best-effort: a
        // failure here must not fail the whole report (plan/identity still resolved above).
        if snapshot.windows.isEmpty {
            snapshot = (try? await fetchLiveSnapshot(accessToken: c.accessToken, accountId: c.accountId)) ?? .init()
        }
        return UsageReport(plan: plan, windows: snapshot.windows, limitReached: snapshot.limitReached)
    }

    private func fetchLiveSnapshot(accessToken: String, accountId: String) async throws -> CodexRateLimitParser.Snapshot {
        let (data, status) = try await http.send(OAuthBuilders.codexUsage(accessToken: accessToken, accountId: accountId))
        guard status == 200 else { return .init() }
        return try CodexRateLimitParser.snapshot(fromUsage: data)
    }

    public func currentActiveEmail() -> String? {
        guard let data = try? Data(contentsOf: authURL),
              let cred = try? CodexAuthFile.parse(data) else { return nil }
        return JWT.decodePayload(cred.idToken)?["email"] as? String
    }
}

import Foundation

public struct ClaudeProvider: Provider {
    public enum ProviderError: Error { case http(Int) }

    public let id = ProviderID.claude
    let http: HTTPClient
    let secretStore: SecretStore
    let pool: KeychainPool
    public init(http: HTTPClient = URLSessionHTTPClient(), secretStore: SecretStore = KeychainSecretStore(),
                pool: KeychainPool = KeychainPool()) {
        self.http = http; self.secretStore = secretStore; self.pool = pool
    }

    public func fetchUsage(_ cred: Credential, account: Account) async throws -> UsageReport {
        guard case let .claude(original) = cred else { return UsageReport() }
        let c = await refreshedIfNeeded(original, account: account)
        let h = ["Authorization": "Bearer \(c.accessToken)",
                 "Content-Type": "application/json", "anthropic-beta": "oauth-2025-04-20"]
        let (uData, uStatus) = try await http.send(HTTPRequest(method: "GET",
            url: URL(string: "https://api.anthropic.com/api/oauth/usage")!, headers: h))
        guard uStatus == 200 else { throw ProviderError.http(uStatus) }
        let (windows, extra) = try ClaudeUsageParser.parse(uData)
        let (pData, pStatus) = try await http.send(HTTPRequest(method: "GET",
            url: URL(string: "https://api.anthropic.com/api/oauth/profile")!, headers: h))
        guard pStatus == 200 else { throw ProviderError.http(pStatus) }
        let profile = try ClaudeProfileParser.parse(pData)
        return UsageReport(plan: profile.plan, windows: windows, extra: extra, nextBilling: profile.nextBilling)
    }

    /// Refresh only within ~60s of expiry (the endpoint is rate-limited) — matches the spec's
    /// documented policy. Was previously never wired up anywhere, so a session left running past
    /// token expiry silently fell back to an empty/failed-looking report instead of refreshing.
    private func refreshedIfNeeded(_ c: ClaudeCred, account: Account) async -> ClaudeCred {
        guard let exp = c.expiresAt, let rt = c.refreshToken else { return c }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        guard exp - nowMs <= 60_000 else { return c }
        guard let (data, status) = try? await http.send(OAuthBuilders.claudeRefresh(refreshToken: rt)),
              status == 200,
              var refreshed = OAuthFlows.claudeCred(fromTokenJSON: data, nowMs: nowMs, subscriptionType: c.subscriptionType)
        else { return c }
        if refreshed.refreshToken == nil { refreshed.refreshToken = rt } // some responses omit rotation
        refreshed.rateLimitTier = c.rateLimitTier
        try? pool.save(.claude(refreshed), for: account)
        return refreshed
    }

    public func currentActiveEmail() -> String? {
        guard let blob = secretStore.get(service: "Claude Code-credentials", account: NSUserName()),
              let cred = ClaudeMerge.extractCred(from: blob) else { return nil }
        // identity isn't in the blob; expose the token presence by returning nil-safe marker.
        // The app matches active by comparing this token's account via /profile when online.
        return cred.accessToken.isEmpty ? nil : "active"
    }
}

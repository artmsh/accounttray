import Foundation

public struct ClaudeProvider: Provider {
    public let id = ProviderID.claude
    let http: HTTPClient
    let secretStore: SecretStore
    public init(http: HTTPClient = URLSessionHTTPClient(), secretStore: SecretStore = KeychainSecretStore()) {
        self.http = http; self.secretStore = secretStore
    }

    public func fetchUsage(_ cred: Credential, account _: Account) async throws -> UsageReport {
        guard case let .claude(c) = cred else { return UsageReport() }
        let h = ["Authorization": "Bearer \(c.accessToken)",
                 "Content-Type": "application/json", "anthropic-beta": "oauth-2025-04-20"]
        let (uData, _) = try await http.send(HTTPRequest(method: "GET",
            url: URL(string: "https://api.anthropic.com/api/oauth/usage")!, headers: h))
        let (windows, extra) = try ClaudeUsageParser.parse(uData)
        let (pData, _) = try await http.send(HTTPRequest(method: "GET",
            url: URL(string: "https://api.anthropic.com/api/oauth/profile")!, headers: h))
        let profile = try ClaudeProfileParser.parse(pData)
        return UsageReport(plan: profile.plan, windows: windows, extra: extra, nextBilling: profile.nextBilling)
    }

    public func currentActiveEmail() -> String? {
        guard let blob = secretStore.get(service: "Claude Code-credentials", account: NSUserName()),
              let cred = ClaudeMerge.extractCred(from: blob) else { return nil }
        // identity isn't in the blob; expose the token presence by returning nil-safe marker.
        // The app matches active by comparing this token's account via /profile when online.
        return cred.accessToken.isEmpty ? nil : "active"
    }
}

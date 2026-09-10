import Foundation

/// Vercel AI Gateway. The easiest of the four: `GET /v1/credits` needs no admin or management key
/// kind — any gateway key reads the team's balance and its spend to date.
///
/// The per-day spend report (`/v1/report`) is deliberately never called: it is billed at $5 per
/// 1,000 queries, which on the tray's refresh timer would be a standing charge, and it is gated to
/// Pro/Enterprise besides. `total_used` from the balance call covers the same ground for free.
public struct VercelAIGatewayProvider: APIKeyProvider {

    public let id = ProviderID.vercelAIGateway
    let http: HTTPClient
    let baseURL: String

    public init(http: HTTPClient = URLSessionHTTPClient(),
                baseURL: String = "https://ai-gateway.vercel.sh/v1") {
        self.http = http; self.baseURL = baseURL
    }

    private func headers(_ key: String) -> [String: String] {
        ["Authorization": "Bearer \(key)", "Accept": "application/json"]
    }

    public func fetchUsage(_ cred: Credential, account _: Account) async throws -> UsageReport {
        guard case let .apiKey(key) = cred else { return UsageReport() }
        let (balance, used) = try await credits(key)
        return UsageReport(
            extra: ExtraUsage(isEnabled: true,
                              usedCredits: NSDecimalNumber(decimal: used).doubleValue,
                              // `total_used` is spend to date, against no ceiling: budgets are the
                              // gateway's spend caps and have no documented REST read at all.
                              monthlyLimit: nil, currency: "USD", label: "Spend · total"),
            balance: [balance])
    }

    private func credits(_ key: String) async throws -> (BalanceLine, Decimal) {
        guard let url = URL(string: "\(baseURL)/credits") else { throw APIKeyError.badURL }
        let (data, status) = try await http.send(
            HTTPRequest(method: "GET", url: url, headers: headers(key)))
        guard status == 200 else {
            throw status == 401 || status == 403 ? APIKeyError.invalidKey : APIKeyError.http(status)
        }
        return try VercelCreditsParser.parse(data)
    }

    /// `/v1/credits`, not `/v1/models`: the model catalog is documented as needing no
    /// authentication, so it answers 200 to a garbage key and validates nothing.
    public func validateKey(_ key: String) async throws { _ = try await credits(key) }

    public func currentActiveEmail() -> String? { nil }
}

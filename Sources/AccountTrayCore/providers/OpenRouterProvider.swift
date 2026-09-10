import Foundation

/// OpenRouter. The one provider here whose ordinary inference key reads real spend:
/// `GET /api/v1/key` returns this key's rolling usage and its own spending cap, and says which of
/// the two key kinds it is.
///
/// The account *balance* is a different question and needs a management key — which, by design,
/// cannot make inference calls at all. So one account holds one key, and which sections it fills
/// follows from `is_management_key` at fetch time rather than from a second stored credential: an
/// inference key fills the spend line and reports the balance as unavailable; a management key
/// fills the balance.
public struct OpenRouterProvider: APIKeyProvider {

    public let id = ProviderID.openrouter
    let http: HTTPClient
    let baseURL: String

    public init(http: HTTPClient = URLSessionHTTPClient(),
                baseURL: String = "https://openrouter.ai/api/v1") {
        self.http = http; self.baseURL = baseURL
    }

    private func headers(_ key: String) -> [String: String] {
        ["Authorization": "Bearer \(key)", "Accept": "application/json"]
    }

    public func fetchUsage(_ cred: Credential, account _: Account) async throws -> UsageReport {
        guard case let .apiKey(key) = cred else { return UsageReport() }
        let info = try await keyInfo(key)

        // `limit` is THIS KEY's spending cap, not the account's money, and `limit_reset` says how
        // often it refills. Only a monthly cadence belongs next to a month's spend; a daily cap
        // beside a monthly figure would read as a limit already blown through.
        let monthlyCap = info.limitReset?.lowercased() == "monthly" ? info.limit : nil
        let extra = ExtraUsage(isEnabled: true, usedCredits: info.usageMonthly,
                               monthlyLimit: monthlyCap, currency: "USD", label: "Spend · month")

        var balance: [BalanceLine] = []
        var unavailable: [UsageUnavailable] = []
        if info.isManagementKey {
            balance = (try? await credits(key)).map { [$0] } ?? []
        } else {
            unavailable.append(UsageUnavailable(.balance, .requiresManagementKey))
        }
        return UsageReport(plan: plan(info), extra: extra, balance: balance, unavailable: unavailable)
    }

    /// What the pill can honestly say: both flags are read from the wire, and neither is a plan
    /// name, so the row says what the *key* is rather than inventing a tier.
    private func plan(_ info: OpenRouterKeyParser.KeyInfo) -> String? {
        if info.isManagementKey { return "management key" }
        return info.isFreeTier ? "free tier" : nil
    }

    private func keyInfo(_ key: String) async throws -> OpenRouterKeyParser.KeyInfo {
        guard let url = URL(string: "\(baseURL)/key") else { throw APIKeyError.badURL }
        let (data, status) = try await http.send(
            HTTPRequest(method: "GET", url: url, headers: headers(key)))
        guard status == 200 else {
            throw status == 401 || status == 403 ? APIKeyError.invalidKey : APIKeyError.http(status)
        }
        return try OpenRouterKeyParser.parseKey(data)
    }

    private func credits(_ key: String) async throws -> BalanceLine {
        guard let url = URL(string: "\(baseURL)/credits") else { throw APIKeyError.badURL }
        let (data, status) = try await http.send(
            HTTPRequest(method: "GET", url: url, headers: headers(key)))
        guard status == 200 else { throw APIKeyError.http(status) }
        return try OpenRouterKeyParser.parseCredits(data)
    }

    /// `GET /api/v1/key` validates and meters in one call — the cheapest of the four.
    public func validateKey(_ key: String) async throws { _ = try await keyInfo(key) }

    public func currentActiveEmail() -> String? { nil }
}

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

        // `limit`/`limit_remaining` meter THIS KEY's spending cap; `usage_monthly` meters the
        // calendar month. They are different accumulators, so they must never share one "x / y"
        // line — the cap's own consumption is `limit - limit_remaining`, and only a cap that
        // refills monthly can carry a monthly caption. An uncapped key has no ceiling to read
        // against, so it reports the month's spend alone.
        let extra: ExtraUsage
        if info.limitReset?.lowercased() == "monthly", let limit = info.limit {
            let spentAgainstCap = info.limitRemaining.map { max(limit - $0, 0) } ?? info.usageMonthly
            extra = ExtraUsage(isEnabled: true, usedCredits: spentAgainstCap, monthlyLimit: limit,
                               currency: "USD", label: "Key cap · month")
        } else {
            extra = ExtraUsage(isEnabled: true, usedCredits: info.usageMonthly, monthlyLimit: nil,
                               currency: "USD", label: "Spend · month")
        }

        var balance: [BalanceLine] = []
        var unavailable: [UsageUnavailable] = []
        if info.isManagementKey {
            // Deliberately *not* swallowed into an empty balance, and deliberately not turned into
            // a `UsageUnavailable`: that type is an entitlement statement the coordinator never
            // retries, and a 5xx or a drifted body is neither permanent nor an entitlement. A
            // management key that cannot read /credits has nothing to say about the balance, so the
            // whole row reads `.failed` — visibly retryable — rather than asserting a complete
            // picture with the balance line quietly missing.
            balance = [try await credits(key)]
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
        guard status == 200 else {
            throw status == 401 || status == 403 ? APIKeyError.invalidKey : APIKeyError.http(status)
        }
        return try OpenRouterKeyParser.parseCredits(data)
    }

    /// `GET /api/v1/key` validates and meters in one call — the cheapest of the four.
    public func validateKey(_ key: String) async throws { _ = try await keyInfo(key) }

    public func currentActiveEmail() -> String? { nil }
}

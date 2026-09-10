import Foundation

/// OpenAI platform API key, as opposed to the Codex/ChatGPT subscription login.
///
/// Every `/v1/organization/*` path in OpenAI's own OpenAPI spec is declared
/// `security: [{AdminApiKeyAuth: []}]`, so a project or service-account key can read no spend at
/// all — it can only prove it is a key. There is no prepaid-balance endpoint for any key kind.
public struct OpenAIAPIProvider: APIKeyProvider {

    public let id = ProviderID.openaiAPI
    let http: HTTPClient
    let baseURL: String
    let now: @Sendable () -> Date

    public init(http: HTTPClient = URLSessionHTTPClient(),
                baseURL: String = "https://api.openai.com",
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.http = http; self.baseURL = baseURL; self.now = now
    }

    private func headers(_ key: String) -> [String: String] {
        ["Authorization": "Bearer \(key)", "Accept": "application/json"]
    }

    public func fetchUsage(_ cred: Credential, account _: Account) async throws -> UsageReport {
        guard case let .apiKey(key) = cred else { return UsageReport() }
        let start = MonthToDate.unixSeconds(MonthToDate.start(now()))
        // limit=31: daily buckets, and a month has at most 31 of them. The default page size is 7,
        // so asking for the month explicitly is what keeps the figure from being quietly short.
        let query = "\(baseURL)/v1/organization/costs?start_time=\(start)&limit=31"
        guard let url = URL(string: query) else { throw APIKeyError.badURL }

        let (data, status) = try await http.send(
            HTTPRequest(method: "GET", url: url, headers: headers(key)))
        if status == 200 {
            let first = try OpenAICostParser.totalSpend(data)
            var amount = first.amount
            let currency = first.currency
            // Belt and braces: if the org's buckets are split further than the day (grouping is
            // server-side), keep following the cursor. Best-effort, for the same reason as
            // Anthropic's — page one already settled that this key may read costs.
            var cursor = OpenAICostParser.nextPage(data)
            var pages = 1
            while let token = cursor, pages < PageCursor.maxPages {
                guard let next = URL(string: "\(query)&page=\(PageCursor.escaped(token))"),
                      let (more, moreStatus) = try? await http.send(
                          HTTPRequest(method: "GET", url: next, headers: headers(key))),
                      moreStatus == 200,
                      let page = try? OpenAICostParser.totalSpend(more) else { break }
                // Same guard as Anthropic's: a cursor that does not advance means the body is a
                // repeat, and adding it again would over-report.
                let advanced = OpenAICostParser.nextPage(more)
                if advanced == token { break }
                amount += page.amount
                cursor = advanced
                pages += 1
            }
            let limit = await spendLimit(key)
            return UsageReport(extra: ExtraUsage(
                isEnabled: true, usedCredits: NSDecimalNumber(decimal: amount).doubleValue,
                monthlyLimit: limit.map { NSDecimalNumber(decimal: $0.amount).doubleValue },
                currency: limit?.currency ?? currency, label: "Spend · month"))
        }
        if status == 429 || status >= 500 { throw APIKeyError.http(status) }
        try await validateKey(key)
        return UsageReport(unavailable: [UsageUnavailable(.usage, .requiresAdminKey)])
    }

    /// The org's hard monthly ceiling, when one is actually being enforced. Best-effort: an admin
    /// key that can read costs but not this leaves the spend line without a ceiling rather than
    /// failing the whole fetch.
    private func spendLimit(_ key: String) async -> OpenAICostParser.SpendLimit? {
        guard let url = URL(string: "\(baseURL)/v1/organization/spend_limit"),
              let (data, status) = try? await http.send(
                  HTTPRequest(method: "GET", url: url, headers: headers(key))),
              status == 200,
              let limit = try? OpenAICostParser.spendLimit(data),
              limit.isEnforcing
        else { return nil }
        return limit
    }

    /// `GET /v1/models` — the one authenticated call a plain project key is entitled to.
    public func validateKey(_ key: String) async throws {
        guard let url = URL(string: "\(baseURL)/v1/models") else { throw APIKeyError.badURL }
        let (_, status) = try await http.send(
            HTTPRequest(method: "GET", url: url, headers: headers(key)))
        if status == 200 { return }
        throw status == 401 || status == 403 ? APIKeyError.invalidKey : APIKeyError.http(status)
    }

    public func currentActiveEmail() -> String? { nil }
}

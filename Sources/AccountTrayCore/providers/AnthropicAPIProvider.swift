import Foundation

/// Anthropic platform API key (`sk-ant-api…`), as opposed to the Claude Code subscription login.
///
/// Spend lives behind the Admin API: only an admin-class credential (an `sk-ant-admin…` key, or a
/// personal/service key that is not scoped to a workspace) can read `cost_report`, and an
/// individual — non-organization — account has no Admin API at all. So an ordinary key is a
/// perfectly valid account that reports no usage, which is what `UsageUnavailable` is for. There is
/// no credit-balance endpoint on this API in any documentation, for any key kind, so none is
/// attempted.
public struct AnthropicAPIProvider: APIKeyProvider {

    public let id = ProviderID.anthropicAPI
    let http: HTTPClient
    let baseURL: String
    /// Injected so the month-to-date range — and therefore the request URL — is deterministic.
    let now: @Sendable () -> Date

    public init(http: HTTPClient = URLSessionHTTPClient(),
                baseURL: String = "https://api.anthropic.com",
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.http = http; self.baseURL = baseURL; self.now = now
    }

    static let apiVersion = "2023-06-01"

    private func headers(_ key: String) -> [String: String] {
        ["x-api-key": key, "anthropic-version": Self.apiVersion, "Accept": "application/json"]
    }

    public func fetchUsage(_ cred: Credential, account _: Account) async throws -> UsageReport {
        guard case let .apiKey(key) = cred else { return UsageReport() }
        let at = now()
        let from = MonthToDate.rfc3339(MonthToDate.start(at))
        let to = MonthToDate.rfc3339(MonthToDate.nextDayStart(at))
        let query =
            "\(baseURL)/v1/organizations/cost_report?starting_at=\(from)&ending_at=\(to)&bucket_width=1d"
        guard let url = URL(string: query) else { throw APIKeyError.badURL }

        let (data, status) = try await http.send(
            HTTPRequest(method: "GET", url: url, headers: headers(key)))
        if status == 200 {
            // Page one's currency is the authoritative one: a later page may carry no results at
            // all, and reading the parser's default off it would silently relabel the figure.
            let first = try AnthropicCostReportParser.totalSpend(data)
            var amount = first.amount
            let currency = first.currency
            // A month can span more buckets than one page holds, and a first-page-only sum is a
            // wrong number that looks right. Later pages are best-effort: whatever goes wrong on
            // page two, the key has already proved it is admin-class, so the answer is a slightly
            // short total, never the "needs an admin key" sentence below.
            var cursor = AnthropicCostReportParser.nextPage(data)
            var pages = 1
            while let token = cursor, pages < PageCursor.maxPages {
                guard let next = URL(string: "\(query)&page=\(PageCursor.escaped(token))"),
                      let (more, moreStatus) = try? await http.send(
                          HTTPRequest(method: "GET", url: next, headers: headers(key))),
                      moreStatus == 200,
                      let page = try? AnthropicCostReportParser.totalSpend(more) else { break }
                // A server that ignores an unknown `page` param answers with page one again, for
                // ever. Summing that would inflate the figure — worse than the truncation the loop
                // exists to fix — so an unadvanced cursor ends the loop before it accumulates.
                let advanced = AnthropicCostReportParser.nextPage(more)
                if advanced == token { break }
                amount += page.amount
                cursor = advanced
                pages += 1
            }
            return UsageReport(extra: ExtraUsage(
                isEnabled: true, usedCredits: NSDecimalNumber(decimal: amount).doubleValue,
                monthlyLimit: nil, currency: currency, label: "Spend · month"))
        }
        // A rate limit or an outage is a transient failure, not a verdict about the key. Laundering
        // one into "needs an admin key" would put a permanent, wrong sentence on the row.
        if status == 429 || status >= 500 { throw APIKeyError.http(status) }
        // Everything else on the admin endpoint means "this credential is not admin-class" — the
        // status codes differ between a workspace-scoped key, an individual account and a plain
        // personal key, and only one of those distinctions is documented, so the key's own validity
        // is settled by the endpoint that does not need admin rights.
        try await validateKey(key)
        return UsageReport(unavailable: [UsageUnavailable(.usage, .requiresAdminKey)])
    }

    /// `GET /v1/models?limit=1` — authenticated, bills nothing.
    public func validateKey(_ key: String) async throws {
        guard let url = URL(string: "\(baseURL)/v1/models?limit=1") else { throw APIKeyError.badURL }
        let (data, status) = try await http.send(
            HTTPRequest(method: "GET", url: url, headers: headers(key)))
        if status == 200 { return }
        // A multi-workspace identity-linked key is rejected here for the *header* it lacks, not for
        // being unauthentic: reaching that error proves the key authenticated.
        if status == 400,
           let body = String(data: data, encoding: .utf8),
           body.contains("anthropic-workspace-id") { return }
        throw status == 401 || status == 403 ? APIKeyError.invalidKey : APIKeyError.http(status)
    }

    public func currentActiveEmail() -> String? { nil }   // an API key is installed nowhere
}

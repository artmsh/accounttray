import Testing
import Foundation
@testable import AccountTrayCore

/// Fixed clock, so the month-to-date range — and with it the request URL every stub keys off — is
/// the same on every machine and every day of the month.
private let fixedNow = DateParse.iso("2026-09-10T12:00:00Z")!
private let key = Credential.apiKey("sk-test")

// MARK: - Anthropic

private let anthropicCostURL =
    "https://api.anthropic.com/v1/organizations/cost_report" +
    "?starting_at=2026-09-01T00:00:00Z&ending_at=2026-09-11T00:00:00Z&bucket_width=1d"
private let anthropicModelsURL = "https://api.anthropic.com/v1/models?limit=1"

@Test func anthropicAdminKeyReportsMonthToDateSpend() async throws {
    let http = StubHTTPClient()
    http.responses[anthropicCostURL] = .init(status: 200, body: Data(Fixtures.anthropicCostReport.utf8))
    let p = AnthropicAPIProvider(http: http, now: { fixedNow })
    let report = try await p.fetchUsage(key, account: Account(provider: .anthropicAPI, email: "work"))
    #expect(report.extra?.usedCredits == 20.00)
    #expect(report.extra?.monthlyLimit == nil)     // the tier cap is not readable by API
    #expect(report.extra?.label == "Spend · month")
    #expect(report.extra?.isOverage == false)      // metered spend, not overage: no alarm
    #expect(report.unavailable.isEmpty)
    #expect(report.windows.isEmpty)                // no window quota exists for an API key
    #expect(report.balance.isEmpty)                // and no balance endpoint exists at all
}

@Test func anthropicPlainKeyIsAValidAccountThatCannotReportUsage() async throws {
    let http = StubHTTPClient()
    http.responses[anthropicCostURL] = .init(status: 403, body: Data(Fixtures.anthropicAdminRefused.utf8))
    http.responses[anthropicModelsURL] = .init(status: 200, body: Data(Fixtures.anthropicModels.utf8))
    let p = AnthropicAPIProvider(http: http, now: { fixedNow })
    // The point of the whole feature: this must NOT throw.
    let report = try await p.fetchUsage(key, account: Account(provider: .anthropicAPI, email: "work"))
    #expect(report.unavailable == [UsageUnavailable(.usage, .requiresAdminKey)])
    #expect(report.unavailable.first?.message == "Usage needs an admin API key")
    #expect(report.extra == nil)
}

@Test func anthropicBadKeyThrows() async {
    let http = StubHTTPClient()
    http.responses[anthropicCostURL] = .init(status: 401, body: Data())
    http.responses[anthropicModelsURL] = .init(status: 401, body: Data())
    let p = AnthropicAPIProvider(http: http, now: { fixedNow })
    await #expect(throws: APIKeyError.invalidKey) {
        _ = try await p.fetchUsage(key, account: Account(provider: .anthropicAPI, email: "work"))
    }
}

@Test func anthropicRateLimitThrowsRatherThanClaimingTheKeyLacksAdminRights() async {
    // 429 is transient. Rendering it as "needs an admin API key" would put a permanent, wrong
    // sentence on the row, and the next refresh would silently disagree with it.
    let http = StubHTTPClient()
    http.responses[anthropicCostURL] = .init(status: 429, body: Data())
    let p = AnthropicAPIProvider(http: http, now: { fixedNow })
    await #expect(throws: APIKeyError.http(429)) {
        _ = try await p.fetchUsage(key, account: Account(provider: .anthropicAPI, email: "work"))
    }
}

@Test func anthropicSumsEveryPageOfTheMonth() async throws {
    // Page one alone is $10.00; the month is $15.00. A cursor-blind provider would report the
    // first figure, which looks entirely plausible and is wrong every day after the first page.
    let http = StubHTTPClient()
    http.responses[anthropicCostURL] = .init(status: 200, body: Data(Fixtures.anthropicCostReportPage1.utf8))
    http.responses[anthropicCostURL + "&page=page_MjAyNS0wNS0xNFQwMDowMDowMFo%3D"] =
        .init(status: 200, body: Data(Fixtures.anthropicCostReportPage2.utf8))
    let p = AnthropicAPIProvider(http: http, now: { fixedNow })
    let report = try await p.fetchUsage(key, account: Account(provider: .anthropicAPI, email: "work"))
    #expect(report.extra?.usedCredits == 15.00)
}

@Test func anthropicStopsWhenTheCursorDoesNotAdvance() async throws {
    // `page` is documented for OpenAI's costs endpoint; for Anthropic only the response cursor is.
    // If the param name is wrong the server may ignore it and hand back page one for ever — so an
    // unadvanced cursor must end the loop, not multiply the month's spend by twelve.
    let http = StubHTTPClient()
    http.responses[anthropicCostURL] = .init(status: 200, body: Data(Fixtures.anthropicCostReportPage1.utf8))
    http.responses[anthropicCostURL + "&page=page_MjAyNS0wNS0xNFQwMDowMDowMFo%3D"] =
        .init(status: 200, body: Data(Fixtures.anthropicCostReportPage1.utf8))
    let p = AnthropicAPIProvider(http: http, now: { fixedNow })
    let report = try await p.fetchUsage(key, account: Account(provider: .anthropicAPI, email: "work"))
    #expect(report.extra?.usedCredits == 10.00)
}

@Test func anthropicKeepsThePartialTotalWhenAlaterPageFails() async throws {
    // The key already proved it is admin-class on page one. A failure after that is a short total,
    // never the "needs an admin API key" sentence.
    let http = StubHTTPClient()
    http.responses[anthropicCostURL] = .init(status: 200, body: Data(Fixtures.anthropicCostReportPage1.utf8))
    let p = AnthropicAPIProvider(http: http, now: { fixedNow })
    let report = try await p.fetchUsage(key, account: Account(provider: .anthropicAPI, email: "work"))
    #expect(report.extra?.usedCredits == 10.00)
    #expect(report.unavailable.isEmpty)
}

@Test func anthropicAsksForADayAlignedRange() async throws {
    // Both bounds land on UTC midnight, as every documented example does: the endpoint buckets by
    // UTC day, and a mid-day bound is at best untested, at worst a 400 the app would misread.
    let http = StubHTTPClient()
    http.responses[anthropicCostURL] = .init(status: 200, body: Data(Fixtures.anthropicCostReport.utf8))
    let p = AnthropicAPIProvider(http: http, now: { fixedNow })
    _ = try await p.fetchUsage(key, account: Account(provider: .anthropicAPI, email: "work"))
    let asked = try #require(http.seen.first)
    #expect(asked.contains("starting_at=2026-09-01T00:00:00Z"))
    #expect(asked.contains("ending_at=2026-09-11T00:00:00Z"))
}

@Test func anthropicValidateAcceptsAWorkspaceHeaderComplaint() async throws {
    // A 400 that names the missing workspace header still proves the key authenticated.
    let http = StubHTTPClient()
    http.responses[anthropicModelsURL] = .init(status: 400, body: Data(
        #"{"type":"error","error":{"type":"invalid_request_error","message":"anthropic-workspace-id header required"}}"#.utf8))
    try await AnthropicAPIProvider(http: http, now: { fixedNow }).validateKey("sk-test")
}

@Test func anthropicValidateRejectsABadKey() async {
    let http = StubHTTPClient()
    http.responses[anthropicModelsURL] = .init(status: 401, body: Data())
    await #expect(throws: APIKeyError.invalidKey) {
        try await AnthropicAPIProvider(http: http, now: { fixedNow }).validateKey("sk-nope")
    }
}

// MARK: - OpenAI

private let openaiCostsURL = "https://api.openai.com/v1/organization/costs?start_time=1788220800&limit=31"
private let openaiLimitURL = "https://api.openai.com/v1/organization/spend_limit"
private let openaiModelsURL = "https://api.openai.com/v1/models"

@Test func openAIAdminKeyReportsSpendAgainstAnEnforcedLimit() async throws {
    let http = StubHTTPClient()
    http.responses[openaiCostsURL] = .init(status: 200, body: Data(Fixtures.openaiCosts.utf8))
    http.responses[openaiLimitURL] = .init(status: 200, body: Data(Fixtures.openaiSpendLimit.utf8))
    let p = OpenAIAPIProvider(http: http, now: { fixedNow })
    let report = try await p.fetchUsage(key, account: Account(provider: .openaiAPI, email: "work"))
    #expect(report.extra?.usedCredits == 12.40)   // dollars on the wire
    #expect(report.extra?.monthlyLimit == 100.00) // cents on the wire
    #expect(report.unavailable.isEmpty)
}

@Test func openAISpendLimitThatIsNotEnforcedIsNotShownAsACeiling() async throws {
    let http = StubHTTPClient()
    http.responses[openaiCostsURL] = .init(status: 200, body: Data(Fixtures.openaiCosts.utf8))
    http.responses[openaiLimitURL] = .init(status: 200, body: Data(Fixtures.openaiSpendLimitNotEnforcing.utf8))
    let p = OpenAIAPIProvider(http: http, now: { fixedNow })
    let report = try await p.fetchUsage(key, account: Account(provider: .openaiAPI, email: "work"))
    #expect(report.extra?.monthlyLimit == nil)
}

@Test func openAIProjectKeyIsAValidAccountThatCannotReportUsage() async throws {
    let http = StubHTTPClient()
    http.responses[openaiCostsURL] = .init(status: 401, body: Data())
    http.responses[openaiModelsURL] = .init(status: 200, body: Data(Fixtures.openaiModels.utf8))
    let p = OpenAIAPIProvider(http: http, now: { fixedNow })
    let report = try await p.fetchUsage(key, account: Account(provider: .openaiAPI, email: "work"))
    #expect(report.unavailable == [UsageUnavailable(.usage, .requiresAdminKey)])
    #expect(report.extra == nil)
}

@Test func openAIBadKeyThrows() async {
    let http = StubHTTPClient()
    http.responses[openaiCostsURL] = .init(status: 401, body: Data())
    http.responses[openaiModelsURL] = .init(status: 401, body: Data())
    let p = OpenAIAPIProvider(http: http, now: { fixedNow })
    await #expect(throws: APIKeyError.invalidKey) {
        _ = try await p.fetchUsage(key, account: Account(provider: .openaiAPI, email: "work"))
    }
}

@Test func openAISumsEveryPageOfTheMonth() async throws {
    let http = StubHTTPClient()
    http.responses[openaiCostsURL] = .init(status: 200, body: Data(Fixtures.openaiCostsPage1.utf8))
    http.responses[openaiCostsURL + "&page=page_AAAAAGdGxdEiJdKOAAAAAGcqsYA%3D"] =
        .init(status: 200, body: Data(Fixtures.openaiCostsPage2.utf8))
    let p = OpenAIAPIProvider(http: http, now: { fixedNow })
    let report = try await p.fetchUsage(key, account: Account(provider: .openaiAPI, email: "org"))
    #expect(report.extra?.usedCredits == 3.75)
}

// MARK: - OpenRouter

private let orKeyURL = "https://openrouter.ai/api/v1/key"
private let orCreditsURL = "https://openrouter.ai/api/v1/credits"

@Test func openRouterInferenceKeyReportsSpendAndSaysWhyTheBalanceIsMissing() async throws {
    let http = StubHTTPClient()
    http.responses[orKeyURL] = .init(status: 200, body: Data(Fixtures.openrouterKey.utf8))
    // No /credits stub: an inference key must not even ask for it.
    let p = OpenRouterProvider(http: http)
    let report = try await p.fetchUsage(key, account: Account(provider: .openrouter, email: "work"))
    // The cap line reads the cap's own consumption (50 - 30), not the calendar month's 12.5:
    // one meter, one accumulator.
    #expect(report.extra?.usedCredits == 20)
    #expect(report.extra?.monthlyLimit == 50)     // the key's own cap, which refills monthly
    #expect(report.extra?.label == "Key cap · month")
    #expect(report.balance.isEmpty)
    #expect(report.unavailable == [UsageUnavailable(.balance, .requiresManagementKey)])
    #expect(report.unavailable.first?.message == "Balance needs a management key")
    #expect(report.plan == nil)
}

@Test func openRouterNonMonthlyCapIsNotShownAsAMonthlyCeiling() async throws {
    let daily = Fixtures.openrouterKey.replacingOccurrences(of: "\"limit_reset\":\"monthly\"",
                                                           with: "\"limit_reset\":\"daily\"")
    let http = StubHTTPClient()
    http.responses[orKeyURL] = .init(status: 200, body: Data(daily.utf8))
    let report = try await OpenRouterProvider(http: http)
        .fetchUsage(key, account: Account(provider: .openrouter, email: "work"))
    // No monthly ceiling to read against, so the line falls back to the month's own spend.
    #expect(report.extra?.usedCredits == 12.5)
    #expect(report.extra?.monthlyLimit == nil)
    #expect(report.extra?.label == "Spend · month")
}

@Test func openRouterManagementKeyReportsTheAccountBalance() async throws {
    let http = StubHTTPClient()
    http.responses[orKeyURL] = .init(status: 200, body: Data(Fixtures.openrouterManagementKey.utf8))
    http.responses[orCreditsURL] = .init(status: 200, body: Data(Fixtures.openrouterCredits.utf8))
    let p = OpenRouterProvider(http: http)
    let report = try await p.fetchUsage(key, account: Account(provider: .openrouter, email: "ops"))
    #expect(report.balance.first?.total == Decimal(string: "59.25"))
    #expect(report.unavailable.isEmpty)
    #expect(report.plan == "management key")
}

@Test func openRouterFreeTierKeyIsLabelled() async throws {
    let http = StubHTTPClient()
    http.responses[orKeyURL] = .init(status: 200, body: Data(Fixtures.openrouterKeyUncapped.utf8))
    let report = try await OpenRouterProvider(http: http)
        .fetchUsage(key, account: Account(provider: .openrouter, email: "scratch"))
    #expect(report.plan == "free tier")
    #expect(report.extra?.usedCredits == 0)
    #expect(report.extra?.monthlyLimit == nil)
}

// A management key that cannot read /credits has nothing to say about the balance. Rather than
// returning a report with the balance quietly absent — indistinguishable from an account genuinely
// holding $0.00 — the fetch fails, so the row reads `.failed` and the next refresh retries it.
@Test func openRouterManagementKeyFailingCreditsThrowsRatherThanDroppingTheBalance() async {
    let http = StubHTTPClient()
    http.responses[orKeyURL] = .init(status: 200, body: Data(Fixtures.openrouterManagementKey.utf8))
    http.responses[orCreditsURL] = .init(status: 500, body: Data(#"{"error":"upstream"}"#.utf8))
    await #expect(throws: APIKeyError.http(500)) {
        _ = try await OpenRouterProvider(http: http)
            .fetchUsage(key, account: Account(provider: .openrouter, email: "ops"))
    }
}

// Schema drift is the other way /credits stops answering, and `try?` swallowed it identically.
@Test func openRouterMalformedCreditsBodyThrows() async {
    let http = StubHTTPClient()
    http.responses[orKeyURL] = .init(status: 200, body: Data(Fixtures.openrouterManagementKey.utf8))
    http.responses[orCreditsURL] = .init(status: 200, body: Data(#"{"data":{"credits":"59.25"}}"#.utf8))
    await #expect(throws: (any Error).self) {
        _ = try await OpenRouterProvider(http: http)
            .fetchUsage(key, account: Account(provider: .openrouter, email: "ops"))
    }
}

// A key that reads /key but is refused by /credits is not a working management credential.
@Test func openRouterCreditsUnauthorizedIsAnInvalidKey() async {
    let http = StubHTTPClient()
    http.responses[orKeyURL] = .init(status: 200, body: Data(Fixtures.openrouterManagementKey.utf8))
    http.responses[orCreditsURL] = .init(status: 403, body: Data(#"{"error":{"message":"No auth"}}"#.utf8))
    await #expect(throws: APIKeyError.invalidKey) {
        _ = try await OpenRouterProvider(http: http)
            .fetchUsage(key, account: Account(provider: .openrouter, email: "ops"))
    }
}

@Test func openRouterBadKeyThrows() async {
    let http = StubHTTPClient()
    http.responses[orKeyURL] = .init(status: 401, body: Data(#"{"error":{"message":"No auth"}}"#.utf8))
    await #expect(throws: APIKeyError.invalidKey) {
        _ = try await OpenRouterProvider(http: http)
            .fetchUsage(key, account: Account(provider: .openrouter, email: "work"))
    }
}

// MARK: - Vercel AI Gateway

private let vercelCreditsURL = "https://ai-gateway.vercel.sh/v1/credits"

@Test func vercelReportsBalanceAndSpendToDate() async throws {
    let http = StubHTTPClient()
    http.responses[vercelCreditsURL] = .init(status: 200, body: Data(Fixtures.vercelCredits.utf8))
    let p = VercelAIGatewayProvider(http: http)
    let report = try await p.fetchUsage(key, account: Account(provider: .vercelAIGateway, email: "team"))
    #expect(report.balance.first?.total == Decimal(string: "95.50"))
    #expect(report.extra?.usedCredits == 4.50)
    #expect(report.extra?.label == "Spend · total")
    #expect(report.extra?.monthlyLimit == nil)   // budgets have no documented REST read
    #expect(report.unavailable.isEmpty)
}

@Test func vercelNeverTouchesTheMeteredReportEndpoint() async throws {
    // /v1/report is billed at $5 per 1,000 queries. A refresh loop must never reach for it.
    let http = StubHTTPClient()
    http.responses[vercelCreditsURL] = .init(status: 200, body: Data(Fixtures.vercelCredits.utf8))
    let p = VercelAIGatewayProvider(http: http)
    _ = try await p.fetchUsage(key, account: Account(provider: .vercelAIGateway, email: "team"))
    #expect(!http.seen.contains { $0.contains("/v1/report") })
}

@Test func vercelValidatesOnCreditsNotTheUnauthenticatedModelList() async {
    // /v1/models needs no auth and answers 200 to a garbage key, so it can validate nothing.
    let http = StubHTTPClient()
    http.responses["https://ai-gateway.vercel.sh/v1/models"] = .init(status: 200, body: Data(#"{"data":[]}"#.utf8))
    http.responses[vercelCreditsURL] = .init(status: 401, body: Data())
    await #expect(throws: APIKeyError.invalidKey) {
        try await VercelAIGatewayProvider(http: http).validateKey("nonsense")
    }
}

@Test func vercelValidateAcceptsAWorkingKey() async throws {
    let http = StubHTTPClient()
    http.responses[vercelCreditsURL] = .init(status: 200, body: Data(Fixtures.vercelCredits.utf8))
    try await VercelAIGatewayProvider(http: http).validateKey("good")
}

// MARK: - Wiring

@Test func everyProviderIDHasAProvider() {
    let all = ProviderRegistry.all(poolStore: InMemorySecretStore(), nativeStore: InMemorySecretStore(), http: OfflineHTTPClient())
    for id in ProviderID.allCases {
        #expect(all[id]?.id == id, "no provider registered for \(id.rawValue)")
    }
}

@Test func apiKeyProvidersAdvertiseNoOAuthAndNoSwitching() {
    for id: ProviderID in [.anthropicAPI, .openaiAPI, .openrouter, .vercelAIGateway] {
        let cap = ProviderCapability.of(id)
        #expect(!cap.supportsOAuth)
        #expect(!cap.supportsSwitch)
        #expect(ProviderRegistry.all(poolStore: InMemorySecretStore(), nativeStore: InMemorySecretStore(), http: OfflineHTTPClient())[id] is any APIKeyProvider)
    }
}

@Test func apiKeyCredentialSurvivesThePoolRoundTrip() throws {
    let pool = KeychainPool(store: InMemorySecretStore())
    let acc = Account(provider: .openrouter, email: "work")
    try pool.save(.apiKey("sk-or-v1-secret"), for: acc)
    #expect(pool.load(for: acc) == .apiKey("sk-or-v1-secret"))
    // The DeepSeek case keeps its own tag, so its stored items decode exactly as before.
    let ds = Account(provider: .deepseek, email: "ds")
    try pool.save(.deepseek(apiKey: "sk-ds"), for: ds)
    #expect(pool.load(for: ds) == .deepseek(apiKey: "sk-ds"))
}

@Test func poolKeysOfTheNewProvidersAreTheirPersistedRawValues() {
    // Raw values are written into config.json, the pool item name and the alert state; renaming one
    // orphans every stored credential under it.
    #expect(Account(provider: .anthropicAPI, email: "a").poolKey == "anthropic-api:a")
    #expect(Account(provider: .openaiAPI, email: "a").poolKey == "openai-api:a")
    #expect(Account(provider: .openrouter, email: "a").poolKey == "openrouter:a")
    #expect(Account(provider: .vercelAIGateway, email: "a").poolKey == "vercel-ai-gateway:a")
}

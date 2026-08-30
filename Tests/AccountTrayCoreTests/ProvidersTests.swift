import Testing
import Foundation
@testable import AccountTrayCore

@Test func claudeProviderBuildsReportFromStub() async throws {
    let http = StubHTTPClient()
    http.responses["https://api.anthropic.com/api/oauth/usage"] = .init(status: 200, body: Data(Fixtures.claudeUsage.utf8))
    http.responses["https://api.anthropic.com/api/oauth/profile"] = .init(status: 200, body: Data(Fixtures.claudeProfile.utf8))
    let p = ClaudeProvider(http: http)
    let acc = Account(provider: .claude, email: "a@x")
    let report = try await p.fetchUsage(.claude(ClaudeCred(accessToken: "t", scopes: [])), account: acc)
    #expect(report.plan == "Max")
    #expect(report.windows.contains { $0.label == "5h" })
}

@Test func deepseekProviderBuildsBalance() async throws {
    let http = StubHTTPClient()
    http.responses["https://api.deepseek.com/user/balance"] = .init(status: 200, body: Data(Fixtures.deepseekBalance.utf8))
    let p = DeepSeekProvider(http: http)
    let acc = Account(provider: .deepseek, email: "k")
    let report = try await p.fetchUsage(.deepseek(apiKey: "k"), account: acc)
    #expect(report.balance.first?.currency == "USD")
}

private let geminiCred = Credential.gemini(GeminiCred(
    accessToken: "t", refreshToken: "r", idToken: "i", expiryDate: 0, scope: "", tokenType: "Bearer"))

@Test func geminiProviderChainsLoadThenQuota() async throws {
    let http = StubHTTPClient()
    http.responses["https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist"] = .init(status: 200, body: Data(Fixtures.geminiLoad.utf8))
    http.responses["https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota"] = .init(status: 200, body: Data(Fixtures.geminiQuota.utf8))
    let p = GeminiProvider(http: http)
    let acc = Account(provider: .gemini, email: "a@x")
    let report = try await p.fetchUsage(geminiCred, account: acc)
    #expect(report.plan == "Free")
    #expect(report.buckets.count == 2)
    #expect(report.staticLimits.isEmpty)   // no gcpProject on the account → skipped
}

@Test func geminiProviderFetchesStaticLimitsWhenGcpProjectSet() async throws {
    let http = StubHTTPClient()
    http.responses["https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist"] = .init(status: 200, body: Data(Fixtures.geminiLoad.utf8))
    http.responses["https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota"] = .init(status: 200, body: Data(Fixtures.geminiQuota.utf8))
    let url = "https://serviceusage.googleapis.com/v1beta1/projects/proj-1" +
        "/services/generativelanguage.googleapis.com/consumerQuotaMetrics?view=FULL"
    http.responses[url] = .init(status: 200, body: Data(Fixtures.geminiServiceUsage.utf8))
    let p = GeminiProvider(http: http)
    let acc = Account(provider: .gemini, email: "a@x", gcpProject: "proj-1")
    let report = try await p.fetchUsage(geminiCred, account: acc)
    #expect(report.staticLimits.count == 1)
    #expect(report.staticLimits.first?.model == "gemini-1.5-pro")
    #expect(report.staticLimits.first?.rpm == 1000)
}

@Test func geminiProviderTolerates403OnStaticLimits() async throws {
    let http = StubHTTPClient()
    http.responses["https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist"] = .init(status: 200, body: Data(Fixtures.geminiLoad.utf8))
    http.responses["https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota"] = .init(status: 200, body: Data(Fixtures.geminiQuota.utf8))
    let url = "https://serviceusage.googleapis.com/v1beta1/projects/proj-1" +
        "/services/generativelanguage.googleapis.com/consumerQuotaMetrics?view=FULL"
    http.responses[url] = .init(status: 403, body: Data())
    let p = GeminiProvider(http: http)
    let acc = Account(provider: .gemini, email: "a@x", gcpProject: "proj-1")
    let report = try await p.fetchUsage(geminiCred, account: acc)
    #expect(report.staticLimits.isEmpty)
    #expect(report.buckets.count == 2)   // the primary report still succeeds
}

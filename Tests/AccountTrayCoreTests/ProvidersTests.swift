import Testing
import Foundation
@testable import AccountTrayCore

@Test func claudeProviderBuildsReportFromStub() async throws {
    let http = StubHTTPClient()
    http.responses["https://api.anthropic.com/api/oauth/usage"] = .init(status: 200, body: Data(Fixtures.claudeUsage.utf8))
    http.responses["https://api.anthropic.com/api/oauth/profile"] = .init(status: 200, body: Data(Fixtures.claudeProfile.utf8))
    let p = ClaudeProvider(http: http)
    let report = try await p.fetchUsage(.claude(ClaudeCred(accessToken: "t", scopes: [])))
    #expect(report.plan == "Max")
    #expect(report.windows.contains { $0.label == "5h" })
}

@Test func deepseekProviderBuildsBalance() async throws {
    let http = StubHTTPClient()
    http.responses["https://api.deepseek.com/user/balance"] = .init(status: 200, body: Data(Fixtures.deepseekBalance.utf8))
    let p = DeepSeekProvider(http: http)
    let report = try await p.fetchUsage(.deepseek(apiKey: "k"))
    #expect(report.balance.first?.currency == "USD")
}

@Test func geminiProviderChainsLoadThenQuota() async throws {
    let http = StubHTTPClient()
    http.responses["https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist"] = .init(status: 200, body: Data(Fixtures.geminiLoad.utf8))
    http.responses["https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota"] = .init(status: 200, body: Data(Fixtures.geminiQuota.utf8))
    let p = GeminiProvider(http: http)
    let report = try await p.fetchUsage(.gemini(GeminiCred(accessToken: "t", refreshToken: "r", idToken: "i", expiryDate: 0, scope: "", tokenType: "Bearer")))
    #expect(report.plan == "Free")
    #expect(report.buckets.count == 2)
}

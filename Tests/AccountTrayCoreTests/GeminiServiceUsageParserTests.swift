import Testing
import Foundation
@testable import AccountTrayCore

@Test func parsesServiceUsageStaticLimits() throws {
    let metrics = GeminiServiceUsageParser.parseMetrics(Data(Fixtures.geminiServiceUsage.utf8))
    let limits = GeminiServiceUsageParser.parseMetrics(metrics)
    #expect(limits.count == 1)   // the zero-limit disabled_requests bucket is dropped
    let pro = try #require(limits.first { $0.model == "gemini-1.5-pro" })
    #expect(pro.rpm == 1000)
    #expect(pro.rpd == 50000)
    #expect(pro.tpm == 4_000_000)
    #expect(pro.tpd == nil)   // no daily-token metric in the fixture
}

@Test func stringEffectiveLimitDecodesTolerantly() throws {
    let json = #"""
    {"metrics":[{"metric":"generativelanguage.googleapis.com/x_requests",
      "consumerQuotaLimits":[{"unit":"1/min/{project}","quotaBuckets":[
        {"effectiveLimit":"15","dimensions":{}}]}]}]}
    """#
    let metrics = GeminiServiceUsageParser.parseMetrics(Data(json.utf8))
    let limits = GeminiServiceUsageParser.parseMetrics(metrics)
    #expect(limits.first?.model == "project-wide")   // no `model` dimension → falls back
    #expect(limits.first?.rpm == 15)
}

@Test func unknownUnitsAreIgnored() throws {
    let json = #"""
    {"metrics":[{"metric":"generativelanguage.googleapis.com/weird",
      "consumerQuotaLimits":[{"unit":"1/{project}","quotaBuckets":[
        {"effectiveLimit":"9","dimensions":{"model":"m"}}]}]}]}
    """#
    let metrics = GeminiServiceUsageParser.parseMetrics(Data(json.utf8))
    #expect(GeminiServiceUsageParser.parseMetrics(metrics).isEmpty)
}

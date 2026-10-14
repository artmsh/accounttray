import Testing
import Foundation
@testable import AccountTrayCore

@Test func parsesTierAndProject() throws {
    let load = try GeminiQuotaParser.parseLoad(Data(Fixtures.geminiLoad.utf8))
    #expect(load.tier == "Free")            // mapped from free-tier
    #expect(load.project == "gen-lang-client-123")
}

/// Shape captured live from a Google AI Pro account (2026-10-14): the subscription is `paidTier`,
/// while `currentTier` still says free-tier.
@Test func paidTierWinsOverTheCodeAssistTier() throws {
    let json = #"{"currentTier":{"id":"free-tier","name":"Antigravity"},"paidTier":{"id":"g1-pro-tier","name":"Google AI Pro"},"cloudaicompanionProject":"aicode-consumers"}"#
    #expect(try GeminiQuotaParser.parseLoad(Data(json.utf8)).tier == "Pro")
    let ultra = #"{"currentTier":{"id":"free-tier"},"paidTier":{"id":"g1-ultra-tier","name":"Google AI Ultra"}}"#
    #expect(try GeminiQuotaParser.parseLoad(Data(ultra.utf8)).tier == "Ultra")
}

@Test func parsesQuotaBucketsDefensively() throws {
    let buckets = try GeminiQuotaParser.parseQuota(Data(Fixtures.geminiQuota.utf8))
    #expect(buckets.count == 2)
    let pro = buckets.first { $0.model == "gemini-3.1-pro-preview" }!
    #expect(pro.remainingFraction == 0.62)
    #expect(pro.resetsAt != nil)
}

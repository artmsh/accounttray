import Testing
import Foundation
@testable import AccountTrayCore

@Test func parsesTierAndProject() throws {
    let load = try GeminiQuotaParser.parseLoad(Data(Fixtures.geminiLoad.utf8))
    #expect(load.tier == "Free")            // mapped from free-tier
    #expect(load.project == "gen-lang-client-123")
}

@Test func parsesQuotaBucketsDefensively() throws {
    let buckets = try GeminiQuotaParser.parseQuota(Data(Fixtures.geminiQuota.utf8))
    #expect(buckets.count == 2)
    let pro = buckets.first { $0.model == "gemini-3.1-pro-preview" }!
    #expect(pro.remainingFraction == 0.62)
    #expect(pro.resetsAt != nil)
}

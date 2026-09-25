import Testing
import Foundation
@testable import AccountTrayCore

@Test func parsesPlanIdentityAndBilling() throws {
    let p = try ClaudeProfileParser.parse(Data(Fixtures.claudeProfile.utf8))
    #expect(p.email == "artm.ua@gmail.com")
    #expect(p.plan == "Max 5x")            // has_claude_max, refined by rate_limit_tier
    #expect(p.nextBilling != nil)          // computed from subscription_created_at day 27
    #expect(p.accountUUID == "acc-uuid")
}

@Test func planLabelCarriesTheMaxMultiplier() {
    #expect(ClaudeProfileParser.planLabel(hasMax: true, hasPro: false, tier: "default_claude_max_20x") == "Max 20x")
    #expect(ClaudeProfileParser.planLabel(hasMax: true, hasPro: false, tier: nil) == "Max")
    #expect(ClaudeProfileParser.planLabel(hasMax: true, hasPro: false, tier: "default_claude_ai") == "Max")
    #expect(ClaudeProfileParser.planLabel(hasMax: false, hasPro: false, tier: "default_claude_max_5x") == "Max 5x")
    #expect(ClaudeProfileParser.planLabel(hasMax: false, hasPro: true, tier: "default_claude_pro") == "Pro")
    #expect(ClaudeProfileParser.planLabel(hasMax: false, hasPro: false, tier: "enterprise_custom") == "enterprise_custom")
    #expect(ClaudeProfileParser.planLabel(hasMax: false, hasPro: false, tier: nil) == nil)
}

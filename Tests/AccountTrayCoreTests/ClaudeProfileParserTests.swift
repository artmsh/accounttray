import Testing
import Foundation
@testable import AccountTrayCore

@Test func parsesPlanIdentityAndBilling() throws {
    let p = try ClaudeProfileParser.parse(Data(Fixtures.claudeProfile.utf8))
    #expect(p.email == "artm.ua@gmail.com")
    #expect(p.plan == "Max")               // derived from has_claude_max
    #expect(p.nextBilling != nil)          // computed from subscription_created_at day 27
    #expect(p.accountUUID == "acc-uuid")
}

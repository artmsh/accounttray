import Testing
import Foundation
@testable import AccountTrayCore

@Test func parsesStringBalancesIntoDecimal() throws {
    let lines = try DeepSeekBalanceParser.parse(Data(Fixtures.deepseekBalance.utf8))
    #expect(lines.count == 1)
    #expect(lines[0].currency == "USD")
    #expect(lines[0].total == Decimal(string: "110.00"))
    #expect(lines[0].toppedUp == Decimal(string: "100.00"))
}

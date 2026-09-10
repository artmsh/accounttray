import Testing
import Foundation
@testable import AccountTrayCore

// MARK: - Anthropic cost report (cents-as-string)

@Test func anthropicCostReportSumsBucketsAndConvertsCentsToDollars() throws {
    let (amount, currency) = try AnthropicCostReportParser.totalSpend(Data(Fixtures.anthropicCostReport.utf8))
    // 123.78912 + 876.21088 + 1000.00 = 2000 cents. If this ever reads 2000, the ÷100 is gone and
    // the row is off by two orders of magnitude.
    #expect(amount == Decimal(string: "20.00"))
    #expect(currency == "USD")
}

@Test func anthropicCostReportWithNoSpendIsZeroNotAFailure() throws {
    let (amount, _) = try AnthropicCostReportParser.totalSpend(Data(#"{"data":[],"has_more":false}"#.utf8))
    #expect(amount == 0)
}

@Test func anthropicCostReportRejectsABodyThatIsNotAReport() {
    // An error body must not parse to "$0.00 spent" — that is a plausible-looking lie.
    #expect(throws: AnthropicCostReportParser.ParseError.self) {
        try AnthropicCostReportParser.totalSpend(Data(Fixtures.anthropicAdminRefused.utf8))
    }
}

// MARK: - OpenAI costs (dollars) and spend limit (cents)

@Test func openAICostsSumDollarsVerbatim() throws {
    let (amount, currency) = try OpenAICostParser.totalSpend(Data(Fixtures.openaiCosts.utf8))
    #expect(amount == Decimal(string: "12.40"))   // 0.06 + 12.34, already dollars
    #expect(currency == "USD")
}

@Test func openAISpendLimitConvertsCentsAndReadsEnforcement() throws {
    let limit = try OpenAICostParser.spendLimit(Data(Fixtures.openaiSpendLimit.utf8))
    // The schema says threshold_amount is CENTS: 10000 is $100.00, not $10,000.
    #expect(limit.amount == Decimal(string: "100.00"))
    #expect(limit.currency == "USD")
    #expect(limit.isEnforcing)

    let soft = try OpenAICostParser.spendLimit(Data(Fixtures.openaiSpendLimitNotEnforcing.utf8))
    #expect(!soft.isEnforcing)
}

@Test func openAICostsRejectANonReportBody() {
    #expect(throws: OpenAICostParser.ParseError.self) {
        try OpenAICostParser.totalSpend(Data(#"{"error":{"message":"nope"}}"#.utf8))
    }
}

// MARK: - OpenRouter

@Test func openRouterKeyReadsCapUsageAndKind() throws {
    let info = try OpenRouterKeyParser.parseKey(Data(Fixtures.openrouterKey.utf8))
    #expect(info.limit == 50)
    #expect(info.limitRemaining == 37.5)
    #expect(info.limitReset == "monthly")
    #expect(info.usageMonthly == 12.5)
    #expect(info.usage == 41.25)
    #expect(!info.isManagementKey)
    #expect(!info.isFreeTier)
}

@Test func openRouterUncappedKeyReportsNilCapNotZero() throws {
    // nil and 0 are opposite readings: nil is "no cap", 0 is "cap exhausted".
    let info = try OpenRouterKeyParser.parseKey(Data(Fixtures.openrouterKeyUncapped.utf8))
    #expect(info.limit == nil)
    #expect(info.limitRemaining == nil)
    #expect(info.isFreeTier)
}

@Test func openRouterCreditsAreBalanceMinusUsage() throws {
    let line = try OpenRouterKeyParser.parseCredits(Data(Fixtures.openrouterCredits.utf8))
    #expect(line.currency == "USD")
    #expect(line.total == Decimal(string: "59.25"))   // 100.5 purchased − 41.25 used
    #expect(line.toppedUp == Decimal(string: "100.5"))
    #expect(line.granted == 0)                        // not exposed; never inferred
}

@Test func openRouterRejectsAManagementRefusalBody() {
    #expect(throws: OpenRouterKeyParser.ParseError.self) {
        try OpenRouterKeyParser.parseCredits(Data(Fixtures.openrouterManagementRequired.utf8))
    }
}

// MARK: - Vercel AI Gateway

@Test func vercelCreditsParseDollarStrings() throws {
    let (balance, used) = try VercelCreditsParser.parse(Data(Fixtures.vercelCredits.utf8))
    #expect(balance.currency == "USD")
    #expect(balance.total == Decimal(string: "95.50"))
    #expect(used == Decimal(string: "4.50"))
    #expect(balance.granted == 0)
    #expect(balance.toppedUp == 0)
}

@Test func vercelCreditsRejectABodyWithNoBalance() {
    #expect(throws: VercelCreditsParser.ParseError.self) {
        try VercelCreditsParser.parse(Data(#"{"error":{"message":"Unauthorized"}}"#.utf8))
    }
}

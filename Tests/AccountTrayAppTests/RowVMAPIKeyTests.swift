import XCTest
import AccountTrayCore
@testable import AccountTray

/// The API-key row states, at the layer the requirement is actually phrased in: what one popover
/// row draws. Pure view-model construction — no disk, no network.
@MainActor
final class RowVMAPIKeyTests: XCTestCase {
    private func vm(_ provider: ProviderID, _ report: UsageReport) -> RowVM {
        RowVM(account: Account(provider: provider, email: "work"), result: .success(report))
    }

    func testPlainKeyThatCannotReportUsageIsNotAnErrorRow() {
        // A valid Anthropic key with no admin rights: an account in good standing that simply has
        // nothing to meter. `.failed` would read "unavailable — re-login", which is a lie and
        // sends the user to re-add a key that is perfectly fine.
        let r = vm(.anthropicAPI, UsageReport(unavailable: [UsageUnavailable(.usage, .requiresAdminKey)]))
        XCTAssertEqual(r.kind, .unavailable)
        XCTAssertEqual(r.notes, ["Usage needs an admin API key"])
        XCTAssertNil(r.extra)
        XCTAssertNil(r.credits)
    }

    func testAdminKeySpendRendersAsASpendRowWithoutTheOverageAlarm() {
        let r = vm(.anthropicAPI, UsageReport(extra: ExtraUsage(
            isEnabled: true, usedCredits: 20, monthlyLimit: nil, currency: "USD",
            label: "Spend · month")))
        XCTAssertEqual(r.kind, .spend)
        XCTAssertEqual(r.extra, "$20.00")
        XCTAssertNil(r.extraLimit)
        XCTAssertEqual(r.extraLabel, "Spend · month")
        XCTAssertFalse(r.extraIsOverage)
        XCTAssertFalse(r.extraSpending, "metered API spend must not raise the overage alarm glyph")
    }

    func testSpendAgainstAKeyCapKeepsBothFigures() {
        let r = vm(.openrouter, UsageReport(extra: ExtraUsage(
            isEnabled: true, usedCredits: 12.5, monthlyLimit: 50, currency: "USD",
            label: "Spend · month"),
            unavailable: [UsageUnavailable(.balance, .requiresManagementKey)]))
        XCTAssertEqual(r.kind, .spend)
        XCTAssertEqual(r.extra, "$12.50")
        XCTAssertEqual(r.extraLimit, "$50.00")
        // The note still travels — the expanded row says why there is no balance.
        XCTAssertEqual(r.notes, ["Balance needs a management key"])
    }

    func testUncappedKeyWithNothingSpentFallsThroughToItsNote() {
        // An uncapped key that has spent nothing: the collapsed line leads with the reason there is
        // no balance, which is the news on the key's first day — "$0.00" is not. The figure still
        // rides in the expanded panel, so the line is never blank.
        let r = vm(.openrouter, UsageReport(extra: ExtraUsage(
            isEnabled: true, usedCredits: 0, monthlyLimit: nil, currency: "USD",
            label: "Spend · month"),
            unavailable: [UsageUnavailable(.balance, .requiresManagementKey)]))
        XCTAssertEqual(r.extra, "$0.00")
        XCTAssertEqual(r.kind, .unavailable)
        XCTAssertEqual(r.notes, ["Balance needs a management key"])
    }

    func testAdminKeyThatHasSpentNothingYetIsStillASpendRow() {
        // The first of the month, every month: an admin key whose org has spent nothing and has no
        // enforced ceiling. `.balance` would draw "credits — · pay-as-you-go" — a credit balance
        // neither the Anthropic nor the OpenAI platform API has any endpoint for.
        let r = vm(.anthropicAPI, UsageReport(extra: ExtraUsage(
            isEnabled: true, usedCredits: 0, monthlyLimit: nil, currency: "USD",
            label: "Spend · month")))
        XCTAssertEqual(r.kind, .spend)
        XCTAssertEqual(r.extra, "$0.00")
        XCTAssertNil(r.credits)
        XCTAssertFalse(r.extraSpending)
    }

    func testGatewayBalanceRendersAsTheCreditsRow() {
        let r = vm(.vercelAIGateway, UsageReport(
            extra: ExtraUsage(isEnabled: true, usedCredits: 4.5, monthlyLimit: nil,
                              currency: "USD", label: "Spend · total"),
            balance: [BalanceLine(currency: "USD", total: Decimal(string: "95.50")!,
                                  granted: 0, toppedUp: 0)]))
        XCTAssertEqual(r.kind, .balance)      // the balance is the headline
        XCTAssertEqual(r.credits, "$95.50")
        XCTAssertEqual(r.extra, "$4.50")      // and the spend rides in the expanded footer
        XCTAssertEqual(r.extraLabel, "Spend · total")
        XCTAssertFalse(r.extraIsOverage)
    }

    func testEveryProviderIsListedSomewhereInTheUI() {
        // `ProviderInfo.displayOrder` is what both the popover's groups and the add-account picker
        // iterate. A provider missing from it saves fine and is then invisible in both.
        XCTAssertEqual(Set(ProviderInfo.displayOrder), Set(ProviderID.allCases))
        XCTAssertEqual(ProviderInfo.displayOrder.count, ProviderID.allCases.count)
    }

    func testClaudeOverageIsUnchanged() {
        // The regression guard for the shared `ExtraUsage`: Claude's line keeps its caption and
        // keeps raising the alarm.
        let r = vm(.claude, UsageReport(
            windows: [Window(label: "5h", usedPercent: 10, resetsAt: nil)],
            extra: ExtraUsage(isEnabled: true, usedCredits: 3.2, monthlyLimit: 50, currency: "USD")))
        XCTAssertEqual(r.kind, .windowed)
        XCTAssertEqual(r.extraLabel, "Extra")
        XCTAssertTrue(r.extraIsOverage)
        XCTAssertTrue(r.extraSpending)
    }
}

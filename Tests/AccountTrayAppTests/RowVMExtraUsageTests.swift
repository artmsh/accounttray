import XCTest
import AccountTrayCore
@testable import AccountTray

/// Pure view-model construction — no disk, no network. App-target tests inherit the real $HOME,
/// so a `RowVM` fed a literal `UsageReport` is the whole fixture.
@MainActor
final class RowVMExtraUsageTests: XCTestCase {
    private func vm(_ extra: ExtraUsage?) -> RowVM {
        let report = UsageReport(
            plan: "Max",
            windows: [Window(label: "5-hour", usedPercent: 12, resetsAt: nil)],
            extra: extra)
        return RowVM(account: Account(provider: .claude, email: "a@example.com"),
                     result: .success(report))
    }

    func testExtraUsageDisabledShowsNothing() {
        let r = vm(ExtraUsage(isEnabled: false, usedCredits: 3.2, monthlyLimit: 50, currency: "USD"))
        XCTAssertNil(r.extra)
        XCTAssertNil(r.extraLimit)
        XCTAssertFalse(r.extraSpending)
    }

    func testEnabledWithNothingSpentStillShowsTheLimit() {
        // The point of the issue: an account that has opted into extra usage carries a ceiling
        // worth reading before the first dollar is spent.
        let r = vm(ExtraUsage(isEnabled: true, usedCredits: 0, monthlyLimit: 50, currency: "USD"))
        XCTAssertEqual(r.extra, "$0.00")
        XCTAssertEqual(r.extraLimit, "$50.00")
        // Nothing spent yet: the row reads the ceiling, but the alert glyph stays off.
        XCTAssertFalse(r.extraSpending)
    }

    func testEnabledWithSpendAndLimitShowsBoth() {
        let r = vm(ExtraUsage(isEnabled: true, usedCredits: 3.2, monthlyLimit: 50, currency: "USD"))
        XCTAssertEqual(r.extra, "$3.20")
        XCTAssertEqual(r.extraLimit, "$50.00")
        XCTAssertTrue(r.extraSpending)
    }

    func testEnabledWithoutALimitFallsBackToSpendAlone() {
        let r = vm(ExtraUsage(isEnabled: true, usedCredits: 3.2, monthlyLimit: nil, currency: "USD"))
        XCTAssertEqual(r.extra, "$3.20")
        XCTAssertNil(r.extraLimit)
    }

    func testEnabledWithoutALimitAndNothingSpentShowsNothing() {
        // Pins the spend-only fallback: with no ceiling to report, "$0.00" on its own says nothing.
        let r = vm(ExtraUsage(isEnabled: true, usedCredits: 0, monthlyLimit: nil, currency: "USD"))
        XCTAssertNil(r.extra)
        XCTAssertNil(r.extraLimit)
    }

    func testMissingSpendAgainstALimitReadsAsZero() {
        let r = vm(ExtraUsage(isEnabled: true, usedCredits: nil, monthlyLimit: 50, currency: "USD"))
        XCTAssertEqual(r.extra, "$0.00")
        XCTAssertEqual(r.extraLimit, "$50.00")
        XCTAssertFalse(r.extraSpending)
    }

    func testNoExtraUsageReportedShowsNothing() {
        let r = vm(nil)
        XCTAssertNil(r.extra)
        XCTAssertNil(r.extraLimit)
    }
}

import XCTest
import AccountTrayCore
@testable import AccountTray

@MainActor
final class RowVMWindowTests: XCTestCase {
    private func vm(_ windows: [Window], now: Date = Date(timeIntervalSince1970: 1780000000)) -> RowVM {
        let report = UsageReport(plan: "Free", windows: windows)
        return RowVM(account: Account(provider: .codex, email: "user@example.com"),
                     result: .success(report), now: now)
    }

    func testSingleMonthlyWindowForFreePlan() {
        let now = Date(timeIntervalSince1970: 1780000000)
        let resetDate = now.addingTimeInterval(704 * 3600 + 33 * 60)
        let r = vm([Window(label: "30d", usedPercent: 100, resetsAt: resetDate)], now: now)

        XCTAssertEqual(r.kind, .windowed)
        XCTAssertEqual(r.windows.count, 1)
        XCTAssertEqual(r.windows[0].label, "1m")
        XCTAssertEqual(r.windows[0].title, "Monthly window")
        XCTAssertEqual(r.windows[0].usedPct, 100)
        XCTAssertEqual(r.windows[0].remaining, 0)
        XCTAssertEqual(r.primaryReset, "29d 8h")
        XCTAssertEqual(r.windows[0].resetText, "Resets \(Tray.shortDate(resetDate))")
        XCTAssertNil(r.weekRemaining)
    }

    func testFiveHourAndWeeklyWindows() {
        let now = Date(timeIntervalSince1970: 1780000000)
        let fiveReset = now.addingTimeInterval(2 * 3600 + 15 * 60)
        let weekReset = now.addingTimeInterval(4 * 86400)
        let r = vm([
            Window(label: "5h", usedPercent: 42, resetsAt: fiveReset),
            Window(label: "7d", usedPercent: 84, resetsAt: weekReset)
        ], now: now)

        XCTAssertEqual(r.kind, .windowed)
        XCTAssertEqual(r.windows.count, 2)
        XCTAssertEqual(r.windows[0].label, "5h")
        XCTAssertEqual(r.windows[0].title, "5-hour window")
        XCTAssertEqual(r.windows[0].usedPct, 42)
        XCTAssertEqual(r.windows[0].resetText, "Resets in 2h 15m")

        XCTAssertEqual(r.windows[1].label, "1w")
        XCTAssertEqual(r.windows[1].title, "Weekly window")
        XCTAssertEqual(r.windows[1].usedPct, 84)
        XCTAssertEqual(r.windows[1].resetText, "Resets \(Tray.shortDate(weekReset))")

        XCTAssertEqual(r.primaryReset, "2h 15m")
    }

    func testFiveHourAndMonthlyWindows() {
        let now = Date(timeIntervalSince1970: 1780000000)
        let fiveReset = now.addingTimeInterval(3 * 3600)
        let monthReset = now.addingTimeInterval(20 * 86400)
        let r = vm([
            Window(label: "5h", usedPercent: 20, resetsAt: fiveReset),
            Window(label: "30d", usedPercent: 50, resetsAt: monthReset)
        ], now: now)

        XCTAssertEqual(r.kind, .windowed)
        XCTAssertEqual(r.windows.count, 2)
        XCTAssertEqual(r.windows[0].label, "5h")
        XCTAssertEqual(r.windows[0].title, "5-hour window")
        XCTAssertEqual(r.windows[1].label, "1m")
        XCTAssertEqual(r.windows[1].title, "Monthly window")
        XCTAssertEqual(r.primaryReset, "3h 00m")
    }

    /// Claude reports three weekly windows; the detail panel lists all of them, so each needs a
    /// title of its own. The labels are the ones `ClaudeUsageParser` produces.
    func testClaudeWeeklyWindowsHaveDistinctTitles() {
        let now = Date(timeIntervalSince1970: 1780000000)
        let reset = now.addingTimeInterval(3 * 86400)
        let report = UsageReport(plan: "Max", windows: [
            Window(label: "5h", usedPercent: 10, resetsAt: now.addingTimeInterval(3600)),
            Window(label: "7d", usedPercent: 20, resetsAt: reset),
            Window(label: "7d Sonnet", usedPercent: 4, resetsAt: reset),
            Window(label: "7d Opus", usedPercent: 1, resetsAt: reset),
        ])
        let r = RowVM(account: Account(provider: .claude, email: "user@example.com"),
                      result: .success(report), now: now)

        XCTAssertEqual(r.windows.map(\.title),
                       ["5-hour window", "Weekly window", "Weekly · Sonnet", "Weekly · Opus"])
        XCTAssertEqual(r.windows.map(\.label), ["5h", "1w", "1w", "1w"])
        XCTAssertEqual(r.windows[2].resetText, "Resets \(Tray.shortDate(reset))")
    }

    func testCountdownSwitchesToDaysPastADay() {
        let now = Date(timeIntervalSince1970: 1780000000)
        XCTAssertEqual(Tray.countdown(to: now.addingTimeInterval(23 * 3600 + 59 * 60), now: now), "23h 59m")
        XCTAssertEqual(Tray.countdown(to: now.addingTimeInterval(86400), now: now), "1d 0h")
        XCTAssertEqual(Tray.countdown(to: now.addingTimeInterval(704 * 3600 + 33 * 60), now: now), "29d 8h")
    }

    func testSingleFiveHourWindow() {
        let now = Date(timeIntervalSince1970: 1780000000)
        let fiveReset = now.addingTimeInterval(1 * 3600 + 45 * 60)
        let r = vm([Window(label: "5h", usedPercent: 10, resetsAt: fiveReset)], now: now)

        XCTAssertEqual(r.kind, .windowed)
        XCTAssertEqual(r.windows.count, 1)
        XCTAssertEqual(r.windows[0].label, "5h")
        XCTAssertEqual(r.windows[0].title, "5-hour window")
        XCTAssertEqual(r.primaryReset, "1h 45m")
        XCTAssertNil(r.weekRemaining)
    }

    func testClockWaitsForLatestPlanWideBlocker() {
        let now = Date(timeIntervalSince1970: 1780000000)
        let short = Window(label: "5h", usedPercent: 0, resetsAt: now.addingTimeInterval(3600))
        let week = Window(label: "7d", usedPercent: 100, resetsAt: now.addingTimeInterval(4 * 86400))
        let month = Window(label: "30d", usedPercent: 100, resetsAt: now.addingTimeInterval(20 * 86400))
        XCTAssertEqual(vm([short, week], now: now).primaryReset, "4d 0h")
        let all = vm([short, week, month], now: now)
        XCTAssertEqual(all.primaryReset, "20d 0h")
        XCTAssertEqual(all.primaryResetHelp, "Monthly window resets in 20d 0h")
        XCTAssertEqual(vm([week, month, short], now: now).primaryReset, all.primaryReset)
    }

    func testUnknownBlockingResetDoesNotImplyEarlierRecovery() {
        let now = Date(timeIntervalSince1970: 1780000000)
        let r = vm([
            Window(label: "5h", usedPercent: 100, resetsAt: now.addingTimeInterval(3600)),
            Window(label: "7d", usedPercent: 100, resetsAt: nil)
        ], now: now)
        XCTAssertNil(r.primaryReset)
        XCTAssertNil(r.primaryResetHelp)
    }

    func testModelOnlyBlockerDoesNotReplacePlanClock() {
        let now = Date(timeIntervalSince1970: 1780000000)
        let r = vm([
            Window(label: "5h", usedPercent: 0, resetsAt: now.addingTimeInterval(3600)),
            Window(label: "7d Opus", usedPercent: 100, resetsAt: now.addingTimeInterval(4 * 86400))
        ], now: now)
        XCTAssertEqual(r.primaryReset, "1h 00m")
        XCTAssertEqual(r.primaryResetHelp, "5-hour window resets in 1h 00m")
    }
}

@MainActor
final class RowVMResetCreditsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1780000000)
    private func vm(_ credits: ResetCredits?) -> RowVM {
        let report = UsageReport(plan: "Plus",
                                 windows: [Window(label: "5h", usedPercent: 10, resetsAt: nil)],
                                 resetCredits: credits)
        return RowVM(account: Account(provider: .codex, email: "user@example.com"),
                     result: .success(report), now: now)
    }

    func testCountAndSoonestExpiry() {
        let expiry = now.addingTimeInterval(19 * 86400)
        let r = vm(ResetCredits(count: 2, nextExpiry: expiry))
        XCTAssertEqual(r.resetCreditCount, 2)
        XCTAssertEqual(r.resetCreditText, "2 · next expires \(Tray.monthDay(expiry))")
    }

    func testCountWithoutExpiry() {
        let r = vm(ResetCredits(count: 1, nextExpiry: nil))
        XCTAssertEqual(r.resetCreditCount, 1)
        XCTAssertEqual(r.resetCreditText, "1")
    }

    func testHiddenWhenZeroOrMissing() {
        for r in [vm(ResetCredits(count: 0, nextExpiry: nil)), vm(nil)] {
            XCTAssertNil(r.resetCreditCount)
            XCTAssertNil(r.resetCreditText)
        }
    }

    func testMonthDayFormat() throws {
        var c = Calendar(identifier: .gregorian); c.timeZone = .current
        let d = try XCTUnwrap(c.date(from: DateComponents(year: 2026, month: 10, day: 3, hour: 12)))
        XCTAssertEqual(Tray.monthDay(d), "Oct 3")
    }
}

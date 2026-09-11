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
        XCTAssertEqual(r.primaryReset, "704h 33m")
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
}

import XCTest
@testable import AccountTrayCore

final class GlanceFormatTests: XCTestCase {
    func testUnderPaceShowsPositiveHeadroom() {
        // a fifth of the window gone, 15% spent -> 5 points of headroom
        XCTAssertEqual(GlanceFormat.text(spentPercent: 15, elapsedFraction: 0.2), "15%[+5]")
    }

    func testOverPaceShowsNegativeHeadroom() {
        XCTAssertEqual(GlanceFormat.text(spentPercent: 40, elapsedFraction: 0.2), "40%[-20]")
    }

    func testOnPaceShowsZero() {
        XCTAssertEqual(GlanceFormat.text(spentPercent: 20, elapsedFraction: 0.2), "20%[+0]")
    }

    func testNoPaceDropsBracket() {
        XCTAssertEqual(GlanceFormat.text(spentPercent: 87, elapsedFraction: nil), "87%")
    }

    func testSpentIsClamped() {
        XCTAssertEqual(GlanceFormat.text(spentPercent: 140, elapsedFraction: nil), "100%")
        XCTAssertEqual(GlanceFormat.text(spentPercent: -5, elapsedFraction: nil), "0%")
    }

    // MARK: - Menu-bar gauge segments

    func testUnderPaceSplitsSpentHeadroomAndUnreached() {
        let s = GlanceFormat.segments(spentPercent: 2, elapsedFraction: 0.21)
        XCTAssertEqual(s.lead, 0.02, accuracy: 1e-9)
        XCTAssertEqual(s.gap, 0.19, accuracy: 1e-9)
        XCTAssertEqual(s.tail, 0.79, accuracy: 1e-9)
        XCTAssertFalse(s.aheadOfPace)
    }

    func testOverPaceKeepsEverySegmentNonNegative() {
        // The direction a signed `elapsed - spent` bar would break on.
        let s = GlanceFormat.segments(spentPercent: 50, elapsedFraction: 0.21)
        XCTAssertEqual(s.lead, 0.21, accuracy: 1e-9)
        XCTAssertEqual(s.gap, 0.29, accuracy: 1e-9)
        XCTAssertEqual(s.tail, 0.50, accuracy: 1e-9)
        XCTAssertTrue(s.aheadOfPace)
    }

    func testSegmentsAlwaysFillTheBar() {
        for spent in stride(from: -20.0, through: 130.0, by: 7) {
            for elapsed in [nil, -0.2, 0, 0.33, 1, 1.4] as [Double?] {
                let s = GlanceFormat.segments(spentPercent: spent, elapsedFraction: elapsed)
                XCTAssertGreaterThanOrEqual(min(s.lead, s.gap, s.tail), 0, "\(spent)/\(elapsed as Any)")
                XCTAssertEqual(s.lead + s.gap + s.tail, 1, accuracy: 1e-9, "\(spent)/\(elapsed as Any)")
            }
        }
    }

    func testNoPaceMarkLeavesNoGap() {
        let s = GlanceFormat.segments(spentPercent: 87, elapsedFraction: nil)
        XCTAssertEqual(s.lead, 0.87, accuracy: 1e-9)
        XCTAssertEqual(s.gap, 0)
        XCTAssertEqual(s.tail, 0.13, accuracy: 1e-9)
    }

    func testExhaustedQuotaLeavesNothingUnreached() {
        let s = GlanceFormat.segments(spentPercent: 100, elapsedFraction: 0.4)
        XCTAssertEqual(s.tail, 0)
        XCTAssertEqual(s.gap, 0.6, accuracy: 1e-9)
        XCTAssertTrue(s.aheadOfPace)
    }

    func testElapsedFractionFromReset() {
        let now = Date()
        let e = GlanceFormat.elapsedFraction(resetsAt: now.addingTimeInterval(4 * 3600),
                                             windowSeconds: 5 * 3600, now: now)
        XCTAssertEqual(try XCTUnwrap(e), 0.2, accuracy: 0.001)
    }

    func testElapsedFractionClampsPastReset() {
        let now = Date()
        XCTAssertEqual(try XCTUnwrap(GlanceFormat.elapsedFraction(resetsAt: now.addingTimeInterval(-60),
                                                                  windowSeconds: 5 * 3600, now: now)), 1)
        XCTAssertEqual(try XCTUnwrap(GlanceFormat.elapsedFraction(resetsAt: now.addingTimeInterval(9 * 3600),
                                                                  windowSeconds: 5 * 3600, now: now)), 0)
    }

    func testElapsedFractionNeedsResetTime() {
        XCTAssertNil(GlanceFormat.elapsedFraction(resetsAt: nil, windowSeconds: 5 * 3600))
    }

    func testWindowSecondsFromLabel() {
        XCTAssertEqual(GlanceFormat.windowSeconds(forLabel: "5h"), 5 * 3600)
        XCTAssertEqual(GlanceFormat.windowSeconds(forLabel: "5-hour"), 5 * 3600)
        XCTAssertEqual(GlanceFormat.windowSeconds(forLabel: "1w"), 7 * 24 * 3600)
        XCTAssertEqual(GlanceFormat.windowSeconds(forLabel: "weekly"), 7 * 24 * 3600)
        XCTAssertEqual(GlanceFormat.windowSeconds(forLabel: "30d"), 30 * 24 * 3600)
        XCTAssertEqual(GlanceFormat.windowSeconds(forLabel: "1m"), 30 * 24 * 3600)
        XCTAssertEqual(GlanceFormat.windowSeconds(forLabel: "monthly"), 30 * 24 * 3600)
        XCTAssertEqual(GlanceFormat.windowSeconds(forLabel: "session"), GlanceFormat.defaultWindowSeconds)
    }

    /// "1d" used to fall through to the first-number rule and come back as one *hour*.
    func testDailyLabelIsADayNotAnHour() {
        XCTAssertEqual(GlanceFormat.windowSeconds(forLabel: "1d"), 24 * 3600)
        XCTAssertEqual(GlanceFormat.windowSeconds(forLabel: "daily"), 24 * 3600)
        XCTAssertEqual(GlanceFormat.windowSeconds(forLabel: "7d Sonnet"), 7 * 24 * 3600)
    }

    // MARK: - Glance reading (which window the menu bar speaks for)

    private let now = Date(timeIntervalSince1970: 1_780_000_000)

    /// A Free ChatGPT plan reports one monthly window and nothing else. The glance has to draw it,
    /// and pace it against thirty days — not against the five hours a missing 5h window implies.
    func testMonthlyOnlyFreeAccountGlancesAtTheMonthlyWindow() throws {
        let reset = now.addingTimeInterval(15 * 86400)   // half the month gone
        let r = try XCTUnwrap(GlanceFormat.reading(
            windows: [Window(label: "30d", usedPercent: 100, resetsAt: reset)], now: now))
        XCTAssertEqual(r.window.label, "30d")
        XCTAssertEqual(r.label, "1m")
        XCTAssertEqual(r.spentPercent, 100)
        XCTAssertEqual(r.segments, GlanceFormat.segments(spentPercent: 100, elapsedFraction: 0.5))
        XCTAssertEqual(r.text, "100%[-50]")
    }

    // MARK: - Binding window

    private func w(_ label: String, _ used: Double, resetIn: TimeInterval? = nil) -> Window {
        Window(label: label, usedPercent: used, resetsAt: resetIn.map { now.addingTimeInterval($0) })
    }

    private func assertExhausted(_ r: GlanceFormat.Reading?, label: String,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let r = try XCTUnwrap(r, file: file, line: line)
        XCTAssertEqual(r.label, label, file: file, line: line)
        XCTAssertEqual(r.spentPercent, 100, file: file, line: line)
        XCTAssertEqual(r.segments.tail, 0, "an exhausted window leaves nothing unreached", file: file, line: line)
        XCTAssertTrue(r.text.hasPrefix("100%"), file: file, line: line)
    }

    /// An idle 5h window beside an exhausted weekly one is an account that cannot serve; the gauge
    /// used to draw the empty 5h bar and read as free.
    func testClaudeExhaustedWeekBeatsIdleFiveHours() throws {
        try assertExhausted(GlanceFormat.reading(
            windows: [w("5h", 0, resetIn: 4 * 3600), w("7d", 100, resetIn: 2 * 86400),
                      w("7d Sonnet", 3, resetIn: 2 * 86400)], now: now), label: "1w")
    }

    func testCodexExhaustedWeekBeatsFiveHours() throws {
        try assertExhausted(GlanceFormat.reading(
            windows: [w("5h", 10, resetIn: 3600), w("7d", 100, resetIn: 86400)], now: now), label: "1w")
    }

    func testFreePlanExhaustedMonthBeatsFiveHours() throws {
        try assertExhausted(GlanceFormat.reading(
            windows: [w("5h", 20, resetIn: 3600), w("30d", 100, resetIn: 20 * 86400)], now: now), label: "1m")
    }

    /// Model-scoped windows only limit that model; the account still serves the others.
    func testExhaustedModelScopedWindowDoesNotBlock() throws {
        let r = try XCTUnwrap(GlanceFormat.reading(
            windows: [w("5h", 30, resetIn: 3600), w("7d", 10, resetIn: 86400),
                      w("7d Opus", 100, resetIn: 86400)], now: now))
        XCTAssertEqual(r.label, "5h")
        XCTAssertEqual(r.spentPercent, 30)
    }

    func testNothingExhaustedShowsTheMostUsedWindow() throws {
        let r = try XCTUnwrap(GlanceFormat.reading(
            windows: [w("5h", 20, resetIn: 3600), w("7d", 45, resetIn: 3.5 * 86400)], now: now))
        XCTAssertEqual(r.label, "1w")
        XCTAssertEqual(r.spentPercent, 45)
        // Paced against the week, not five hours: half the week is gone.
        XCTAssertEqual(r.segments, GlanceFormat.segments(spentPercent: 45, elapsedFraction: 0.5))
        XCTAssertEqual(r.text, "45%[+5]")
    }

    func testEqualUseTiesToTheShorterWindow() throws {
        let r = try XCTUnwrap(GlanceFormat.reading(
            windows: [w("7d", 40, resetIn: 86400), w("5h", 40, resetIn: 3600)], now: now))
        XCTAssertEqual(r.label, "5h")
    }

    /// Codex says the account is blocked even though no window reads 100 % — believe it.
    func testLimitReachedFillsTheGaugeOnTheMostUsedWindow() throws {
        try assertExhausted(GlanceFormat.reading(
            windows: [w("5h", 30, resetIn: 3600), w("7d", 60, resetIn: 86400)],
            limitReached: true, now: now), label: "1w")
    }

    /// Two exhausted windows: the account is blocked until the later one resets, so that one binds.
    func testOfTwoExhaustedWindowsTheLaterResetBinds() throws {
        try assertExhausted(GlanceFormat.reading(
            windows: [w("5h", 100, resetIn: 2 * 3600), w("7d", 100, resetIn: 3 * 86400)], now: now),
            label: "1w")
    }

    func testOnlyModelScopedWindowsStillGiveAReading() throws {
        let r = try XCTUnwrap(GlanceFormat.reading(windows: [w("7d Opus", 70, resetIn: 86400)], now: now))
        XCTAssertEqual(r.label, "1w")
        XCTAssertEqual(r.spentPercent, 70)
    }

    func testNoWindowsNoReading() {
        XCTAssertNil(GlanceFormat.reading(windows: [], now: now))
    }

    func testReadingWithoutResetDropsThePace() throws {
        let r = try XCTUnwrap(GlanceFormat.reading(
            windows: [Window(label: "5h", usedPercent: 12, resetsAt: nil)], now: now))
        XCTAssertEqual(r.text, "12%")
        XCTAssertEqual(r.segments.gap, 0)
    }
}

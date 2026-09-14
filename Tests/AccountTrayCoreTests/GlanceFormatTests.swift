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

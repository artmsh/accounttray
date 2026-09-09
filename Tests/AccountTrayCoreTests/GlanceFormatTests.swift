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
        XCTAssertEqual(GlanceFormat.windowSeconds(forLabel: "session"), GlanceFormat.defaultWindowSeconds)
    }
}

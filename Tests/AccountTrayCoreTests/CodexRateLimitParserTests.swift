import Testing
import Foundation
@testable import AccountTrayCore

@Test func extractsRateLimitsFromLogBody() {
    let frag = CodexRateLimitParser.extractRateLimits(from: Fixtures.codexLogBody)
    #expect(frag != nil)
}

@Test func parsesPrimarySecondaryWindows() throws {
    let windows = try CodexRateLimitParser.parse(Data(Fixtures.codexRateLimits.utf8))
    #expect(windows.count == 2)
    let five = windows.first { $0.label == "5h" }!
    #expect(five.usedPercent == 18)            // integer percent tolerated
    #expect(Int(five.resetsAt!.timeIntervalSince1970) == 1781437426) // reset_at
    let seven = windows.first { $0.label == "7d" }!
    #expect(seven.usedPercent == 77)
}

@Test func parsesLiveUsageResponse() throws {
    let windows = try CodexRateLimitParser.parseUsageResponse(Data(Fixtures.codexUsageResponse.utf8))
    #expect(windows.count == 2)
    let five = windows.first { $0.label == "5h" }!
    #expect(five.usedPercent == 42)
    #expect(Int(five.resetsAt!.timeIntervalSince1970) == 1781437426)
    let seven = windows.first { $0.label == "7d" }!
    #expect(seven.usedPercent == 84)
}

@Test func liveUsageCarriesLimitReached() throws {
    #expect(try !CodexRateLimitParser.snapshot(fromUsage: Data(Fixtures.codexUsageResponse.utf8)).limitReached)
    let reached = #"""
    {"rate_limit":{"allowed":false,"limit_reached":true,
     "primary_window":{"used_percent":40,"limit_window_seconds":18000,"reset_at":1781437426}}}
    """#
    let s = try CodexRateLimitParser.snapshot(fromUsage: Data(reached.utf8))
    #expect(s.limitReached)
    #expect(s.windows.count == 1)
    // `allowed: false` alone says the same thing.
    let disallowed = #"{"rate_limit":{"allowed":false,"primary_window":{"used_percent":40}}}"#
    #expect(try CodexRateLimitParser.snapshot(fromUsage: Data(disallowed.utf8)).limitReached)
}

@Test func logSnapshotCarriesLimitReached() throws {
    #expect(try !CodexRateLimitParser.snapshot(fromLog: Data(Fixtures.codexRateLimits.utf8)).limitReached)
    // The current shape has no such field: absent is not reached.
    #expect(try !CodexRateLimitParser.snapshot(fromLog: Data(Fixtures.codexRateLimitsCurrent.utf8)).limitReached)
    let reached = #"{"allowed":true,"limit_reached":true,"primary":{"used_percent":88,"window_minutes":300}}"#
    #expect(try CodexRateLimitParser.snapshot(fromLog: Data(reached.utf8)).limitReached)
}

@Test func liveUsageResponseMissingRateLimitYieldsNoWindows() throws {
    let windows = try CodexRateLimitParser.parseUsageResponse(Data(#"{"plan_type":"free"}"#.utf8))
    #expect(windows.isEmpty)
}

@Test func parsesMonthlyWindowForFreePlanLiveUsage() throws {
    let json = #"""
    {"plan_type":"free","rate_limit":{"allowed":true,"limit_reached":false,
     "primary_window":{"used_percent":100,"limit_window_seconds":2592000,"reset_after_seconds":2536380,"reset_at":1784000000}}}
    """#
    let windows = try CodexRateLimitParser.parseUsageResponse(Data(json.utf8))
    #expect(windows.count == 1)
    let month = windows[0]
    #expect(month.label == "30d")
    #expect(month.usedPercent == 100)
    #expect(Int(month.resetsAt!.timeIntervalSince1970) == 1784000000)
}

@Test func parsesMonthlyWindowFromLogBody() throws {
    let json = #"""
    {"allowed":true,"limit_reached":false,
     "primary":{"used_percent":100,"window_minutes":43200,"reset_after_seconds":2536380,"reset_at":1784000000}}
    """#
    let windows = try CodexRateLimitParser.parse(Data(json.utf8))
    #expect(windows.count == 1)
    let month = windows[0]
    #expect(month.label == "30d")
    #expect(month.usedPercent == 100)
}

/// Current rollouts spell the reset instant `resets_at`; only the older log rows say `reset_at`.
@Test func parsesCurrentShapeLogSnapshotWithResetsAt() throws {
    let windows = try CodexRateLimitParser.parse(Data(Fixtures.codexRateLimitsCurrent.utf8))
    #expect(windows.count == 2)
    let five = try #require(windows.first { $0.label == "5h" })
    #expect(five.usedPercent == 12)
    #expect(Int(try #require(five.resetsAt).timeIntervalSince1970) == 1781437426)
    let seven = try #require(windows.first { $0.label == "7d" })
    #expect(Int(try #require(seven.resetsAt).timeIntervalSince1970) == 1781889292)
}

@Test func currentShapeSnapshotInsideALogBodyIsFound() throws {
    let body = #"{"event":"token_count","rate_limits":\#(Fixtures.codexRateLimitsCurrent)}"#
    let frag = try #require(CodexRateLimitParser.extractRateLimits(from: body))
    #expect(try CodexRateLimitParser.parse(frag).count == 2)
}

@Test func liveUsageAcceptsResetsAtToo() throws {
    let json = #"""
    {"rate_limit":{"primary_window":{"used_percent":5,"limit_window_seconds":18000,"resets_at":1781437426}}}
    """#
    let w = try #require(try CodexRateLimitParser.parseUsageResponse(Data(json.utf8)).first)
    #expect(Int(try #require(w.resetsAt).timeIntervalSince1970) == 1781437426)
}

/// `reset_after_seconds` is time *remaining*, not the window's length: a monthly window with ten
/// days left used to be labelled 7d. With no length on the wire the slot's default label stands.
@Test func windowLabelIgnoresTimeRemaining() {
    #expect(CodexRateLimitParser.windowLabel(from: ["reset_after_seconds": 864_000], defaultLabel: "5h") == "5h")
    #expect(CodexRateLimitParser.windowLabel(from: ["reset_after_seconds": 2_000_000], defaultLabel: "7d") == "7d")
}

@Test func primaryWindowWithoutLengthKeepsItsDefaultLabel() throws {
    let json = #"""
    {"rate_limit":{"primary_window":{"used_percent":40,"reset_after_seconds":864000,"reset_at":1784000000}}}
    """#
    let w = try #require(try CodexRateLimitParser.parseUsageResponse(Data(json.utf8)).first)
    #expect(w.label == "5h")
}

@Test func parsesBothFiveHourAndMonthlyWindows() throws {
    let json = #"""
    {"plan_type":"free","rate_limit":{"allowed":true,"limit_reached":false,
     "primary_window":{"used_percent":50,"limit_window_seconds":18000,"reset_after_seconds":9000,"reset_at":1781437426},
     "secondary_window":{"used_percent":10,"limit_window_seconds":2592000,"reset_after_seconds":2500000,"reset_at":1784000000}}}
    """#
    let windows = try CodexRateLimitParser.parseUsageResponse(Data(json.utf8))
    #expect(windows.count == 2)
    #expect(windows[0].label == "5h")
    #expect(windows[1].label == "30d")
}

// MARK: - Banked usage-limit resets

@Test func liveUsageReadsBankedResetCount() throws {
    let s = try CodexRateLimitParser.snapshot(fromUsage: Data(Fixtures.codexUsageWithResetCredits.utf8))
    #expect(s.resetCredits == ResetCredits(count: 2, nextExpiry: nil))
    #expect(s.windows.count == 2)
}

@Test func zeroBankedResetsIsStillAReading() throws {
    let json = #"{"rate_limit":{"primary_window":{"used_percent":1}},"rate_limit_reset_credits":{"available_count":0}}"#
    #expect(try CodexRateLimitParser.snapshot(fromUsage: Data(json.utf8)).resetCredits == ResetCredits(count: 0, nextExpiry: nil))
}

@Test func missingBankedResetsIsNil() throws {
    #expect(try CodexRateLimitParser.snapshot(fromUsage: Data(Fixtures.codexUsageResponse.utf8)).resetCredits == nil)
    // A purchased-credit balance is a different thing and must not be read as resets.
    let json = #"{"rate_limit":{},"credits":{"has_credits":true,"unlimited":false,"balance":"5"},"rate_limit_reset_credits":null}"#
    #expect(try CodexRateLimitParser.snapshot(fromUsage: Data(json.utf8)).resetCredits == nil)
}

/// The count survives a body with no `rate_limit` at all — they are independent sections.
@Test func bankedResetsWithoutRateLimit() throws {
    let json = #"{"plan_type":"plus","rate_limit_reset_credits":{"available_count":1}}"#
    let s = try CodexRateLimitParser.snapshot(fromUsage: Data(json.utf8))
    #expect(s.windows.isEmpty)
    #expect(s.resetCredits?.count == 1)
}

@Test func resetCreditDetailsGiveTheSoonestAvailableExpiry() throws {
    let d = try CodexRateLimitParser.resetCreditDetails(Data(Fixtures.codexResetCreditsDetails.utf8))
    #expect(d.count == 2)
    // rc_2 expires sooner but is consumed; rc_4 has no expiry.
    #expect(d.nextExpiry == DateParse.iso("2026-10-03T10:00:00Z"))
}

@Test func resetCreditDetailsWithNothingAvailable() throws {
    let json = #"{"available_count":0,"credits":[{"id":"x","status":"consumed","expires_at":"2026-10-03T10:00:00Z"}]}"#
    let d = try CodexRateLimitParser.resetCreditDetails(Data(json.utf8))
    #expect(d.count == 0)
    #expect(d.nextExpiry == nil)
}


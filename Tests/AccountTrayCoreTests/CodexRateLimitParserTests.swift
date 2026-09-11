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


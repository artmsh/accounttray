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

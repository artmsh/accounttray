import Testing
import Foundation
@testable import AccountTrayCore

@Test func parsesFractionalOffsetTimestamp() {
    // Claude /usage resets_at form (6-digit fractional + offset).
    // 2026-06-14T19:49:59+00:00 == 1781466599 UTC (fractional part truncates to the second).
    let d = DateParse.iso("2026-06-14T19:49:59.642023+00:00")
    #expect(d != nil)
    #expect(Int(d!.timeIntervalSince1970) == 1_781_466_599)
}

@Test func parsesPlainZuluTimestamp() {
    let d = DateParse.iso("2026-06-14T19:49:59Z")
    #expect(d != nil)
}

@Test func returnsNilForJunk() {
    #expect(DateParse.iso("nope") == nil)
}

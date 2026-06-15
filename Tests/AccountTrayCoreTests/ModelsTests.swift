import Testing
import Foundation
@testable import AccountTrayCore

@Test func usageReportDefaultsAreEmpty() {
    let r = UsageReport()
    #expect(r.plan == nil)
    #expect(r.windows.isEmpty)
    #expect(r.buckets.isEmpty)
    #expect(r.balance.isEmpty)
}

@Test func accountRoundTripsCodable() throws {
    let a = Account(provider: .gemini, email: "a@b.com", label: "x", gcpProject: nil, baseURL: nil)
    let data = try JSONEncoder().encode(a)
    let back = try JSONDecoder().decode(Account.self, from: data)
    #expect(back == a)
    #expect(back.provider == .gemini)
}

@Test func windowEquatable() {
    let d = Date(timeIntervalSince1970: 1_781_437_426)
    #expect(Window(label: "5h", usedPercent: 18, resetsAt: d) == Window(label: "5h", usedPercent: 18, resetsAt: d))
}

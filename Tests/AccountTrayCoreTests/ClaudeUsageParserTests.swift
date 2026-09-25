import Testing
import Foundation
@testable import AccountTrayCore

@Test func parsesClaudeWindowsAndExtra() throws {
    let (windows, extra) = try ClaudeUsageParser.parse(Data(Fixtures.claudeUsage.utf8))
    // Known windows mapped; null/unknown keys ignored.
    let labels = windows.map(\.label)
    #expect(labels.contains("5h"))
    #expect(labels.contains("7d"))
    #expect(labels.contains("7d Sonnet"))
    #expect(!labels.contains("7d Opus")) // null -> skipped
    let five = windows.first { $0.label == "5h" }!
    #expect(five.usedPercent == 37.0)
    #expect(five.resetsAt != nil)
    #expect(extra?.isEnabled == false)
}

@Test func maxPlanGetsTheFableWindowFromLimits() throws {
    let (windows, _) = try ClaudeUsageParser.parse(Data(Fixtures.claudeUsageMax.utf8))
    #expect(windows.map(\.label) == ["5h", "7d", "7d Fable"]) // no duplicate 5h/7d from limits[]
    let fable = windows.first { $0.label == "7d Fable" }!
    #expect(fable.usedPercent == 19)
    #expect(fable.resetsAt != nil)
    let period = WindowPeriod(label: fable.label) // reads as a weekly, Fable-scoped window
    #expect(period.length == .week)
    #expect(period.scope == "Fable")
}

@Test func responseWithoutScopedLimitsGetsNoModelWindow() throws {
    let (windows, _) = try ClaudeUsageParser.parse(Data(Fixtures.claudeUsage.utf8))
    #expect(!windows.contains { $0.label == "7d Fable" })
}

@Test func limitsFallBackForMissingLegacyWindowsAndLegacyWinsOnClash() throws {
    let json = #"""
    {"five_hour":null,"seven_day_opus":{"utilization":10,"resets_at":null},
     "limits":[
      {"kind":"session","percent":5,"resets_at":null,"scope":null},
      {"kind":"weekly_all","percent":60,"resets_at":null,"scope":null},
      {"kind":"weekly_scoped","percent":99,"resets_at":null,"scope":{"model":{"display_name":"Opus"}}},
      {"kind":"weekly_scoped","percent":1,"resets_at":null,"scope":{"model":null,"surface":"cowork"}},
      {"kind":"monthly_mystery","percent":1,"resets_at":null,"scope":null}]}
    """#
    let (windows, _) = try ClaudeUsageParser.parse(Data(json.utf8))
    #expect(windows.map(\.label) == ["5h", "7d", "7d Opus"])
    #expect(windows.first { $0.label == "7d Opus" }?.usedPercent == 10) // legacy key, not limits[]
}

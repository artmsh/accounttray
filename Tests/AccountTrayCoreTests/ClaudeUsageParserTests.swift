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

import Testing
import Foundation
@testable import AccountTrayCore

@Test func windowPeriodReadsTheLabelsTheParsersProduce() {
    #expect(WindowPeriod(label: "5h").length == .hours(5))
    #expect(WindowPeriod(label: "7d").length == .week)
    #expect(WindowPeriod(label: "30d").length == .month)
    #expect(WindowPeriod(label: "1d").length == .day)
    #expect(WindowPeriod(label: "24h").length == .day)
    for l in ["5h", "7d", "30d", "1d"] { #expect(WindowPeriod(label: l).scope == nil, "\(l)") }
}

@Test func windowPeriodReadsTheSpelledOutForms() {
    #expect(WindowPeriod(label: "5-hour").length == .hours(5))
    #expect(WindowPeriod(label: "1 week").length == .week)
    #expect(WindowPeriod(label: "weekly").length == .week)
    #expect(WindowPeriod(label: "1w").length == .week)
    #expect(WindowPeriod(label: "1m").length == .month)
    #expect(WindowPeriod(label: "Monthly").length == .month)
    #expect(WindowPeriod(label: "daily").length == .day)
    #expect(WindowPeriod(label: "1 week").scope == nil)
}

/// Claude's model-scoped weekly windows: same length as the plain weekly one, and the model is
/// what tells them apart. A bare `contains("7")` had all three reading as one "Weekly window".
@Test func windowPeriodSeparatesTheModelScope() {
    let sonnet = WindowPeriod(label: "7d Sonnet")
    #expect(sonnet.length == .week)
    #expect(sonnet.scope == "Sonnet")
    #expect(WindowPeriod(label: "7d Opus").scope == "Opus")
    #expect(WindowPeriod(label: "7d").scope == nil)
}

@Test func windowPeriodLeavesAnUnknownLabelUnknown() {
    let session = WindowPeriod(label: "session")
    #expect(session.length == nil)
    #expect(session.scope == nil)
    #expect(session.seconds == nil)
    #expect(session.compactLabel == nil)
}

@Test func windowPeriodCompactLabelsAndSeconds() {
    #expect(WindowPeriod(label: "5h").compactLabel == "5h")
    #expect(WindowPeriod(label: "1d").compactLabel == "1d")
    #expect(WindowPeriod(label: "7d Opus").compactLabel == "1w")
    #expect(WindowPeriod(label: "30d").compactLabel == "1m")
    #expect(WindowPeriod(label: "5h").seconds == TimeInterval(5 * 3600))
    #expect(WindowPeriod(label: "1d").seconds == TimeInterval(86400))
    #expect(WindowPeriod(label: "7d").seconds == TimeInterval(7 * 86400))
    #expect(WindowPeriod(label: "30d").seconds == TimeInterval(30 * 86400))
}

/// Antigravity's third-party pool is labelled "5h Claude + GPT" — the "+" belongs to the scope (#38).
@Test func scopeKeepsAConnectorBetweenModelNames() {
    let pool = WindowPeriod(label: "5h Claude + GPT")
    #expect(pool.length == .hours(5))
    #expect(pool.scope == "Claude + GPT")
    #expect(WindowPeriod(label: "7d Claude + GPT").scope == "Claude + GPT")
    #expect(WindowPeriod(label: "7d + Opus").scope == "Opus")        // no leading connector
    #expect(WindowPeriod(label: "7d Opus +").scope == "Opus")        // no trailing connector
    #expect(WindowPeriod(label: "7d +").scope == nil)
}

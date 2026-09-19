import Testing
import Foundation
@testable import AccountTrayCore

private func metric(
    _ provider: ProviderID = .claude,
    pool: String = "claude:test@x",
    metricId: String = "5h",
    kind: AlertMetric.Kind
) -> AlertMetric {
    AlertMetric(
        provider: provider, poolKey: pool, displayLabel: "test",
        metricId: metricId, metricName: metricId, kind: kind
    )
}

private let ev = AlertEvaluator()

// MARK: - Claude/Codex (usedPercent 0–100)

@Test func healthyToWarning() {
    let m = metric(kind: .usedPercent(75, resetAt: nil))
    let (state, events) = ev.evaluate([m], state: [:])
    #expect(events.count == 1)
    #expect(events[0].severity == .warning)
    #expect(state[state.keys.first!] == .warned)
}

@Test func healthyToCritical() {
    let m = metric(kind: .usedPercent(95, resetAt: nil))
    let (_, events) = ev.evaluate([m], state: [:])
    #expect(events.count == 1)
    #expect(events[0].severity == .critical)
}

@Test func warningToCritical() {
    let m = metric(kind: .usedPercent(95, resetAt: nil))
    var priorState: AlertState = [:]
    let (s1, _) = ev.evaluate([metric(kind: .usedPercent(75, resetAt: nil))], state: priorState)
    priorState = s1
    let (_, events) = ev.evaluate([m], state: priorState)
    #expect(events.count == 1)
    #expect(events[0].severity == .critical)
}

@Test func criticalToRecovered() {
    let (s1, _) = ev.evaluate([metric(kind: .usedPercent(95, resetAt: nil))], state: [:])
    let (_, events) = ev.evaluate([metric(kind: .usedPercent(5, resetAt: nil))], state: s1)
    #expect(events.count == 1)
    #expect(events[0].severity == .recovered)
}

@Test func warningToRecovered() {
    let (s1, _) = ev.evaluate([metric(kind: .usedPercent(75, resetAt: nil))], state: [:])
    let (_, events) = ev.evaluate([metric(kind: .usedPercent(5, resetAt: nil))], state: s1)
    #expect(events.count == 1)
    #expect(events[0].severity == .recovered)
}

@Test func noDuplicateWarning() {
    let (s1, _) = ev.evaluate([metric(kind: .usedPercent(75, resetAt: nil))], state: [:])
    let (_, events) = ev.evaluate([metric(kind: .usedPercent(80, resetAt: nil))], state: s1)
    #expect(events.isEmpty)
}

@Test func noDuplicateCritical() {
    let (s1, _) = ev.evaluate([metric(kind: .usedPercent(95, resetAt: nil))], state: [:])
    let (_, events) = ev.evaluate([metric(kind: .usedPercent(99, resetAt: nil))], state: s1)
    #expect(events.isEmpty)
}

@Test func noDowngradeFromCriticalToWarned() {
    let (s1, _) = ev.evaluate([metric(kind: .usedPercent(95, resetAt: nil))], state: [:])
    let (s2, events) = ev.evaluate([metric(kind: .usedPercent(75, resetAt: nil))], state: s1)
    #expect(events.isEmpty)
    #expect(s2.values.first == .critical)
}

@Test func intermediateZoneMaintainsPrior() {
    // 50% is intermediate (not healthy, not warning) — no state change from healthy
    let (s1, events1) = ev.evaluate([metric(kind: .usedPercent(50, resetAt: nil))], state: [:])
    #expect(events1.isEmpty)
    #expect(s1.values.first == .healthy || s1.values.isEmpty)
}

@Test func rearmsAfterRecovery() {
    let (s1, _) = ev.evaluate([metric(kind: .usedPercent(75, resetAt: nil))], state: [:])
    let (s2, _) = ev.evaluate([metric(kind: .usedPercent(5, resetAt: nil))], state: s1)
    let (_, events) = ev.evaluate([metric(kind: .usedPercent(75, resetAt: nil))], state: s2)
    #expect(events.count == 1)
    #expect(events[0].severity == .warning)
}

@Test func independentStatePerAccount() {
    let m1 = metric(pool: "claude:a@x", kind: .usedPercent(95, resetAt: nil))
    let m2 = metric(pool: "claude:b@x", kind: .usedPercent(50, resetAt: nil))
    let (_, events) = ev.evaluate([m1, m2], state: [:])
    #expect(events.count == 1)
    #expect(events[0].metric.poolKey == "claude:a@x")
}

@Test func prunesStaleKeys() {
    let m = metric(kind: .usedPercent(75, resetAt: nil))
    let (s1, _) = ev.evaluate([m], state: [:])
    #expect(!s1.isEmpty)
    let (s2, _) = ev.evaluate([], state: s1)
    #expect(s2.isEmpty)
}

@Test func retainsKeysOfFailedAccounts() {
    let m = metric(pool: "claude:a@x", kind: .usedPercent(95, resetAt: nil))
    let (s1, _) = ev.evaluate([m], state: [:])
    let failed = Account(provider: .claude, email: "a@x")
    #expect(failed.poolKey == "claude:a@x")
    let (s2, events) = ev.evaluate([], state: s1, retaining: [failed])
    #expect(s2 == s1)
    #expect(events.isEmpty)
}

@Test func retainingOneAccountStillPrunesOthers() {
    let a = metric(pool: "claude:a@x", kind: .usedPercent(95, resetAt: nil))
    let ab = metric(pool: "claude:a@xy", kind: .usedPercent(95, resetAt: nil))
    let (s1, _) = ev.evaluate([a, ab], state: [:])
    #expect(s1.count == 2)
    // `a@x` failed; `a@xy` (a prefix-sharing neighbour) is gone from config and must be pruned.
    let (s2, _) = ev.evaluate([], state: s1, retaining: [Account(provider: .claude, email: "a@x")])
    #expect(s2.count == 1)
    #expect(s2.level(for: a) == .critical)
}

// MARK: - Gemini (remainingFraction 0–1)

@Test func geminiWarning() {
    let m = metric(.gemini, pool: "gemini:g@x", metricId: "gemini-1.5-pro",
                   kind: .remainingFraction(0.25, resetAt: nil))
    let (_, events) = ev.evaluate([m], state: [:])
    #expect(events.count == 1)
    #expect(events[0].severity == .warning)
}

@Test func geminiCritical() {
    let m = metric(.gemini, pool: "gemini:g@x", metricId: "gemini-1.5-pro",
                   kind: .remainingFraction(0.08, resetAt: nil))
    let (_, events) = ev.evaluate([m], state: [:])
    #expect(events.count == 1)
    #expect(events[0].severity == .critical)
}

@Test func geminiRecovery() {
    let m = metric(.gemini, pool: "gemini:g@x", metricId: "gemini-1.5-pro",
                   kind: .remainingFraction(0.08, resetAt: nil))
    let (s1, _) = ev.evaluate([m], state: [:])
    let m2 = metric(.gemini, pool: "gemini:g@x", metricId: "gemini-1.5-pro",
                    kind: .remainingFraction(0.95, resetAt: nil))
    let (_, events) = ev.evaluate([m2], state: s1)
    #expect(events.count == 1)
    #expect(events[0].severity == .recovered)
}

@Test func geminiNoDowngradeFromCriticalToWarned() {
    let m = metric(.gemini, pool: "gemini:g@x", metricId: "gemini-1.5-pro",
                   kind: .remainingFraction(0.08, resetAt: nil))
    let (s1, _) = ev.evaluate([m], state: [:])
    let m2 = metric(.gemini, pool: "gemini:g@x", metricId: "gemini-1.5-pro",
                    kind: .remainingFraction(0.20, resetAt: nil))
    let (s2, events) = ev.evaluate([m2], state: s1)
    #expect(events.isEmpty)
    #expect(s2.values.first == .critical)
}

// MARK: - DeepSeek (balance Decimal)

@Test func deepseekCriticalAtZero() {
    let m = metric(.deepseek, pool: "deepseek:d@x", metricId: "USD",
                   kind: .balance(Decimal(0)))
    let (_, events) = ev.evaluate([m], state: [:])
    #expect(events.count == 1)
    #expect(events[0].severity == .critical)
}

@Test func deepseekCriticalNegative() {
    let m = metric(.deepseek, pool: "deepseek:d@x", metricId: "USD",
                   kind: .balance(Decimal(-0.01)))
    let (_, events) = ev.evaluate([m], state: [:])
    #expect(events.count == 1)
    #expect(events[0].severity == .critical)
}

@Test func deepseekHealthyPositive() {
    let m = metric(.deepseek, pool: "deepseek:d@x", metricId: "USD",
                   kind: .balance(Decimal(5)))
    let (_, events) = ev.evaluate([m], state: [:])
    #expect(events.isEmpty)
}

@Test func deepseekRecovery() {
    let m0 = metric(.deepseek, pool: "deepseek:d@x", metricId: "USD",
                    kind: .balance(Decimal(0)))
    let (s1, _) = ev.evaluate([m0], state: [:])
    let m1 = metric(.deepseek, pool: "deepseek:d@x", metricId: "USD",
                    kind: .balance(Decimal(10)))
    let (_, events) = ev.evaluate([m1], state: s1)
    #expect(events.count == 1)
    #expect(events[0].severity == .recovered)
}

// MARK: - Spend cap (spendOfCap)

private func cap(_ spent: Double, of cap: Double = 100) -> AlertMetric {
    metric(.openaiAPI, pool: "openaiAPI:org", metricId: "spend-cap",
           kind: .spendOfCap(spent: spent, cap: cap, currency: "USD"))
}

@Test func spendCapLadder() {
    // 79 % is below the cap's warning line even though it is past the window ladder's 70.
    #expect(ev.evaluate([cap(79)], state: [:]).events.isEmpty)
    let (s1, e1) = ev.evaluate([cap(80)], state: [:])
    #expect(e1.map(\.severity) == [.warning])
    let (s2, e2) = ev.evaluate([cap(94)], state: s1)
    #expect(e2.isEmpty)
    let (s3, e3) = ev.evaluate([cap(95)], state: s2)
    #expect(e3.map(\.severity) == [.critical])
    let (s4, e4) = ev.evaluate([cap(120)], state: s3)   // spend past the cap stays critical
    #expect(e4.isEmpty)
    let (s5, e5) = ev.evaluate([cap(60)], state: s4)    // hysteresis band holds, no downgrade
    #expect(e5.isEmpty)
    #expect(s5.level(for: cap(60)) == .critical)
    let (s6, e6) = ev.evaluate([cap(50)], state: s5)
    #expect(e6.map(\.severity) == [.recovered])
    #expect(s6.level(for: cap(50)) == .healthy)
}

@Test func spendCapRaisedCapRecovers() {
    let (s1, _) = ev.evaluate([cap(96, of: 100)], state: [:])
    let (_, e2) = ev.evaluate([cap(96, of: 500)], state: s1)
    #expect(e2.map(\.severity) == [.recovered])
}

import Testing
import Foundation
@testable import AccountTrayCore

// MARK: - Fake delivery

final class FakeDelivery: NotificationDelivery, @unchecked Sendable {
    var stubStatus: NotifAuthStatus = .allowed
    var authRequested = false
    var authGranted = true
    var posted: [(title: String, body: String)] = []

    func authorizationStatus() async -> NotifAuthStatus { stubStatus }

    func requestAuthorization() async -> Bool {
        authRequested = true
        if authGranted { stubStatus = .allowed }
        return authGranted
    }

    func post(title: String, body: String) async {
        posted.append((title, body))
    }
}

// MARK: - Helpers

private func acc(_ provider: ProviderID, _ email: String) -> Account {
    Account(provider: provider, email: email)
}

private func report(windows: [Window] = [], buckets: [Bucket] = [], balance: [BalanceLine] = []) -> UsageReport {
    UsageReport(windows: windows, buckets: buckets, balance: balance)
}

private func window(_ label: String, usedPct: Double, resetsAt: Date? = nil) -> Window {
    Window(label: label, usedPercent: usedPct, resetsAt: resetsAt)
}

private func bucket(_ model: String, remaining: Double?, resetsAt: Date? = nil) -> Bucket {
    Bucket(model: model, remainingFraction: remaining, resetsAt: resetsAt, tokenType: nil)
}

private func balance(_ currency: String, _ total: Decimal) -> BalanceLine {
    BalanceLine(currency: currency, total: total, granted: 0, toppedUp: 0)
}

private func makeCoordinator(delivery: FakeDelivery, url: URL? = nil) -> AlertCoordinator {
    let store = AlertStateStore(url: url ?? FileManager.default
        .temporaryDirectory
        .appendingPathComponent("at-test-\(UUID().uuidString).json"))
    return AlertCoordinator(store: store, delivery: delivery)
}

// MARK: - Tests

@Test func failedReportPreservesState() async {
    let delivery = FakeDelivery()
    let coord = makeCoordinator(delivery: delivery)
    let a = acc(.claude, "a@x")
    let results: [Account: Result<UsageReport, Error>] = [a: .failure(NSError(domain: "test", code: 1))]
    await coord.process(results: results, alertsEnabled: true)
    #expect(delivery.posted.isEmpty)
}

/// #17: a transient failure between two critical reads must not re-arm the alert.
@Test func criticalFailureCriticalNotifiesOnce() async {
    let delivery = FakeDelivery()
    let coord = makeCoordinator(delivery: delivery)
    let a = acc(.claude, "a@x")
    await coord.process(results: [a: .success(report(windows: [window("5h", usedPct: 95)]))], alertsEnabled: true)
    await coord.process(results: [a: .failure(NSError(domain: "test", code: 1))], alertsEnabled: true)
    await coord.process(results: [a: .success(report(windows: [window("5h", usedPct: 95)]))], alertsEnabled: true)
    #expect(delivery.posted.count == 1, "posted \(delivery.posted.count)")
}

@Test func failureOfOneAccountDoesNotShieldAnother() async {
    let delivery = FakeDelivery()
    let coord = makeCoordinator(delivery: delivery)
    let a = acc(.claude, "a@x")
    let b = acc(.claude, "b@x")
    await coord.process(results: [a: .success(report(windows: [window("5h", usedPct: 95)])),
                                  b: .success(report(windows: [window("5h", usedPct: 95)]))],
                        alertsEnabled: true)
    #expect(delivery.posted.count == 2)
    // `b` is removed from config while `a` fails: `b`'s state is pruned, `a`'s is kept.
    await coord.process(results: [a: .failure(NSError(domain: "test", code: 1))], alertsEnabled: true)
    await coord.process(results: [a: .success(report(windows: [window("5h", usedPct: 95)])),
                                  b: .success(report(windows: [window("5h", usedPct: 95)]))],
                        alertsEnabled: true)
    #expect(delivery.posted.count == 3)
    #expect(delivery.posted[2].title.contains("b@x"))
}

@Test func disabledAlertsDoNotDeliver() async {
    let delivery = FakeDelivery()
    let coord = makeCoordinator(delivery: delivery)
    let a = acc(.claude, "a@x")
    let results: [Account: Result<UsageReport, Error>] = [a: .success(report(windows: [window("5h", usedPct: 95)]))]
    await coord.process(results: results, alertsEnabled: false)
    #expect(delivery.posted.isEmpty)
}

@Test func claudeWarningDelivered() async {
    let delivery = FakeDelivery()
    let coord = makeCoordinator(delivery: delivery)
    let a = acc(.claude, "a@x")
    let results: [Account: Result<UsageReport, Error>] = [a: .success(report(windows: [window("5h", usedPct: 75)]))]
    await coord.process(results: results, alertsEnabled: true)
    #expect(delivery.posted.count == 1)
    #expect(delivery.posted[0].title.contains("Claude Code"))
    #expect(delivery.posted[0].body.contains("75%"))
}

@Test func claudeCriticalDelivered() async {
    let delivery = FakeDelivery()
    let coord = makeCoordinator(delivery: delivery)
    let a = acc(.claude, "a@x")
    let results: [Account: Result<UsageReport, Error>] = [a: .success(report(windows: [window("5h", usedPct: 92)]))]
    await coord.process(results: results, alertsEnabled: true)
    #expect(delivery.posted.count == 1)
    #expect(delivery.posted[0].body.contains("critical"))
}

@Test func separateAccountsGetSeparateNotifications() async {
    let delivery = FakeDelivery()
    let coord = makeCoordinator(delivery: delivery)
    let a1 = acc(.claude, "a@x")
    let a2 = acc(.claude, "b@x")
    let results: [Account: Result<UsageReport, Error>] = [
        a1: .success(report(windows: [window("5h", usedPct: 95)])),
        a2: .success(report(windows: [window("5h", usedPct: 95)])),
    ]
    await coord.process(results: results, alertsEnabled: true)
    #expect(delivery.posted.count == 2)
}

@Test func geminiGroupedByAccount() async {
    let delivery = FakeDelivery()
    let coord = makeCoordinator(delivery: delivery)
    let a = acc(.gemini, "g@x")
    let results: [Account: Result<UsageReport, Error>] = [a: .success(report(buckets: [
        bucket("gemini-1.5-pro", remaining: 0.08),
        bucket("gemini-flash", remaining: 0.08),
    ]))]
    await coord.process(results: results, alertsEnabled: true)
    #expect(delivery.posted.count == 1)
    #expect(delivery.posted[0].body.contains("2 model quotas"))
    // Display-only rename: the persisted id stays `gemini`, the notification says Antigravity.
    #expect(delivery.posted[0].title == "Antigravity · g@x")
}

@Test func mixedSeveritiesGetSeparateNotifications() async {
    let delivery = FakeDelivery()
    let coord = makeCoordinator(delivery: delivery)
    let a = acc(.claude, "a@x")
    let results: [Account: Result<UsageReport, Error>] = [a: .success(report(windows: [
        window("5h", usedPct: 75),
        window("1h", usedPct: 95),
    ]))]
    await coord.process(results: results, alertsEnabled: true)
    // warning group + critical group → 2 notifications
    #expect(delivery.posted.count == 2)
}

@Test func conflictingResetTimesOmitted() async {
    let delivery = FakeDelivery()
    let coord = makeCoordinator(delivery: delivery)
    let a = acc(.claude, "a@x")
    let t1 = Date(timeIntervalSinceNow: 3600)
    let t2 = Date(timeIntervalSinceNow: 7200)
    let results: [Account: Result<UsageReport, Error>] = [a: .success(report(windows: [
        window("5h", usedPct: 75, resetsAt: t1),
        window("1h", usedPct: 75, resetsAt: t2),
    ]))]
    await coord.process(results: results, alertsEnabled: true)
    // Body must not contain "resets" when reset times differ
    let body = delivery.posted.first?.body ?? ""
    #expect(!body.contains("resets"))
}

@Test func authNotRequestedForRecoveryOnly() async {
    let delivery = FakeDelivery()
    delivery.stubStatus = .notRequested
    let coord = makeCoordinator(delivery: delivery)
    // Seed state: put metric into warned state
    let a = acc(.claude, "a@x")
    let warnResults: [Account: Result<UsageReport, Error>] = [a: .success(report(windows: [window("5h", usedPct: 75)]))]
    delivery.stubStatus = .allowed   // let the warning through
    await coord.process(results: warnResults, alertsEnabled: true)
    delivery.posted.removeAll()
    // Now recover — simulate status going back to notRequested
    delivery.stubStatus = .notRequested
    let recoverResults: [Account: Result<UsageReport, Error>] = [a: .success(report(windows: [window("5h", usedPct: 5)]))]
    await coord.process(results: recoverResults, alertsEnabled: true)
    #expect(!delivery.authRequested)
    #expect(delivery.posted.isEmpty)
}

@Test func authRequestedOnFirstSevereEvent() async {
    let delivery = FakeDelivery()
    delivery.stubStatus = .notRequested
    let coord = makeCoordinator(delivery: delivery)
    let a = acc(.claude, "a@x")
    let results: [Account: Result<UsageReport, Error>] = [a: .success(report(windows: [window("5h", usedPct: 95)]))]
    await coord.process(results: results, alertsEnabled: true)
    #expect(delivery.authRequested)
    #expect(delivery.posted.count == 1)
}

@Test func authDeniedSkipsDelivery() async {
    let delivery = FakeDelivery()
    delivery.stubStatus = .denied
    let coord = makeCoordinator(delivery: delivery)
    let a = acc(.claude, "a@x")
    let results: [Account: Result<UsageReport, Error>] = [a: .success(report(windows: [window("5h", usedPct: 95)]))]
    await coord.process(results: results, alertsEnabled: true)
    #expect(delivery.posted.isEmpty)
}

@Test func deepseekCriticalDelivered() async {
    let delivery = FakeDelivery()
    let coord = makeCoordinator(delivery: delivery)
    let a = acc(.deepseek, "d@x")
    let results: [Account: Result<UsageReport, Error>] = [a: .success(report(balance: [balance("USD", Decimal(0))]))]
    await coord.process(results: results, alertsEnabled: true)
    #expect(delivery.posted.count == 1)
    #expect(delivery.posted[0].body.contains("depleted"))
}

@Test func apiKeyProvidersRaiseNoAlertsEvenAtAZeroBalance() async {
    // Deliberate: an empty OpenRouter or Vercel balance is not an outage the way an empty DeepSeek
    // prepaid balance is (BYOK and free models keep serving; a Vercel team falls through to its
    // billing method), and a permanent zero would fire critical on the first refresh and never
    // recover. Without a spend cap `normalize` therefore emits nothing for these providers.
    let coord = makeCoordinator(delivery: FakeDelivery())
    for id: ProviderID in [.anthropicAPI, .openaiAPI, .openrouter, .vercelAIGateway] {
        let a = acc(id, "k")
        let r = UsageReport(extra: ExtraUsage(isEnabled: true, usedCredits: 4_000, monthlyLimit: nil,
                                              currency: "USD", label: "Spend · month"),
                            balance: [balance("USD", Decimal(0))])
        #expect(coord.normalize(report: r, account: a).isEmpty, "\(id.rawValue) raised a metric")
    }
}

private func capReport(spent: Double, cap: Double?, label: String = "Spend · month") -> UsageReport {
    UsageReport(extra: ExtraUsage(isEnabled: true, usedCredits: spent, monthlyLimit: cap,
                                  currency: "USD", label: label))
}

@Test func spendCapRaisesOneMetricForCappedProviders() {
    let coord = makeCoordinator(delivery: FakeDelivery())
    for id: ProviderID in [.openaiAPI, .openrouter] {
        let ms = coord.normalize(report: capReport(spent: 40, cap: 100), account: acc(id, "k"))
        #expect(ms.count == 1, "\(id.rawValue)")
        #expect(ms.first?.metricId == "spend-cap")
        #expect(ms.first?.kind == .spendOfCap(spent: 40, cap: 100, currency: "USD"))
    }
}

@Test func spendCapIdIgnoresTheCaption() {
    // OpenRouter's caption flips between "Key cap · month" and "Spend · month"; the persisted key
    // must not.
    let coord = makeCoordinator(delivery: FakeDelivery())
    let a = acc(.openrouter, "k")
    let m1 = coord.normalize(report: capReport(spent: 1, cap: 10, label: "Key cap · month"), account: a)
    let m2 = coord.normalize(report: capReport(spent: 1, cap: 10, label: "Spend · month"), account: a)
    #expect(m1.map(\.metricId) == m2.map(\.metricId))
}

@Test func spendCapAbsentOrZeroStaysSilent() {
    let coord = makeCoordinator(delivery: FakeDelivery())
    for id: ProviderID in [.openaiAPI, .openrouter] {
        let a = acc(id, "k")
        #expect(coord.normalize(report: capReport(spent: 99, cap: nil), account: a).isEmpty)
        #expect(coord.normalize(report: capReport(spent: 99, cap: 0), account: a).isEmpty)
        #expect(coord.normalize(report: UsageReport(), account: a).isEmpty)
    }
    // Neither report ever carries a cap today; were one to appear it still would not alert.
    for id: ProviderID in [.anthropicAPI, .vercelAIGateway] {
        #expect(coord.normalize(report: capReport(spent: 99, cap: 100), account: acc(id, "k")).isEmpty)
    }
}

@Test func spendCapWarningCriticalRecoveredDelivered() async {
    let delivery = FakeDelivery()
    let coord = makeCoordinator(delivery: delivery)
    let a = acc(.openaiAPI, "org")
    await coord.process(results: [a: .success(capReport(spent: 60, cap: 100))], alertsEnabled: true)
    #expect(delivery.posted.isEmpty)
    await coord.process(results: [a: .success(capReport(spent: 82, cap: 100))], alertsEnabled: true)
    await coord.process(results: [a: .success(capReport(spent: 85, cap: 100))], alertsEnabled: true)
    await coord.process(results: [a: .success(capReport(spent: 1_234.5, cap: 1_250))], alertsEnabled: true)
    await coord.process(results: [a: .success(capReport(spent: 3, cap: 100))], alertsEnabled: true)
    #expect(delivery.posted.map(\.title) == Array(repeating: "OpenAI API · org", count: 3))
    #expect(delivery.posted.map(\.body) == [
        "Monthly spend cap at 82% — $82.00 of $100.00",
        "Monthly spend cap critical at 99% — $1,234.50 of $1,250.00",
        "Monthly spend cap back to 3% — $3.00 of $100.00",
    ])
}

@Test func uncappedApiKeyDeliversNothing() async {
    let delivery = FakeDelivery()
    let coord = makeCoordinator(delivery: delivery)
    let a = acc(.openrouter, "k")
    await coord.process(results: [a: .success(capReport(spent: 9_999, cap: nil))], alertsEnabled: true)
    #expect(delivery.posted.isEmpty)
}

@Test func apiKeyProvidersDeliverNoNotifications() async {
    let delivery = FakeDelivery()
    let coord = makeCoordinator(delivery: delivery)
    let a = acc(.vercelAIGateway, "team")
    let results: [Account: Result<UsageReport, Error>] = [
        a: .success(report(balance: [balance("USD", Decimal(0))])),
    ]
    await coord.process(results: results, alertsEnabled: true)
    #expect(delivery.posted.isEmpty)
}

@Test func notificationsOrderedDeterministically() async {
    let delivery = FakeDelivery()
    let coord = makeCoordinator(delivery: delivery)
    // Two accounts — titles should come out sorted
    let a1 = Account(provider: .claude, email: "zzz@x")
    let a2 = Account(provider: .claude, email: "aaa@x")
    let results: [Account: Result<UsageReport, Error>] = [
        a1: .success(report(windows: [window("5h", usedPct: 95)])),
        a2: .success(report(windows: [window("5h", usedPct: 95)])),
    ]
    await coord.process(results: results, alertsEnabled: true)
    #expect(delivery.posted.count == 2)
    let titles = delivery.posted.map(\.title)
    #expect(titles == titles.sorted())
}

// MARK: - Reset time in the body

/// A monthly window's reset is weeks out; "resets in 704h" is not a reading anyone can use.
@Test func relativeTimeCountsDaysPastADay() {
    let now = Date(timeIntervalSince1970: 1_780_000_000)
    #expect(AlertCoordinator.relativeTime(now.addingTimeInterval(704 * 3600 + 33 * 60), now: now) == "29d 8h")
    #expect(AlertCoordinator.relativeTime(now.addingTimeInterval(2 * 86400), now: now) == "2d")
    #expect(AlertCoordinator.relativeTime(now.addingTimeInterval(23 * 3600 + 5 * 60), now: now) == "23h 5m")
    #expect(AlertCoordinator.relativeTime(now.addingTimeInterval(3 * 3600), now: now) == "3h")
    #expect(AlertCoordinator.relativeTime(now.addingTimeInterval(20), now: now) == "1m")
}

@Test func monthlyWarningBodyReadsInDays() {
    let coord = makeCoordinator(delivery: FakeDelivery())
    let reset = Date().addingTimeInterval(704 * 3600 + 33 * 60 + 30)
    let metric = AlertMetric(provider: .codex, poolKey: "codex:a@x", displayLabel: "a@x",
                             metricId: "30d", metricName: "30d",
                             kind: .usedPercent(75, resetAt: reset))
    let groups = coord.group(events: [AlertEvent(metric: metric, severity: .warning)])
    #expect(groups.map(\.body) == ["30d at 75%, resets in 29d 8h"])
}

# Smart Quota Notifications Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Add persistent, low-noise macOS quota alerts for Claude, Codex, Gemini, and DeepSeek with fixed metric-specific thresholds and one global toggle.

**Architecture:** Normalize successful provider reports into core alert metrics, evaluate them with a pure persistent state machine, group resulting events, and coordinate authorization and delivery behind protocols. Keep `UserNotifications` and AppKit settings links in the executable target; keep policy, persistence, grouping, and orchestration in `AccountTrayCore` so they are covered by deterministic Swift Testing tests.

**Tech Stack:** Swift 6, Swift Package Manager, Swift Testing, Foundation Codable/file APIs, SwiftUI, AppKit, UserNotifications.

---

## File Structure

Create these focused files:

- `Sources/AccountTrayCore/AlertModels.swift` — normalized metric, persistent state, event, notification, authorization, and protocol contracts.
- `Sources/AccountTrayCore/AlertNormalizer.swift` — converts `UsageReport` values into provider-specific alert metrics.
- `Sources/AccountTrayCore/AlertEvaluator.swift` — pure threshold state machine.
- `Sources/AccountTrayCore/AlertStateStore.swift` — versioned JSON state persistence.
- `Sources/AccountTrayCore/AlertGrouper.swift` — deterministic per-account/severity notification grouping and text.
- `Sources/AccountTrayCore/AlertCoordinator.swift` — pruning, evaluation, persistence, authorization, and delivery workflow.
- `Sources/AccountTray/SystemNotificationDelivery.swift` — production `UNUserNotificationCenter` adapter and notification-settings link.

Create matching core tests:

- `Tests/AccountTrayCoreTests/AlertNormalizerTests.swift`
- `Tests/AccountTrayCoreTests/AlertEvaluatorTests.swift`
- `Tests/AccountTrayCoreTests/AlertStateStoreTests.swift`
- `Tests/AccountTrayCoreTests/AlertGrouperTests.swift`
- `Tests/AccountTrayCoreTests/AlertCoordinatorTests.swift`

Modify:

- `Sources/AccountTrayCore/Config.swift` — backward-compatible `alertsEnabled`.
- `Tests/AccountTrayCoreTests/ConfigTests.swift` — migration and round-trip coverage.
- `Sources/AccountTray/AppEnv.swift` — production and UI-test alert-state URLs.
- `Sources/AccountTray/StatusModel.swift` — invoke the coordinator after refresh and expose authorization status.
- `Sources/AccountTray/SettingsView.swift` — global alert toggle and permission status.
- `Sources/AccountTray/AppDelegate.swift` — retain and install the notification adapter.
- `VERSION` — release version bump required by repository policy.

Do not modify or stage unrelated working-tree changes. Before execution, the user
must first commit the current UI/app-delegate refactor that this plan targets, or
identify its baseline commit. The current `AppDelegate.swift`, `StatusModel.swift`,
`AppEnv.swift`, and related UI edits are uncommitted; starting an isolated worktree
from `HEAD` would omit them, while feature commits in the dirty workspace would mix
unrelated changes.

### Task 1: Add Backward-Compatible Alert Configuration

**Files:**
- Modify: `Sources/AccountTrayCore/Config.swift`
- Modify: `Tests/AccountTrayCoreTests/ConfigTests.swift`

- [ ] **Step 1: Write failing config tests**

Add:

```swift
@Test func oldConfigDefaultsAlertsToEnabled() throws {
    let data = Data(#"{"refreshIntervalSec":300,"accounts":[]}"#.utf8)
    let cfg = try JSONDecoder().decode(AppConfig.self, from: data)
    #expect(cfg.alertsEnabled)
}

@Test func configRoundTripsAlertsDisabled() throws {
    let data = try JSONEncoder().encode(
        AppConfig(refreshIntervalSec: 300, accounts: [], alertsEnabled: false)
    )
    let cfg = try JSONDecoder().decode(AppConfig.self, from: data)
    #expect(!cfg.alertsEnabled)
}
```

- [ ] **Step 2: Run the focused tests and verify failure**

Run:

```bash
swift test
```

Expected: compilation fails because `AppConfig` has no `alertsEnabled` member or initializer argument.

- [ ] **Step 3: Implement custom backward-compatible Codable**

Replace `AppConfig` with:

```swift
public struct AppConfig: Codable, Sendable {
    public var refreshIntervalSec: Int
    public var accounts: [Account]
    public var alertsEnabled: Bool

    public init(
        refreshIntervalSec: Int = 300,
        accounts: [Account] = [],
        alertsEnabled: Bool = true
    ) {
        self.refreshIntervalSec = refreshIntervalSec
        self.accounts = accounts
        self.alertsEnabled = alertsEnabled
    }

    private enum CodingKeys: String, CodingKey {
        case refreshIntervalSec, accounts, alertsEnabled
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        refreshIntervalSec = try values.decodeIfPresent(Int.self, forKey: .refreshIntervalSec) ?? 300
        accounts = try values.decodeIfPresent([Account].self, forKey: .accounts) ?? []
        alertsEnabled = try values.decodeIfPresent(Bool.self, forKey: .alertsEnabled) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(refreshIntervalSec, forKey: .refreshIntervalSec)
        try values.encode(accounts, forKey: .accounts)
        try values.encode(alertsEnabled, forKey: .alertsEnabled)
    }

    public static var defaultURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent(".config/account-tray/config.json")
    }

    public static func load(from url: URL = defaultURL) throws -> AppConfig {
        guard FileManager.default.fileExists(atPath: url.path) else { return AppConfig() }
        return try JSONDecoder().decode(AppConfig.self, from: Data(contentsOf: url))
    }

    public func save(to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
```

- [ ] **Step 4: Run config tests**

Run:

```bash
swift test
```

Expected: all config tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/AccountTrayCore/Config.swift Tests/AccountTrayCoreTests/ConfigTests.swift
git commit -m "feat: add global quota alert setting"
```

### Task 2: Define Alert Contracts and Normalize Provider Reports

**Files:**
- Create: `Sources/AccountTrayCore/AlertModels.swift`
- Create: `Sources/AccountTrayCore/AlertNormalizer.swift`
- Create: `Tests/AccountTrayCoreTests/AlertNormalizerTests.swift`

- [ ] **Step 1: Write failing normalization tests**

Create tests that build one account/report per provider:

```swift
import Testing
import Foundation
@testable import AccountTrayCore

@Test func normalizesWindowMetrics() {
    let account = Account(provider: .claude, email: "work@example.com", label: "Work")
    let reset = Date(timeIntervalSince1970: 1_800_000_000)
    let report = UsageReport(windows: [
        Window(label: "5h", usedPercent: 72, resetsAt: reset),
        Window(label: "7d", usedPercent: 45, resetsAt: nil),
    ])
    let metrics = AlertNormalizer.metrics(for: account, report: report)
    #expect(metrics.map(\.identity) == ["window:5h", "window:7d"])
    #expect(metrics[0].kind == .usedPercent)
    #expect(metrics[0].value == 72)
    #expect(metrics[0].accountName == "Work")
}

@Test func normalizesGeminiBucketsAndSkipsMissingFractions() {
    let account = Account(provider: .gemini, email: "g@example.com")
    let report = UsageReport(buckets: [
        Bucket(model: "gemini-pro", remainingFraction: 0.10, resetsAt: nil, tokenType: "REQUESTS"),
        Bucket(model: "unknown", remainingFraction: nil, resetsAt: nil, tokenType: nil),
    ])
    let metrics = AlertNormalizer.metrics(for: account, report: report)
    #expect(metrics.count == 1)
    #expect(metrics[0].identity == "bucket:gemini-pro")
    #expect(metrics[0].kind == .remainingPercent)
    #expect(metrics[0].value == 10)
}

@Test func normalizesDeepSeekCurrencies() {
    let account = Account(provider: .deepseek, email: "api@example.com")
    let report = UsageReport(balance: [
        BalanceLine(currency: "USD", total: 0, granted: 0, toppedUp: 0),
    ])
    let metrics = AlertNormalizer.metrics(for: account, report: report)
    #expect(metrics.count == 1)
    #expect(metrics[0].identity == "balance:USD")
    #expect(metrics[0].kind == .balance)
    #expect(metrics[0].value == 0)
}
```

- [ ] **Step 2: Run tests and verify failure**

Run:

```bash
swift test
```

Expected: compilation fails because the alert model and normalizer types do not exist.

- [ ] **Step 3: Add the shared alert contracts**

Create `AlertModels.swift`:

```swift
import Foundation

public enum AlertMetricKind: String, Codable, Sendable, Equatable {
    case usedPercent
    case remainingPercent
    case balance
}

public struct AlertMetric: Sendable, Equatable {
    public let provider: ProviderID
    public let accountKey: String
    public let accountName: String
    public let identity: String
    public let displayName: String
    public let kind: AlertMetricKind
    public let value: Double
    public let resetAt: Date?

    public var stateKey: String {
        "\(accountKey)|\(identity)"
    }
}

public enum AlertLevel: String, Codable, Sendable, Equatable {
    case warning
    case critical
}

public enum AlertEventKind: String, Codable, Sendable, Equatable {
    case warning
    case critical
    case recovered
}

public struct AlertMetricState: Codable, Sendable, Equatable {
    public var episodeLevel: AlertLevel?
    public var resetAt: Date?
}

public struct AlertStateDocument: Codable, Sendable, Equatable {
    public var schemaVersion = 1
    public var metrics: [String: AlertMetricState] = [:]
}

public struct AlertEvent: Sendable, Equatable {
    public let metric: AlertMetric
    public let kind: AlertEventKind
}

public struct AlertNotification: Sendable, Equatable {
    public let identifier: String
    public let accountKey: String
    public let kind: AlertEventKind
    public let title: String
    public let body: String
}

public enum AlertAuthorizationStatus: Sendable, Equatable {
    case notDetermined
    case allowed
    case denied
}

public protocol AlertStateStoring: Sendable {
    func load() async throws -> AlertStateDocument
    func save(_ document: AlertStateDocument) async throws
}

public protocol NotificationDelivery: Sendable {
    func authorizationStatus() async -> AlertAuthorizationStatus
    func requestAuthorization() async throws -> Bool
    func deliver(_ notification: AlertNotification) async throws
}
```

- [ ] **Step 4: Implement normalization**

Create `AlertNormalizer.swift`:

```swift
import Foundation

public enum AlertNormalizer {
    public static func metrics(for account: Account, report: UsageReport) -> [AlertMetric] {
        let accountName = account.label ?? account.email
        let windows = report.windows.map {
            AlertMetric(
                provider: account.provider,
                accountKey: account.poolKey,
                accountName: accountName,
                identity: "window:\($0.label)",
                displayName: $0.label,
                kind: .usedPercent,
                value: $0.usedPercent,
                resetAt: $0.resetsAt
            )
        }
        let buckets = report.buckets.compactMap { bucket -> AlertMetric? in
            guard let fraction = bucket.remainingFraction else { return nil }
            return AlertMetric(
                provider: account.provider,
                accountKey: account.poolKey,
                accountName: accountName,
                identity: "bucket:\(bucket.model)",
                displayName: bucket.model,
                kind: .remainingPercent,
                value: fraction * 100,
                resetAt: bucket.resetsAt
            )
        }
        let balances = report.balance.map {
            AlertMetric(
                provider: account.provider,
                accountKey: account.poolKey,
                accountName: accountName,
                identity: "balance:\($0.currency)",
                displayName: $0.currency,
                kind: .balance,
                value: NSDecimalNumber(decimal: $0.total).doubleValue,
                resetAt: nil
            )
        }
        return (windows + buckets + balances).sorted { $0.identity < $1.identity }
    }
}
```

- [ ] **Step 5: Run normalization tests**

Run:

```bash
swift test
```

Expected: all normalization tests pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/AccountTrayCore/AlertModels.swift Sources/AccountTrayCore/AlertNormalizer.swift Tests/AccountTrayCoreTests/AlertNormalizerTests.swift
git commit -m "feat: normalize provider quota alert metrics"
```

### Task 3: Implement the Persistent Alert State Machine

**Files:**
- Create: `Sources/AccountTrayCore/AlertEvaluator.swift`
- Create: `Tests/AccountTrayCoreTests/AlertEvaluatorTests.swift`

- [ ] **Step 1: Write table-driven failing evaluator tests**

Create the helper and transition tests:

```swift
import Testing
import Foundation
@testable import AccountTrayCore

private func metric(
    kind: AlertMetricKind,
    value: Double,
    accountKey: String = "claude:work@example.com",
    identity: String = "window:5h",
    resetAt: Date? = nil
) -> AlertMetric {
    AlertMetric(
        provider: kind == .remainingPercent ? .gemini
            : (kind == .balance ? .deepseek : .claude),
        accountKey: accountKey,
        accountName: "work@example.com",
        identity: identity,
        displayName: identity.split(separator: ":").last.map(String.init) ?? identity,
        kind: kind,
        value: value,
        resetAt: resetAt
    )
}

@Test(arguments: [
    (AlertMetricKind.usedPercent, 70.0, AlertEventKind.warning),
    (.usedPercent, 90.0, .critical),
    (.remainingPercent, 30.0, .warning),
    (.remainingPercent, 10.0, .critical),
    (.balance, 0.0, .critical),
])
func initialThresholdEmits(
    kind: AlertMetricKind,
    value: Double,
    expected: AlertEventKind
) {
    let output = AlertEvaluator.evaluate(
        metrics: [metric(kind: kind, value: value)],
        prior: AlertStateDocument()
    )
    #expect(output.events.map(\.kind) == [expected])
}

@Test func warningEscalatesOnceAndDoesNotOscillate() {
    let warning = AlertEvaluator.evaluate(
        metrics: [metric(kind: .usedPercent, value: 72)],
        prior: AlertStateDocument()
    )
    let belowWarning = AlertEvaluator.evaluate(
        metrics: [metric(kind: .usedPercent, value: 65)],
        prior: warning.state
    )
    let warningAgain = AlertEvaluator.evaluate(
        metrics: [metric(kind: .usedPercent, value: 75)],
        prior: belowWarning.state
    )
    let critical = AlertEvaluator.evaluate(
        metrics: [metric(kind: .usedPercent, value: 92)],
        prior: warningAgain.state
    )
    #expect(belowWarning.events.isEmpty)
    #expect(warningAgain.events.isEmpty)
    #expect(critical.events.map(\.kind) == [.critical])
}

@Test func recoveryRearmsWindow() {
    let warning = AlertEvaluator.evaluate(
        metrics: [metric(kind: .usedPercent, value: 75)],
        prior: AlertStateDocument()
    )
    let recovered = AlertEvaluator.evaluate(
        metrics: [metric(kind: .usedPercent, value: 8)],
        prior: warning.state
    )
    let nextWarning = AlertEvaluator.evaluate(
        metrics: [metric(kind: .usedPercent, value: 71)],
        prior: recovered.state
    )
    #expect(recovered.events.map(\.kind) == [.recovered])
    #expect(nextWarning.events.map(\.kind) == [.warning])
}

@Test func geminiAndDeepSeekRecoverAtMetricSpecificValues() {
    let geminiLow = AlertEvaluator.evaluate(
        metrics: [metric(kind: .remainingPercent, value: 10)],
        prior: AlertStateDocument()
    )
    let geminiRecovered = AlertEvaluator.evaluate(
        metrics: [metric(kind: .remainingPercent, value: 90)],
        prior: geminiLow.state
    )
    let balanceEmpty = AlertEvaluator.evaluate(
        metrics: [metric(kind: .balance, value: 0, identity: "balance:USD")],
        prior: AlertStateDocument()
    )
    let balanceRestored = AlertEvaluator.evaluate(
        metrics: [metric(kind: .balance, value: 0.01, identity: "balance:USD")],
        prior: balanceEmpty.state
    )
    #expect(geminiRecovered.events.map(\.kind) == [.recovered])
    #expect(balanceRestored.events.map(\.kind) == [.recovered])
}

@Test func repeatedCriticalAndResetTimestampChangeDoNotNotify() {
    let reset1 = Date(timeIntervalSince1970: 1_800_000_000)
    let reset2 = reset1.addingTimeInterval(300)
    let first = AlertEvaluator.evaluate(
        metrics: [metric(kind: .usedPercent, value: 92, resetAt: reset1)],
        prior: AlertStateDocument()
    )
    let repeated = AlertEvaluator.evaluate(
        metrics: [metric(kind: .usedPercent, value: 95, resetAt: reset1)],
        prior: first.state
    )
    let changedReset = AlertEvaluator.evaluate(
        metrics: [metric(kind: .usedPercent, value: 50, resetAt: reset2)],
        prior: repeated.state
    )
    #expect(repeated.events.isEmpty)
    #expect(changedReset.events.isEmpty)
}

@Test func independentMetricKeysMaintainIndependentEpisodes() {
    let output = AlertEvaluator.evaluate(
        metrics: [
            metric(kind: .usedPercent, value: 72, identity: "window:5h"),
            metric(kind: .usedPercent, value: 92, identity: "window:7d"),
        ],
        prior: AlertStateDocument()
    )
    #expect(output.events.map(\.kind) == [.warning, .critical])
    #expect(output.state.metrics.count == 2)
}
```

- [ ] **Step 2: Run evaluator tests and verify failure**

Run:

```bash
swift test
```

Expected: compilation fails because `AlertEvaluator` does not exist.

- [ ] **Step 3: Implement the pure evaluator**

Create:

```swift
import Foundation

public struct AlertEvaluation: Sendable, Equatable {
    public let state: AlertStateDocument
    public let events: [AlertEvent]
}

public enum AlertEvaluator {
    public static func evaluate(
        metrics: [AlertMetric],
        prior: AlertStateDocument
    ) -> AlertEvaluation {
        var document = prior
        var events: [AlertEvent] = []

        for metric in metrics.sorted(by: { $0.stateKey < $1.stateKey }) {
            let previous = document.metrics[metric.stateKey]
                ?? AlertMetricState(episodeLevel: nil, resetAt: nil)
            let observed = level(for: metric)
            var next = previous
            next.resetAt = metric.resetAt

            switch (previous.episodeLevel, observed) {
            case (nil, .warning):
                next.episodeLevel = .warning
                events.append(AlertEvent(metric: metric, kind: .warning))
            case (nil, .critical):
                next.episodeLevel = .critical
                events.append(AlertEvent(metric: metric, kind: .critical))
            case (.warning, .critical):
                next.episodeLevel = .critical
                events.append(AlertEvent(metric: metric, kind: .critical))
            case (.some(_), _) where isRecovered(metric):
                next.episodeLevel = nil
                events.append(AlertEvent(metric: metric, kind: .recovered))
            default:
                break
            }
            document.metrics[metric.stateKey] = next
        }

        return AlertEvaluation(state: document, events: events)
    }

    private static func level(for metric: AlertMetric) -> AlertLevel? {
        switch metric.kind {
        case .usedPercent:
            if metric.value >= 90 { return .critical }
            if metric.value >= 70 { return .warning }
        case .remainingPercent:
            if metric.value <= 10 { return .critical }
            if metric.value <= 30 { return .warning }
        case .balance:
            if metric.value <= 0 { return .critical }
        }
        return nil
    }

    private static func isRecovered(_ metric: AlertMetric) -> Bool {
        switch metric.kind {
        case .usedPercent: return metric.value <= 10
        case .remainingPercent: return metric.value >= 90
        case .balance: return metric.value > 0
        }
    }
}
```

- [ ] **Step 4: Run evaluator tests**

Run:

```bash
swift test
```

Expected: all evaluator transition tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/AccountTrayCore/AlertEvaluator.swift Tests/AccountTrayCoreTests/AlertEvaluatorTests.swift
git commit -m "feat: evaluate quota alert transitions"
```

### Task 4: Persist and Prune Alert State

**Files:**
- Create: `Sources/AccountTrayCore/AlertStateStore.swift`
- Create: `Tests/AccountTrayCoreTests/AlertStateStoreTests.swift`

- [ ] **Step 1: Write failing store tests**

Use a unique temporary directory and assert:

```swift
import Testing
import Foundation
@testable import AccountTrayCore

@Test func stateStoreRoundTripsAndCreatesDirectory() async throws {
    let root = FileManager.default.temporaryDirectory
        .appendingPathComponent("alert-store-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let url = root.appendingPathComponent("nested/alert-state.json")
    let store = JSONAlertStateStore(url: url)
    let expected = AlertStateDocument(metrics: [
        "claude:a@b|window:5h": AlertMetricState(
            episodeLevel: .warning,
            resetAt: Date(timeIntervalSince1970: 1_800_000_000)
        ),
    ])
    try await store.save(expected)
    #expect(try await store.load() == expected)
}

@Test func missingAndCorruptStateLoadAsEmpty() async throws {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent("alert-state-\(UUID().uuidString).json")
    let store = JSONAlertStateStore(url: url)
    #expect((try await store.load()).metrics.isEmpty)
    try Data("not-json".utf8).write(to: url)
    #expect((try await store.load()).metrics.isEmpty)
}
```

- [ ] **Step 2: Run store tests and verify failure**

Run:

```bash
swift test
```

Expected: compilation fails because `JSONAlertStateStore` does not exist.

- [ ] **Step 3: Implement the actor-backed JSON store**

Create:

```swift
import Foundation

public actor JSONAlertStateStore: AlertStateStoring {
    private let url: URL
    private let fileManager: FileManager

    public init(url: URL, fileManager: FileManager = .default) {
        self.url = url
        self.fileManager = fileManager
    }

    public func load() async throws -> AlertStateDocument {
        guard fileManager.fileExists(atPath: url.path) else {
            return AlertStateDocument()
        }
        do {
            let document = try JSONDecoder().decode(
                AlertStateDocument.self,
                from: Data(contentsOf: url)
            )
            return document.schemaVersion == 1 ? document : AlertStateDocument()
        } catch {
            NSLog("alert state decode failed: \(error)")
            return AlertStateDocument()
        }
    }

    public func save(_ document: AlertStateDocument) async throws {
        try fileManager.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try AtomicFile.write(
            encoder.encode(document),
            to: url,
            mode: 0o600,
            backup: false
        )
    }
}
```

- [ ] **Step 4: Add and test a pure pruning helper**

Add to `AlertStateStore.swift`:

```swift
public extension AlertStateDocument {
    mutating func prune(keepingAccountKeys accountKeys: Set<String>) {
        metrics = metrics.filter { key, _ in
            accountKeys.contains { key.hasPrefix("\($0)|") }
        }
    }
}
```

Add:

```swift
@Test func pruningRemovesOnlyDeletedAccounts() {
    var document = AlertStateDocument(metrics: [
        "claude:a@x|window:5h": AlertMetricState(episodeLevel: .warning, resetAt: nil),
        "codex:b@x|window:5h": AlertMetricState(episodeLevel: .critical, resetAt: nil),
    ])
    document.prune(keepingAccountKeys: ["claude:a@x"])
    #expect(Array(document.metrics.keys) == ["claude:a@x|window:5h"])
}
```

- [ ] **Step 5: Run store tests**

Run:

```bash
swift test
```

Expected: round-trip, corrupt-state, directory-creation, and pruning tests pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/AccountTrayCore/AlertStateStore.swift Tests/AccountTrayCoreTests/AlertStateStoreTests.swift
git commit -m "feat: persist quota alert state"
```

### Task 5: Group Events Into Deterministic Notifications

**Files:**
- Create: `Sources/AccountTrayCore/AlertGrouper.swift`
- Create: `Tests/AccountTrayCoreTests/AlertGrouperTests.swift`

- [ ] **Step 1: Write failing grouping tests**

Add the event helper and complete grouping cases:

```swift
import Testing
import Foundation
@testable import AccountTrayCore

private func event(
    provider: ProviderID,
    identity: String,
    display: String,
    value: Double,
    kind: AlertEventKind,
    accountKey: String = "gemini:work@example.com",
    accountName: String = "work@example.com",
    resetAt: Date? = nil
) -> AlertEvent {
    let metricKind: AlertMetricKind = provider == .deepseek ? .balance
        : (provider == .gemini ? .remainingPercent : .usedPercent)
    return AlertEvent(
        metric: AlertMetric(
            provider: provider,
            accountKey: accountKey,
            accountName: accountName,
            identity: identity,
            displayName: display,
            kind: metricKind,
            value: value,
            resetAt: resetAt
        ),
        kind: kind
    )
}

@Test func groupsGeminiMetricsByAccountAndSeverity() {
    let events = [
        event(provider: .gemini, identity: "bucket:z", display: "z", value: 10, kind: .critical),
        event(provider: .gemini, identity: "bucket:a", display: "a", value: 8, kind: .critical),
    ]
    let notifications = AlertGrouper.group(
        events,
        now: Date(timeIntervalSince1970: 1_700_000_000)
    )
    #expect(notifications.count == 1)
    #expect(notifications[0].title == "Gemini · work@example.com")
    #expect(notifications[0].body.contains("a: 8% remaining"))
    #expect(notifications[0].body.contains("z: 10% remaining"))
}

@Test func keepsWarningAndCriticalSeparate() {
    let notifications = AlertGrouper.group(
        [
            event(provider: .claude, identity: "window:5h", display: "5h", value: 72, kind: .warning),
            event(provider: .claude, identity: "window:7d", display: "7d", value: 92, kind: .critical),
        ],
        now: .now
    )
    #expect(notifications.map(\.kind) == [.critical, .warning])
}

@Test func separatesAccountsAndFormatsSingleReset() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let reset = now.addingTimeInterval(78 * 60)
    let notifications = AlertGrouper.group(
        [
            event(
                provider: .claude,
                identity: "window:5h",
                display: "5h",
                value: 72,
                kind: .warning,
                accountKey: "claude:a@x",
                accountName: "a@x",
                resetAt: reset
            ),
            event(
                provider: .claude,
                identity: "window:5h",
                display: "5h",
                value: 75,
                kind: .warning,
                accountKey: "claude:b@x",
                accountName: "b@x",
                resetAt: reset
            ),
        ],
        now: now
    )
    #expect(notifications.count == 2)
    #expect(notifications[0].body.contains("resets in 1h 18m"))
}

@Test func formatsDeepSeekRecoveryAndOmitsConflictingResets() {
    let now = Date(timeIntervalSince1970: 1_700_000_000)
    let recovery = AlertGrouper.group(
        [
            event(
                provider: .deepseek,
                identity: "balance:USD",
                display: "USD",
                value: 2,
                kind: .recovered,
                accountKey: "deepseek:api@example.com",
                accountName: "api@example.com"
            ),
        ],
        now: now
    )
    let conflict = AlertGrouper.group(
        [
            event(
                provider: .claude,
                identity: "window:5h",
                display: "5h",
                value: 72,
                kind: .warning,
                accountKey: "claude:a@x",
                accountName: "a@x",
                resetAt: now.addingTimeInterval(300)
            ),
            event(
                provider: .claude,
                identity: "window:7d",
                display: "7d",
                value: 75,
                kind: .warning,
                accountKey: "claude:a@x",
                accountName: "a@x",
                resetAt: now.addingTimeInterval(600)
            ),
        ],
        now: now
    )
    #expect(recovery[0].body == "USD balance restored")
    #expect(!conflict[0].body.contains("resets in"))
}
```

- [ ] **Step 2: Run grouping tests and verify failure**

Run:

```bash
swift test
```

Expected: compilation fails because `AlertGrouper` does not exist.

- [ ] **Step 3: Implement grouping and message formatting**

Create:

```swift
import Foundation

public enum AlertGrouper {
    public static func group(_ events: [AlertEvent], now: Date) -> [AlertNotification] {
        let groups = Dictionary(grouping: events) {
            "\($0.metric.accountKey)|\($0.kind.rawValue)"
        }
        return groups.values.compactMap { group in
            guard let first = group.first else { return nil }
            let sorted = group.sorted { $0.metric.displayName < $1.metric.displayName }
            let provider = providerName(first.metric.provider)
            let details = sorted.map(detail).joined(separator: ", ")
            let resetSuffix = commonResetSuffix(sorted, now: now)
            return AlertNotification(
                identifier: "quota|\(first.metric.accountKey)|\(first.kind.rawValue)",
                accountKey: first.metric.accountKey,
                kind: first.kind,
                title: "\(provider) · \(first.metric.accountName)",
                body: "\(prefix(first.kind))\(details)\(resetSuffix)"
            )
        }
        .sorted {
            if $0.accountKey != $1.accountKey { return $0.accountKey < $1.accountKey }
            return rank($0.kind) < rank($1.kind)
        }
    }

    private static func detail(_ event: AlertEvent) -> String {
        let value = Int(event.metric.value.rounded())
        switch event.kind {
        case .recovered:
            return event.metric.kind == .balance
                ? "\(event.metric.displayName) balance restored"
                : "\(event.metric.displayName) quota reset"
        case .warning, .critical:
            switch event.metric.kind {
            case .usedPercent:
                return "\(event.metric.displayName): \(value)% used"
            case .remainingPercent:
                return "\(event.metric.displayName): \(value)% remaining"
            case .balance:
                return "\(event.metric.displayName) balance depleted"
            }
        }
    }

    private static func prefix(_ kind: AlertEventKind) -> String {
        guard kind != .recovered else { return "" }
        return kind == .critical ? "Critical — " : "Warning — "
    }

    private static func commonResetSuffix(_ events: [AlertEvent], now: Date) -> String {
        let resets = Set(events.compactMap(\.metric.resetAt))
        guard resets.count == 1, let reset = resets.first else { return "" }
        let minutes = max(0, Int(reset.timeIntervalSince(now) / 60))
        let text = minutes >= 60
            ? "\(minutes / 60)h \(minutes % 60)m"
            : "\(minutes)m"
        return ", resets in \(text)"
    }

    private static func providerName(_ provider: ProviderID) -> String {
        switch provider {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        case .deepseek: return "DeepSeek"
        }
    }

    private static func rank(_ kind: AlertEventKind) -> Int {
        switch kind {
        case .critical: return 0
        case .warning: return 1
        case .recovered: return 2
        }
    }
}
```

- [ ] **Step 4: Run grouping tests**

Run:

```bash
swift test
```

Expected: all grouping and message tests pass.

- [ ] **Step 5: Commit**

```bash
git add Sources/AccountTrayCore/AlertGrouper.swift Tests/AccountTrayCoreTests/AlertGrouperTests.swift
git commit -m "feat: group quota alert notifications"
```

### Task 6: Coordinate State, Permission, and Delivery

**Files:**
- Create: `Sources/AccountTrayCore/AlertCoordinator.swift`
- Create: `Tests/AccountTrayCoreTests/AlertCoordinatorTests.swift`

- [ ] **Step 1: Create deterministic test doubles and failing workflow tests**

In the test file, add actor fakes:

```swift
import Testing
import Foundation
@testable import AccountTrayCore

private actor MemoryStateStore: AlertStateStoring {
    var document: AlertStateDocument
    let failSave: Bool

    init(document: AlertStateDocument = AlertStateDocument(), failSave: Bool = false) {
        self.document = document
        self.failSave = failSave
    }

    func load() async -> AlertStateDocument { document }
    func save(_ document: AlertStateDocument) async throws {
        if failSave { throw TestError.failed }
        self.document = document
    }
}

private actor FakeDelivery: NotificationDelivery {
    var status: AlertAuthorizationStatus
    var requestResult: Bool
    var failDelivery: Bool
    var requestCount = 0
    var delivered: [AlertNotification] = []

    init(
        status: AlertAuthorizationStatus,
        requestResult: Bool = false,
        failDelivery: Bool = false
    ) {
        self.status = status
        self.requestResult = requestResult
        self.failDelivery = failDelivery
    }

    func authorizationStatus() async -> AlertAuthorizationStatus { status }
    func requestAuthorization() async -> Bool {
        requestCount += 1
        if requestResult { status = .allowed }
        else { status = .denied }
        return requestResult
    }
    func deliver(_ notification: AlertNotification) async throws {
        if failDelivery { throw TestError.failed }
        delivered.append(notification)
    }
}

private enum TestError: Error { case failed }

private let testAccount = Account(provider: .claude, email: "work@example.com")

private func windowReport(_ used: Double) -> UsageReport {
    UsageReport(windows: [Window(label: "5h", usedPercent: used, resetsAt: nil)])
}

@Test func allowedAuthorizationDeliversWarning() async {
    let store = MemoryStateStore()
    let delivery = FakeDelivery(status: .allowed)
    let coordinator = AlertCoordinator(store: store, delivery: delivery)
    await coordinator.process(
        configuredAccounts: [testAccount],
        reports: [testAccount: windowReport(72)],
        alertsEnabled: true
    )
    let delivered = await delivery.delivered
    #expect(delivered.count == 1)
    #expect(delivered[0].kind == .warning)
}

@Test func notDeterminedRequestsOnceAndDeliversTriggeringWarning() async {
    let store = MemoryStateStore()
    let delivery = FakeDelivery(status: .notDetermined, requestResult: true)
    let coordinator = AlertCoordinator(store: store, delivery: delivery)
    await coordinator.process(
        configuredAccounts: [testAccount],
        reports: [testAccount: windowReport(72)],
        alertsEnabled: true
    )
    let requestCount = await delivery.requestCount
    let delivered = await delivery.delivered
    #expect(requestCount == 1)
    #expect(delivered.count == 1)
}

@Test func denialDoesNotDeliverOrPromptAgain() async {
    let store = MemoryStateStore()
    let delivery = FakeDelivery(status: .notDetermined, requestResult: false)
    let coordinator = AlertCoordinator(store: store, delivery: delivery)
    await coordinator.process(
        configuredAccounts: [testAccount],
        reports: [testAccount: windowReport(72)],
        alertsEnabled: true
    )
    await coordinator.process(
        configuredAccounts: [testAccount],
        reports: [testAccount: windowReport(75)],
        alertsEnabled: true
    )
    let requestCount = await delivery.requestCount
    let delivered = await delivery.delivered
    #expect(requestCount == 1)
    #expect(delivered.isEmpty)
}

@Test func directCriticalRequestsAuthorization() async {
    let store = MemoryStateStore()
    let delivery = FakeDelivery(status: .notDetermined, requestResult: true)
    let coordinator = AlertCoordinator(store: store, delivery: delivery)
    await coordinator.process(
        configuredAccounts: [testAccount],
        reports: [testAccount: windowReport(92)],
        alertsEnabled: true
    )
    let requestCount = await delivery.requestCount
    let delivered = await delivery.delivered
    #expect(requestCount == 1)
    #expect(delivered.map(\.kind) == [.critical])
}

@Test func recoveryAloneDoesNotRequestAuthorization() async {
    let store = MemoryStateStore()
    let delivery = FakeDelivery(status: .notDetermined, requestResult: true)
    let coordinator = AlertCoordinator(store: store, delivery: delivery)
    await coordinator.process(
        configuredAccounts: [testAccount],
        reports: [testAccount: windowReport(72)],
        alertsEnabled: false
    )
    await coordinator.process(
        configuredAccounts: [testAccount],
        reports: [testAccount: windowReport(8)],
        alertsEnabled: true
    )
    let requestCount = await delivery.requestCount
    #expect(requestCount == 0)
}

@Test func disabledTransitionsPersistWithoutReplay() async {
    let store = MemoryStateStore()
    let delivery = FakeDelivery(status: .allowed)
    let coordinator = AlertCoordinator(store: store, delivery: delivery)
    await coordinator.process(
        configuredAccounts: [testAccount],
        reports: [testAccount: windowReport(92)],
        alertsEnabled: false
    )
    await coordinator.process(
        configuredAccounts: [testAccount],
        reports: [testAccount: windowReport(95)],
        alertsEnabled: true
    )
    let delivered = await delivery.delivered
    #expect(delivered.isEmpty)
}

@Test func absentFailedReportPreservesPriorMetricState() async {
    let key = "\(testAccount.poolKey)|window:5h"
    let initial = AlertStateDocument(metrics: [
        key: AlertMetricState(episodeLevel: .warning, resetAt: nil),
    ])
    let store = MemoryStateStore(document: initial)
    let delivery = FakeDelivery(status: .allowed)
    let coordinator = AlertCoordinator(store: store, delivery: delivery)
    await coordinator.process(
        configuredAccounts: [testAccount],
        reports: [:],
        alertsEnabled: true
    )
    let saved = await store.document
    #expect(saved.metrics[key]?.episodeLevel == .warning)
}

@Test func deletedAccountsArePruned() async {
    let initial = AlertStateDocument(metrics: [
        "\(testAccount.poolKey)|window:5h":
            AlertMetricState(episodeLevel: .warning, resetAt: nil),
        "codex:deleted@example.com|window:5h":
            AlertMetricState(episodeLevel: .critical, resetAt: nil),
    ])
    let store = MemoryStateStore(document: initial)
    let delivery = FakeDelivery(status: .allowed)
    let coordinator = AlertCoordinator(store: store, delivery: delivery)
    await coordinator.process(
        configuredAccounts: [testAccount],
        reports: [:],
        alertsEnabled: false
    )
    let saved = await store.document
    #expect(saved.metrics.count == 1)
    #expect(saved.metrics.keys.first == "\(testAccount.poolKey)|window:5h")
}

@Test func saveFailureDoesNotPreventDelivery() async {
    let store = MemoryStateStore(failSave: true)
    let delivery = FakeDelivery(status: .allowed)
    let coordinator = AlertCoordinator(store: store, delivery: delivery)
    await coordinator.process(
        configuredAccounts: [testAccount],
        reports: [testAccount: windowReport(72)],
        alertsEnabled: true
    )
    let delivered = await delivery.delivered
    #expect(delivered.count == 1)
}

@Test func deliveryFailureStillPersistsTransition() async {
    let store = MemoryStateStore()
    let delivery = FakeDelivery(status: .allowed, failDelivery: true)
    let coordinator = AlertCoordinator(store: store, delivery: delivery)
    await coordinator.process(
        configuredAccounts: [testAccount],
        reports: [testAccount: windowReport(72)],
        alertsEnabled: true
    )
    let saved = await store.document
    let key = "\(testAccount.poolKey)|window:5h"
    #expect(saved.metrics[key]?.episodeLevel == .warning)
}
```

Unsuccessful provider results are intentionally omitted from `reports`; the separate
`configuredAccounts` argument ensures omission preserves state while actual account
removal still prunes it.

- [ ] **Step 2: Run coordinator tests and verify failure**

Run:

```bash
swift test
```

Expected: compilation fails because `AlertCoordinator` does not exist.

- [ ] **Step 3: Implement the serialized coordinator**

Create:

```swift
import Foundation

public actor AlertCoordinator {
    private let store: any AlertStateStoring
    private let delivery: any NotificationDelivery

    public init(
        store: any AlertStateStoring,
        delivery: any NotificationDelivery
    ) {
        self.store = store
        self.delivery = delivery
    }

    public func process(
        configuredAccounts: [Account],
        reports: [Account: UsageReport],
        alertsEnabled: Bool,
        now: Date = .now
    ) async {
        var prior: AlertStateDocument
        do {
            prior = try await store.load()
        } catch {
            NSLog("alert state load failed: \(error)")
            prior = AlertStateDocument()
        }

        prior.prune(keepingAccountKeys: Set(configuredAccounts.map(\.poolKey)))
        let metrics = reports.flatMap { account, report in
            AlertNormalizer.metrics(for: account, report: report)
        }
        let evaluation = AlertEvaluator.evaluate(metrics: metrics, prior: prior)

        do {
            try await store.save(evaluation.state)
        } catch {
            NSLog("alert state save failed: \(error)")
        }

        guard alertsEnabled, !evaluation.events.isEmpty else { return }
        let notifications = AlertGrouper.group(evaluation.events, now: now)
        let status = await delivery.authorizationStatus()

        switch status {
        case .allowed:
            await deliver(notifications)
        case .denied:
            return
        case .notDetermined:
            let hasTrigger = evaluation.events.contains {
                $0.kind == .warning || $0.kind == .critical
            }
            guard hasTrigger else { return }
            do {
                if try await delivery.requestAuthorization() {
                    await deliver(notifications)
                }
            } catch {
                NSLog("notification authorization failed: \(error)")
            }
        }
    }

    private func deliver(_ notifications: [AlertNotification]) async {
        for notification in notifications {
            do {
                try await delivery.deliver(notification)
            } catch {
                NSLog("notification delivery failed: \(error)")
            }
        }
    }
}
```

- [ ] **Step 4: Run coordinator tests**

Run:

```bash
swift test
```

Expected: all authorization, disabled-state, failure, and pruning tests pass.

- [ ] **Step 5: Run the complete core suite**

Run:

```bash
swift test
```

Expected: all existing and new tests pass.

- [ ] **Step 6: Commit**

```bash
git add Sources/AccountTrayCore/AlertCoordinator.swift Tests/AccountTrayCoreTests/AlertCoordinatorTests.swift
git commit -m "feat: coordinate quota alert delivery"
```

### Task 7: Add the macOS Notification Adapter and Wire Refresh

**Files:**
- Create: `Sources/AccountTray/SystemNotificationDelivery.swift`
- Modify: `Sources/AccountTray/AppEnv.swift`
- Modify: `Sources/AccountTray/StatusModel.swift`
- Modify: `Sources/AccountTray/AppDelegate.swift`

- [ ] **Step 1: Add the test-safe alert-state URL**

Add to `AppEnv`:

```swift
static var alertStateURL: URL {
    if isUITesting {
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("accounttray-uitest-alert-state.json")
    }
    return FileManager.default
        .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("AccountTray/alert-state.json")
}
```

Also remove this file in `prepareForTestingIfNeeded()`:

```swift
try? FileManager.default.removeItem(at: alertStateURL)
```

- [ ] **Step 2: Implement the UserNotifications adapter**

Create:

```swift
import AppKit
import UserNotifications
import AccountTrayCore

final class SystemNotificationDelivery: NSObject, NotificationDelivery,
    UNUserNotificationCenterDelegate, @unchecked Sendable {
    private let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
        super.init()
        center.delegate = self
    }

    func authorizationStatus() async -> AlertAuthorizationStatus {
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .notDetermined: return .notDetermined
        case .denied: return .denied
        case .authorized, .provisional, .ephemeral: return .allowed
        @unknown default: return .denied
        }
    }

    func requestAuthorization() async throws -> Bool {
        try await center.requestAuthorization(options: [.alert, .sound])
    }

    func deliver(_ notification: AlertNotification) async throws {
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "\(notification.identifier)|\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try await center.add(request)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler:
            @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    static func openNotificationSettings() {
        let bundleID = Bundle.main.bundleIdentifier ?? "dev.corevector.accounttray"
        let raw = "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(bundleID)"
        if let url = URL(string: raw) {
            NSWorkspace.shared.open(url)
        }
    }
}
```

- [ ] **Step 3: Inject the adapter and coordinator into `StatusModel`**

Add published state and dependencies:

```swift
@Published var alertAuthorizationStatus: AlertAuthorizationStatus = .notDetermined

private let notificationDelivery: SystemNotificationDelivery
private let alertCoordinator: AlertCoordinator

init(notificationDelivery: SystemNotificationDelivery = SystemNotificationDelivery()) {
    self.notificationDelivery = notificationDelivery
    self.alertCoordinator = AlertCoordinator(
        store: JSONAlertStateStore(url: AppEnv.alertStateURL),
        delivery: notificationDelivery
    )
}
```

At the end of `refresh()`, after assigning reports and active accounts, build only
successful reports and process alerts:

```swift
let successful = results.reduce(into: [Account: UsageReport]()) { output, entry in
    if case .success(let report) = entry.value {
        output[entry.key] = report
    }
}
await alertCoordinator.process(
    configuredAccounts: config.accounts,
    reports: successful,
    alertsEnabled: config.alertsEnabled
)
alertAuthorizationStatus = await notificationDelivery.authorizationStatus()
```

Add:

```swift
func setAlertsEnabled(_ enabled: Bool) {
    config.alertsEnabled = enabled
    persist()
}

func refreshAlertAuthorizationStatus() {
    Task {
        alertAuthorizationStatus = await notificationDelivery.authorizationStatus()
    }
}

func openNotificationSettings() {
    SystemNotificationDelivery.openNotificationSettings()
}
```

- [ ] **Step 4: Ensure one retained adapter owns the notification-center delegate**

`StatusModel` already retains the adapter. In `AppDelegate.applicationDidFinishLaunching`,
refresh status after start:

```swift
model.start()
model.refreshAlertAuthorizationStatus()
setupStatusItem()
```

Do not create a second `SystemNotificationDelivery` in `AppDelegate`.

- [ ] **Step 5: Build both production and UI-test targets**

Run:

```bash
swift build
xcodegen generate
xcodebuild build -project AccountTray.xcodeproj -scheme AccountTrayUITestHost \
  -destination 'platform=macOS' CODE_SIGN_IDENTITY=-
```

Expected: both builds succeed with no Swift 6 isolation or Sendable errors.

- [ ] **Step 6: Commit**

```bash
git add Sources/AccountTray/SystemNotificationDelivery.swift Sources/AccountTray/AppEnv.swift Sources/AccountTray/StatusModel.swift Sources/AccountTray/AppDelegate.swift
git commit -m "feat: deliver macOS quota notifications"
```

### Task 8: Add Settings Controls and Authorization Status

**Files:**
- Modify: `Sources/AccountTray/SettingsView.swift`

- [ ] **Step 1: Add the alert settings section**

After the refresh interval controls and before launch-at-login, insert:

```swift
sectionLabel("NOTIFICATIONS")
VStack(alignment: .leading, spacing: 6) {
    Toggle(
        isOn: Binding(
            get: { model.config.alertsEnabled },
            set: { model.setAlertsEnabled($0) }
        )
    ) {
        Text("Quota alerts")
            .font(.system(size: 12.5))
            .foregroundStyle(t.text)
    }
    .toggleStyle(.switch)
    .accessibilityIdentifier("quotaAlertsToggle")

    HStack(spacing: 6) {
        Text(alertAuthorizationText)
            .font(.system(size: 10.5))
            .foregroundStyle(
                model.alertAuthorizationStatus == .denied ? t.amber : t.text3
            )
        if model.alertAuthorizationStatus == .denied {
            Button("Open Notification Settings") {
                model.openNotificationSettings()
            }
            .buttonStyle(.link)
            .font(.system(size: 10.5))
            .accessibilityIdentifier("openNotificationSettingsButton")
        }
    }
}
.padding(.horizontal, 14)
```

Add:

```swift
private var alertAuthorizationText: String {
    switch model.alertAuthorizationStatus {
    case .notDetermined: return "Permission will be requested when quota first runs low."
    case .allowed: return "Notifications allowed."
    case .denied: return "Notifications are blocked by macOS."
    }
}
```

Update `.onAppear`:

```swift
.onAppear {
    interval = Double(model.config.refreshIntervalSec)
    model.refreshAlertAuthorizationStatus()
}
```

- [ ] **Step 2: Build and inspect the Settings window**

Run:

```bash
swift build
./packaging/bundle.sh
open AccountTray.app
```

Expected manual checks:

- Settings shows one `Quota alerts` toggle.
- Toggling persists `alertsEnabled` in `~/.config/account-tray/config.json`.
- No permission prompt appears merely from enabling the toggle.
- Status text matches not-requested, allowed, or denied state.
- The denied-state button opens macOS Notification settings.

- [ ] **Step 3: Commit**

```bash
git add Sources/AccountTray/SettingsView.swift
git commit -m "feat: add quota alert settings"
```

### Task 9: Complete Release Verification

**Files:**
- Modify: `VERSION`

- [ ] **Step 1: Bump the release version**

Change `VERSION` from:

```text
1
```

to:

```text
2
```

- [ ] **Step 2: Run formatting and unfinished-code checks**

Run:

```bash
git diff --check
rg -n 'fatalError\\(' Sources Tests
```

Expected: `git diff --check` is silent. Any `fatalError` matches from the repository
must be pre-existing and unrelated; newly added alert files contain none.

- [ ] **Step 3: Run all automated verification**

Run:

```bash
swift test
swift build
xcodegen generate
xcodebuild build -project AccountTray.xcodeproj -scheme AccountTrayUITestHost \
  -destination 'platform=macOS' CODE_SIGN_IDENTITY=-
./packaging/bundle.sh
```

Expected: all unit tests pass, both app targets build, and packaging produces a
version-2 `AccountTray.app`.

- [ ] **Step 4: Exercise the notification state machine manually**

Use a temporary config and test provider fixtures or debugger-injected reports to
verify:

1. A 70% Claude/Codex window requests permission and then sends warning.
2. The same value on refresh sends nothing.
3. A rise to 90% sends one critical notification.
4. A reset to 10% or less sends one recovery notification.
5. Multiple low Gemini buckets produce one grouped notification.
6. DeepSeek zero balance sends critical; positive balance sends restored.
7. Disabling alerts suppresses delivery and re-enabling does not replay.
8. A failed provider fetch sends no quota or recovery notification.

- [ ] **Step 5: Commit the version bump**

```bash
git add VERSION
git commit -m "chore: bump version for quota notifications"
```

- [ ] **Step 6: Review the final branch**

Run:

```bash
git status --short
git log --oneline --decorate -10
git diff main...HEAD --stat
```

Expected: only intentional feature files and commits are present; the worktree is
clean in the isolated execution branch.

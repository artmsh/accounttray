import XCTest
import AccountTrayCore
@testable import AccountTray

/// The usage window's numbers survive a relaunch: the model reads the last scan's snapshot at
/// init, before any scan. Everything points into a `TestSandbox` — never `~/.config`, whose
/// real cache `StatsWindowTests` once rewrote (wiki: "app target tests hit the real home").
@MainActor
final class StatsModelPersistenceTests: XCTestCase {
    private var sandbox: TestSandbox!
    override func setUp() { super.setUp(); sandbox = TestSandbox() }
    override func tearDown() { sandbox = nil; super.tearDown() }

    private var summaryURL: URL { sandbox.root.appendingPathComponent("usage-stats-summary.json") }

    private func seedSnapshot(now: Date = Date()) {
        let start = Calendar.current.startOfDay(for: now)
        let old = start.addingTimeInterval(-90 * 86_400)
        let sessions = [
            SessionStat(cli: .claudeCode, id: "today", start: start.addingTimeInterval(1),
                        end: start.addingTimeInterval(2), tokens: TokenTotals(input: 5)),
            SessionStat(cli: .codex, id: "old", start: old, end: old.addingTimeInterval(60),
                        tokens: TokenTotals(input: 50)),
        ]
        UsageStatsSnapshot.build(from: sessions, pricing: PricingTable(), filesScanned: 2, now: now)
            .save(to: summaryURL)
    }

    func testPersistedSummaryIsShownBeforeAnyScan() {
        seedSnapshot()
        let model = sandbox.statsModel(summaryURL: summaryURL)
        XCTAssertEqual(model.state, .idle, "init must not scan")
        XCTAssertEqual(model.range, .all)
        XCTAssertEqual(model.summary?.total.tokens.input, 55)
        XCTAssertFalse(model.isUpdating)
    }

    func testRangeSwitchUsesSnapshotAndIsRemembered() {
        seedSnapshot()
        let store = StatsModel.RangeStore.memory()
        let model = sandbox.statsModel(summaryURL: summaryURL, rangeStore: store)
        model.select(.today)
        XCTAssertEqual(model.summary?.range, .today)
        XCTAssertEqual(model.summary?.total.tokens.input, 5)
        XCTAssertEqual(model.summary?.perCLI.map(\.cli), [.claudeCode])
        XCTAssertEqual(store.load(), "today")

        // A relaunch reopens on the remembered range.
        let relaunched = sandbox.statsModel(summaryURL: summaryURL, rangeStore: store)
        XCTAssertEqual(relaunched.range, .today)
        XCTAssertEqual(relaunched.summary?.total.tokens.input, 5)
    }

    func testUnknownStoredRangeFallsBackToAll() {
        let store = StatsModel.RangeStore.memory()
        store.save("fortnight")
        XCTAssertEqual(sandbox.statsModel(rangeStore: store).range, .all)
    }

    /// #32: after midnight the snapshot's "Today" is yesterday's. Picking Today must rescan
    /// instead of leaving the window on the no-logs placeholder.
    func testTodayFromAYesterdaySnapshotStartsARescan() async throws {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        seedSnapshot(now: yesterday)
        let model = sandbox.statsModel(summaryURL: summaryURL)
        XCTAssertEqual(model.range, .all)
        XCTAssertNotNil(model.summary)

        model.select(.today)
        XCTAssertTrue(model.isScanning, "picking Today on yesterday's snapshot did not rescan")
        for _ in 0..<300 where model.isScanning { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(model.isScanning)
        XCTAssertEqual(model.summary?.range, .today)
    }

    /// #32: the app outlives midnight. A model that finished its scan yesterday (state `.loaded`)
    /// must not reopen on yesterday's "Today": `loadIfNeeded()` drops it and rescans.
    func testReopeningALoadedModelAfterMidnightRescansToday() async throws {
        final class Clock: @unchecked Sendable { var date = Date() }
        let clock = Clock()
        clock.date = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        let store = StatsModel.RangeStore.memory()
        store.save("today")
        let model = sandbox.statsModel(summaryURL: summaryURL, rangeStore: store,
                                       now: { clock.date })
        model.loadIfNeeded()
        for _ in 0..<300 where model.isScanning { try await Task.sleep(nanoseconds: 10_000_000) }
        guard case .loaded = model.state else { return XCTFail("day-1 scan did not load") }
        XCTAssertEqual(model.summary?.range, .today)

        // Window closed, reopened the next day: `loadIfNeeded` alone must catch it.
        clock.date = Date()
        model.loadIfNeeded()
        XCTAssertTrue(model.isScanning, "reopening after midnight did not rescan")
        XCTAssertNil(model.summary, "yesterday's Today stayed on screen while rescanning")
        for _ in 0..<300 where model.isScanning { try await Task.sleep(nanoseconds: 10_000_000) }
        let saved = try XCTUnwrap(UsageStatsSnapshot.load(from: summaryURL))
        XCTAssertTrue(Calendar.current.isDateInToday(saved.generatedAt))
        XCTAssertEqual(model.summary?.range, .today)

        // Same day: a loaded model is left alone.
        model.loadIfNeeded()
        XCTAssertFalse(model.isScanning)
    }

    /// The background refresh replaces the persisted numbers and writes its own snapshot back.
    func testRefreshRewritesTheSnapshot() async throws {
        seedSnapshot()
        let model = sandbox.statsModel(summaryURL: summaryURL)
        model.loadIfNeeded()
        XCTAssertTrue(model.isUpdating, "old numbers stay on screen while rescanning")
        for _ in 0..<300 where model.isScanning { try await Task.sleep(nanoseconds: 10_000_000) }
        XCTAssertFalse(model.isScanning)
        // The sandbox has no log roots, so the fresh scan is empty — and it is what was saved.
        XCTAssertEqual(model.summary?.total.sessions, 0)
        let saved = try XCTUnwrap(UsageStatsSnapshot.load(from: summaryURL))
        XCTAssertEqual(saved.summary(for: .all)?.total.sessions, 0)
    }
}

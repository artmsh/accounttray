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

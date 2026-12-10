import Foundation
import Combine
import AccountTrayCore

/// Drives the global usage window: runs `UsageStatsScanner` off the main actor and publishes
/// the rolled-up summary for the selected range.
///
/// The first scan reads every transcript on disk (~3 GB / ~1 min here); later scans hit the
/// on-disk cache and finish in well under a second. Nothing runs at launch — the scan starts
/// when the window is first opened. Until it finishes the window shows the last scan's
/// numbers, persisted as a `UsageStatsSnapshot` (all ranges), so a relaunch is not a blank wait.
@MainActor
final class StatsModel: ObservableObject {
    enum State: Equatable {
        case idle
        case scanning(UsageStatsScanner.Progress?)
        case loaded(UsageStatsSummary)
    }

    /// Where the selected range is remembered. Injectable because `UserDefaults(suiteName:)` still
    /// writes a plist under the real `~/Library/Preferences`, so tests use `.none` or `.memory`.
    struct RangeStore {
        var load: () -> String?
        var save: (String) -> Void

        static let key = "usageStatsRange"
        static func userDefaults(_ d: UserDefaults = .standard) -> RangeStore {
            RangeStore(load: { d.string(forKey: key) }, save: { d.set($0, forKey: key) })
        }
        static var none: RangeStore { RangeStore(load: { nil }, save: { _ in }) }
        /// Process-local, for tests that assert the choice is remembered.
        static func memory() -> RangeStore {
            final class Box { var value: String? }
            let box = Box()
            return RangeStore(load: { box.value }, save: { box.value = $0 })
        }
        /// Unit tests never touch the real defaults domain.
        static var standard: RangeStore { AppEnv.isHermetic ? .none : .userDefaults() }
    }

    @Published private(set) var state: State = .idle
    /// Kept across refreshes so the window shows the previous numbers while rescanning.
    @Published private(set) var summary: UsageStatsSummary?
    @Published private(set) var range: UsageStatsRange

    /// Every range's summary from the last completed scan (or from the persisted snapshot).
    private var snapshot: UsageStatsSnapshot?

    private var task: Task<Void, Never>?
    private var cancelFlag: CancelFlag?

    /// A detached task does not inherit cancellation from the task that spawned it, so the
    /// scan is stopped through an explicit shared flag instead of `Task.isCancelled`.
    final class CancelFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        func cancel() { lock.lock(); cancelled = true; lock.unlock() }
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    }
    private let roots: UsageStatsScanner.Roots
    private let cacheURL: URL?
    private let pricingURL: URL?
    private let summaryURL: URL?
    private let rangeStore: RangeStore
    /// The clock "Today" is judged against. Injectable so tests can cross midnight.
    private let now: @Sendable () -> Date

    init(roots: UsageStatsScanner.Roots = AppEnv.statsRoots,
         cacheURL: URL? = StatsModel.defaultCacheURL,
         pricingURL: URL? = StatsModel.defaultPricingURL,
         summaryURL: URL? = StatsModel.defaultSummaryURL,
         rangeStore: RangeStore = .standard,
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.roots = roots
        self.cacheURL = cacheURL
        self.pricingURL = pricingURL
        self.summaryURL = summaryURL
        self.rangeStore = rangeStore
        self.now = now
        // An unknown stored value (a range since removed) falls back to the lifetime view.
        range = rangeStore.load().flatMap(UsageStatsRange.init(rawValue:)) ?? .all
        snapshot = UsageStatsSnapshot.load(from: summaryURL)
        summary = snapshot?.summary(for: range, now: now())
        // `state` stays `.idle` on purpose: the persisted numbers are shown, and
        // `loadIfNeeded()` still starts the refresh when the window opens.
    }

    static var defaultCacheURL: URL {
        AppEnv.configURL.deletingLastPathComponent().appendingPathComponent("usage-stats-cache.json")
    }
    /// The last scan's rolled-up summaries, read at launch (see `UsageStatsSnapshot`).
    static var defaultSummaryURL: URL {
        AppEnv.configURL.deletingLastPathComponent().appendingPathComponent("usage-stats-summary.json")
    }
    /// Optional user-supplied rates for models we can't price (see `PricingTable`).
    static var defaultPricingURL: URL {
        AppEnv.configURL.deletingLastPathComponent().appendingPathComponent("pricing.json")
    }

    var isScanning: Bool { if case .scanning = state { return true }; return false }
    /// Scanning with numbers already on screen: the window says "Updating…" instead of a count.
    var isUpdating: Bool { isScanning && summary != nil }

    /// Scan once; a second call while a scan is in flight is ignored. A loaded model is
    /// re-judged against now: the app outlives midnight, and a window reopened the next day
    /// must not show yesterday's totals under "Today".
    func loadIfNeeded() {
        switch state {
        case .scanning:
            return
        case .loaded:
            guard snapshot?.summary(for: range, now: now()) == nil else { return }
            summary = nil
            refresh()
        case .idle:
            refresh()
        }
    }

    /// Switch the displayed range. Every range is already rolled up in the snapshot, so this
    /// never rescans.
    func select(_ r: UsageStatsRange) {
        guard r != range else { return }
        range = r
        rangeStore.save(r.rawValue)
        summary = snapshot?.summary(for: r, now: now())
        if case .loaded = state, let summary { state = .loaded(summary) }
        // The snapshot cannot stand for this range (yesterday's "Today" after midnight): rescan
        // rather than show the no-logs placeholder.
        if summary == nil, !isScanning { refresh() }
    }

    func refresh() {
        cancelFlag?.cancel()
        task?.cancel()
        let flag = CancelFlag()
        cancelFlag = flag
        state = .scanning(nil)
        let roots = roots, cacheURL = cacheURL, pricingURL = pricingURL, summaryURL = summaryURL
        let now = now
        let report: @Sendable (UsageStatsScanner.Progress) -> Void = { [weak self] p in
            Task { @MainActor in self?.report(p) }
        }
        task = Task { [weak self] in
            let snapshot = await Task.detached(priority: .utility) { () -> UsageStatsSnapshot? in
                let pricing = PricingTable.load(overridesURL: pricingURL)
                let scanner = UsageStatsScanner(roots: roots, cacheURL: cacheURL, pricing: pricing)
                let r = scanner.scanSessions(isCancelled: { flag.isCancelled }, progress: report)
                // A cancelled pass is partial; it must not replace good numbers.
                guard r.completed else { return nil }
                let snapshot = UsageStatsSnapshot.build(from: r.sessions, pricing: pricing,
                                                        filesScanned: r.filesScanned,
                                                        reparsedFiles: r.reparsedFiles,
                                                        now: now())
                // Written here, off the main actor; a scan superseded meanwhile writes nothing.
                if !flag.isCancelled { snapshot.save(to: summaryURL) }
                return snapshot
            }.value
            guard !Task.isCancelled, !flag.isCancelled, let snapshot else { return }
            self?.apply(snapshot)
        }
    }

    private func apply(_ s: UsageStatsSnapshot) {
        snapshot = s
        // Judged as of the scan, not of now: a scan that straddled midnight still has a "Today"
        // (the day it was built on), and `select` rescans once that day is over.
        let summary = s.summary(for: range, now: s.generatedAt)
        self.summary = summary
        if let summary { state = .loaded(summary) } else { state = .idle }
    }

    private func report(_ p: UsageStatsScanner.Progress) {
        guard case .scanning = state else { return }
        state = .scanning(p)
    }
}

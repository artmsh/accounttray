import Foundation
import Combine
import AccountTrayCore

/// Drives the global usage window: runs `UsageStatsScanner` off the main actor and publishes
/// the rolled-up summary.
///
/// The first scan reads every transcript on disk (~3 GB / ~1 min here); later scans hit the
/// on-disk cache and finish in well under a second. Nothing runs at launch — the scan starts
/// when the window is first opened.
@MainActor
final class StatsModel: ObservableObject {
    enum State: Equatable {
        case idle
        case scanning(UsageStatsScanner.Progress?)
        case loaded(UsageStatsSummary)
    }

    @Published private(set) var state: State = .idle
    /// Kept across refreshes so the window shows the previous numbers while rescanning.
    @Published private(set) var summary: UsageStatsSummary?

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

    init(roots: UsageStatsScanner.Roots = .standard(),
         cacheURL: URL? = StatsModel.defaultCacheURL,
         pricingURL: URL? = StatsModel.defaultPricingURL) {
        self.roots = roots
        self.cacheURL = cacheURL
        self.pricingURL = pricingURL
    }

    static var defaultCacheURL: URL {
        AppEnv.configURL.deletingLastPathComponent().appendingPathComponent("usage-stats-cache.json")
    }
    /// Optional user-supplied rates for models we can't price (see `PricingTable`).
    static var defaultPricingURL: URL {
        AppEnv.configURL.deletingLastPathComponent().appendingPathComponent("pricing.json")
    }

    var isScanning: Bool { if case .scanning = state { return true }; return false }

    /// Scan once; a second call while a scan is in flight is ignored.
    func loadIfNeeded() {
        guard case .idle = state else { return }
        refresh()
    }

    func refresh() {
        cancelFlag?.cancel()
        task?.cancel()
        let flag = CancelFlag()
        cancelFlag = flag
        state = .scanning(nil)
        let roots = roots, cacheURL = cacheURL, pricingURL = pricingURL
        let report: @Sendable (UsageStatsScanner.Progress) -> Void = { [weak self] p in
            Task { @MainActor in self?.report(p) }
        }
        task = Task { [weak self] in
            let summary = await Task.detached(priority: .utility) { () -> UsageStatsSummary in
                let scanner = UsageStatsScanner(roots: roots, cacheURL: cacheURL,
                                                pricing: PricingTable.load(overridesURL: pricingURL))
                return scanner.scan(isCancelled: { flag.isCancelled }, progress: report)
            }.value
            guard !Task.isCancelled, !flag.isCancelled else { return }
            self?.summary = summary
            self?.state = .loaded(summary)
        }
    }

    private func report(_ p: UsageStatsScanner.Progress) {
        guard case .scanning = state else { return }
        state = .scanning(p)
    }
}

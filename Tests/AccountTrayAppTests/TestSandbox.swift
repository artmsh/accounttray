import Foundation
import AccountTrayCore
@testable import AccountTray

/// Everything a `StatusModel` or `AppDelegate` can reach, pointed at a throwaway directory, two
/// in-memory secret stores and a stub HTTP client. The app-target defaults are already hermetic
/// under `swift test` (see `AppEnv`); a test builds on this instead so it can see, and assert on,
/// the very stores and files the model writes.
@MainActor
final class TestSandbox {
    let root: URL
    /// The app pool (`AppEnv.secretStore` in production: the vault or the cached keychain).
    let poolStore = InMemorySecretStore()
    /// Provider-native items (`AppEnv.nativeStore` in production: the uncached keychain).
    let nativeStore = InMemorySecretStore()
    let http = StubHTTPClient()

    init() {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("accounttray-sandbox-\(UUID().uuidString)")
    }

    deinit { try? FileManager.default.removeItem(at: root) }

    var locations: NativeLocations { .sandbox(root) }
    var pool: KeychainPool { KeychainPool(store: poolStore) }

    /// `providers: nil` means the real registry, built by the model over this sandbox; `http`
    /// replaces the sandbox's stub for it and for active-account detection.
    func model(providers: [ProviderID: any Provider]? = [:], http: HTTPClient? = nil) -> StatusModel {
        StatusModel(secretStore: poolStore,
                    configURL: root.appendingPathComponent("config.json"),
                    providers: providers,
                    nativeStore: nativeStore,
                    locations: locations,
                    http: http ?? self.http,
                    alertStateURL: root.appendingPathComponent("alert-state.json"))
    }

    /// No roots and no cache; `summaryURL` is nil unless a test wants the persisted snapshot, and
    /// then it is a sandbox path.
    func statsModel(summaryURL: URL? = nil,
                    rangeStore: StatsModel.RangeStore = .none,
                    now: @escaping @Sendable () -> Date = { Date() }) -> StatsModel {
        StatsModel(roots: .init(claudeProjects: nil, codexSessions: nil, geminiTmp: nil),
                   cacheURL: nil, pricingURL: nil, summaryURL: summaryURL, rangeStore: rangeStore,
                   now: now)
    }

    /// Keys the delegate removed from its defaults — recorded, never applied to real defaults.
    private(set) var removedDefaults: [String] = []

    /// The snapshot updater's log, as the delegate reads it; absent until a test writes it.
    var updateLogURL: URL { root.appendingPathComponent("update.log") }

    func appDelegate() -> AppDelegate {
        AppDelegate(model: model(), statsModel: statsModel(),
                    removeDefault: { [weak self] in self?.removedDefaults.append($0) },
                    updateLogURL: updateLogURL)
    }
}

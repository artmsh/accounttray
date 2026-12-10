import Foundation
import AccountTrayCore
import Darwin

/// Test seam: when launched with `--uitesting`, the app uses an in-memory credential store
/// and a throwaway config file so XCUITest never touches the real Keychain, the real
/// `~/.config/account-tray/config.json`, or the real provider native locations.
///
/// The same holds inside `swift test`: every default below resolves to a throwaway location when
/// XCTest is loaded into the process. App-target tests construct `StatusModel` and `AppDelegate`,
/// and a default that reached the real vault, keychain or `/api/oauth/token` from there could
/// rotate a real Claude refresh token out from under Claude Code (#13). Tests still inject their
/// own stores; this is the backstop for the default nobody remembered to override.
enum AppEnv {
    static let isUITesting = CommandLine.arguments.contains("--uitesting")
        || Bundle.main.bundleIdentifier == "dev.corevector.accounttray.qa"

    /// The production app never links XCTest, so its presence is an unambiguous marker of a test
    /// process — unlike an environment variable, which `swift test` and Xcode set differently.
    static let isUnitTesting = NSClassFromString("XCTestCase") != nil

    static var isHermetic: Bool { isUITesting || isUnitTesting }

    /// Per-process scratch root for unit-test defaults, so parallel test processes never share a
    /// config file or a switch record.
    private static let unitTestDirectory = FileManager.default.temporaryDirectory
        .appendingPathComponent("accounttray-unittest-\(UUID().uuidString)", isDirectory: true)

    private static let unitTestRoot: URL = {
        // A Swift static outlives the test suites. Clean up once the process exits, after
        // every suite that uses the shared defaults has finished.
        atexit { try? FileManager.default.removeItem(at: AppEnv.unitTestDirectory) }
        return unitTestDirectory
    }()

    private static let uiTestRoot: URL = {
        if let path = ProcessInfo.processInfo.environment["ACCOUNTTRAY_TEST_HOME"], path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.temporaryDirectory
            .appendingPathComponent("accounttray-uitest-\(UUID().uuidString)", isDirectory: true)
    }()

    static var statsRoots: UsageStatsScanner.Roots {
        if isUnitTesting { return .standard(home: unitTestRoot) }
        if isUITesting { return .standard(home: uiTestRoot) }
        return .standard()
    }

    /// One shared in-memory store so pool/writer/detector all see the same data under test.
    static let memoryStore = InMemorySecretStore()

    /// Single real keychain, fronted by two different views below.
    private static let realKeychain = KeychainSecretStore()

    /// App-owned pool items (`dev.corevector.accounttray`): AccountTray is the sole writer, so the
    /// read-through cache stays coherent (every `set` updates it) and avoids redundant keychain hits.
    static let keychainStore = CachedSecretStore(realKeychain)

    /// A vault at `~/.config/account-tray/vault.json`, when one is configured. It replaces the
    /// keychain for the app's own credential pool — which is what makes the app stop prompting for
    /// keychain access to its own items after every unsigned rebuild. Provider-native items
    /// (`nativeStore`) are unaffected; they belong to other tools and stay where those tools put them.
    /// A configuration that exists but is half-written is reported, not ignored.
    static let vaultLoad: Result<VaultConfig?, Error> = isHermetic
        ? .success(nil)
        : Result { try VaultConfigLoader.load() }

    static let vault: VaultSecretStore? = {
        guard case .success(let cfg) = vaultLoad, let cfg else { return nil }
        return VaultSecretStore(config: cfg)
    }()

    /// A one-line description of the credential backend for the Settings pane: which store is in
    /// use, and — when it is the vault — whether it has answered yet.
    static var secretBackendSummary: String {
        if isHermetic { return isUITesting ? "In-memory (UI testing)" : "In-memory (unit testing)" }
        if case .failure(let err) = vaultLoad { return "Keychain — vault config ignored: \(err)" }
        guard let vault else { return "macOS Keychain" }
        let warning = VaultConfigLoader.isOverlyPermissive() ? " (config file is group/world-readable)" : ""
        switch vault.status {
        case .loading:            return "Vault — connecting…" + warning
        case .ready(let n):       return "Vault — \(n) item\(n == 1 ? "" : "s")" + warning
        case .failed(let reason): return "Vault — unavailable: \(reason)" + warning
        }
    }

    /// Store for the app's own credential pool: the vault when configured, the keychain otherwise.
    static var secretStore: SecretStore {
        if isHermetic { return memoryStore }
        return vault ?? keychainStore
    }

    /// Store for provider-native locations (e.g. the Claude CLI's "Claude Code-credentials" item).
    /// These are written by *external* tools and rotate independently, so they must be read live —
    /// caching them freezes the active-account marker (and a stale read could clobber `mcpOAuth` on
    /// a Claude switch). Uncached: reads hit the keychain every refresh. "Always Allow" does *not*
    /// persist for these — each owner save resets the partition list — so access goes through
    /// `/usr/bin/security`, as the owners' own does (`SecurityCLISecretStore`, #28).
    /// The vault cannot serve these: the item is the Claude CLI's, and the CLI reads it from the
    /// keychain and nowhere else.
    static let securityCLIStore = SecurityCLISecretStore()
    static var nativeStore: SecretStore { isHermetic ? memoryStore : securityCLIStore }

    /// Paths of the provider CLIs' own files and of AccountTray's switch record. Redirected under
    /// test for the same reason `nativeStore` is: a switch writes `~/.codex/auth.json` and the
    /// switch record, and detection reads `~/.claude.json`.
    static var nativeLocations: NativeLocations {
        if isUnitTesting { return .sandbox(unitTestRoot) }
        if isUITesting { return .sandbox(uiTestRoot) }
        return .standard
    }

    /// Tests that need provider responses inject a stub.
    static var http: HTTPClient { isHermetic ? OfflineHTTPClient() : URLSessionHTTPClient() }

    /// `nil` means `AlertStateStore`'s own default under Application Support.
    static var alertStateURL: URL? {
        isHermetic ? configURL.deletingLastPathComponent().appendingPathComponent("alert-state.json") : nil
    }

    /// One-time move of the pool out of the keychain and into the vault. Reads the keychain for
    /// accounts the vault does not have yet — which prompts once per account, the last time it
    /// ever will — and leaves the keychain items in place: they simply stop being read. Removing
    /// them is a deliberate act, not a side effect of enabling the vault.
    static func migrateToVaultIfNeeded(accounts: [Account]) {
        guard let vault, !accounts.isEmpty else { return }
        DispatchQueue.global(qos: .utility).async {
            do {
                let moved = try vault.migrate(accounts: accounts, from: keychainStore)
                if !moved.isEmpty {
                    NSLog("accounttray: moved %d credential(s) into the vault: %@",
                          moved.count, moved.joined(separator: ", "))
                }
            } catch {
                NSLog("accounttray: vault migration failed: %@", String(describing: error))
            }
        }
    }

    /// The snapshot updater's log, read for `UpdateLogHealth`. Nothing in the app writes it, but a
    /// test must still not see the real machine's updater state.
    static var updateLogURL: URL {
        if isUnitTesting { return unitTestRoot.appendingPathComponent("update.log") }
        return isUITesting
            ? uiTestRoot.appendingPathComponent("update.log")
            : UpdateLogHealth.defaultURL
    }

    static var configURL: URL {
        if isUnitTesting { return unitTestRoot.appendingPathComponent("config.json") }
        return isUITesting
            ? uiTestRoot.appendingPathComponent("config.json")
            : AppConfig.defaultURL
    }

    /// Seed the real menu-bar app for Beckon. The ordinary XCUITest host starts empty.
    static func seedUITestAccountsIfRequested() {
        guard isUITesting, CommandLine.arguments.contains("--uitesting-fixtures") else { return }
        let pool = KeychainPool(store: memoryStore)
        let ids = ["starter", "backup"]
        let accounts = ids.map { Account(provider: .codex, email: "\($0)@example.test") }
        do {
            for (account, id) in zip(accounts, ids) {
                let credential = CodexCred(accessToken: "fixture-\(id)", accountId: id,
                                           idToken: "fixture", refreshToken: "fixture", lastRefresh: "")
                try pool.save(.codex(credential), for: account)
                if id == "starter" {
                    try ActiveAccountWriter(secretStore: memoryStore, locations: nativeLocations)
                        .activateCodex(credential)
                }
            }
            try AppConfig(accounts: accounts, alertsEnabled: false).save(to: configURL)
        } catch {
            fatalError("Cannot seed AccountTray UI-test accounts: \(error)")
        }
    }
}

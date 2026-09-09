import Foundation
import AccountTrayCore

/// Test seam: when launched with `--uitesting`, the app uses an in-memory credential store
/// and a throwaway config file so XCUITest never touches the real Keychain, the real
/// `~/.config/account-tray/config.json`, or the real provider native locations.
enum AppEnv {
    static let isUITesting = CommandLine.arguments.contains("--uitesting")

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
    static let vaultLoad: Result<VaultConfig?, Error> = isUITesting
        ? .success(nil)
        : Result { try VaultConfigLoader.load() }

    static let vault: VaultSecretStore? = {
        guard case .success(let cfg) = vaultLoad, let cfg else { return nil }
        return VaultSecretStore(config: cfg)
    }()

    /// A one-line description of the credential backend for the Settings pane: which store is in
    /// use, and — when it is the vault — whether it has answered yet.
    static var secretBackendSummary: String {
        if isUITesting { return "In-memory (UI testing)" }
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
        if isUITesting { return memoryStore }
        return vault ?? keychainStore
    }

    /// Store for provider-native locations (e.g. the Claude CLI's "Claude Code-credentials" item).
    /// These are written by *external* tools and rotate independently, so they must be read live —
    /// caching them freezes the active-account marker (and a stale read could clobber `mcpOAuth` on
    /// a Claude switch). Uncached: reads hit the keychain every refresh; the OS keychain ACL
    /// ("Always Allow") handles prompt-avoidance persistently, which an in-process cache cannot.
    /// The vault cannot serve these: the item is the Claude CLI's, and the CLI reads it from the
    /// keychain and nowhere else.
    static var nativeStore: SecretStore { isUITesting ? memoryStore : realKeychain }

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

    static var configURL: URL {
        isUITesting
            ? FileManager.default.temporaryDirectory.appendingPathComponent("accounttray-uitest-config.json")
            : AppConfig.defaultURL
    }

    /// Start each UI-test run from a clean slate.
    static func prepareForTestingIfNeeded() {
        guard isUITesting else { return }
        try? FileManager.default.removeItem(at: configURL)
    }
}

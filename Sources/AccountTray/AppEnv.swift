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

    /// Store for the app's own credential pool — cached.
    static var secretStore: SecretStore { isUITesting ? memoryStore : keychainStore }

    /// Store for provider-native locations (e.g. the Claude CLI's "Claude Code-credentials" item).
    /// These are written by *external* tools and rotate independently, so they must be read live —
    /// caching them freezes the active-account marker (and a stale read could clobber `mcpOAuth` on
    /// a Claude switch). Uncached: reads hit the keychain every refresh; the OS keychain ACL
    /// ("Always Allow") handles prompt-avoidance persistently, which an in-process cache cannot.
    static var nativeStore: SecretStore { isUITesting ? memoryStore : realKeychain }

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

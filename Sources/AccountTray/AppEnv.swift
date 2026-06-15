import Foundation
import AccountTrayCore

/// Test seam: when launched with `--uitesting`, the app uses an in-memory credential store
/// and a throwaway config file so XCUITest never touches the real Keychain, the real
/// `~/.config/account-tray/config.json`, or the real provider native locations.
enum AppEnv {
    static let isUITesting = CommandLine.arguments.contains("--uitesting")

    /// One shared in-memory store so pool/writer/detector all see the same data under test.
    static let memoryStore = InMemorySecretStore()

    /// Shared real store (KeychainSecretStore is stateless), mirroring `memoryStore`.
    static let keychainStore = KeychainSecretStore()

    static var secretStore: SecretStore { isUITesting ? memoryStore : keychainStore }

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

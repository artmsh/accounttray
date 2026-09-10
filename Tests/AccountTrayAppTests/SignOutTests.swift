import XCTest
import AccountTrayCore
@testable import AccountTray

/// Sign-out has to remove the credential, not just the row. Driven over an in-memory secret store,
/// a throwaway config file and an empty provider registry: an app-target test inherits the real
/// dependencies otherwise, and `removeAccount` ends in a detached `Task { await refresh() }` that
/// outlives the assertions — with the defaults it would read the user's Keychain, rewrite their
/// real `~/.config/account-tray/config.json`, and make live API calls with the stub keys below.
@MainActor
final class SignOutTests: XCTestCase {
    private var configURL: URL!

    override func setUp() {
        super.setUp()
        configURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("signout-\(UUID().uuidString).json")
    }
    override func tearDown() {
        try? FileManager.default.removeItem(at: configURL)
        super.tearDown()
    }

    func testSignOutDeletesTheStoredCredential() throws {
        let store = InMemorySecretStore()
        let pool = KeychainPool(store: store)
        let gone = Account(provider: .anthropicAPI, email: "work")
        let kept = Account(provider: .openrouter, email: "ops")
        try pool.save(.apiKey("sk-gone"), for: gone)
        try pool.save(.apiKey("sk-kept"), for: kept)

        let model = StatusModel(secretStore: store, configURL: configURL,
                                providers: [:], nativeStore: store)
        model.config.accounts = [gone, kept]
        model.removeAccount(gone)

        XCTAssertEqual(model.config.accounts, [kept])
        XCTAssertNil(pool.load(for: gone), "signing out must not leave the credential in the pool")
        XCTAssertNotNil(pool.load(for: kept), "and must not touch any other account's")
    }

    /// The pool is keyed by (service, poolKey), so the delete cannot reach an item another tool
    /// owns — the Claude CLI's own keychain entry is a different service entirely.
    func testSignOutLeavesProviderNativeItemsAlone() throws {
        let store = InMemorySecretStore()
        let native = Data(#"{"claudeAiOauth":{"accessToken":"cli"}}"#.utf8)
        try store.set(native, service: "Claude Code-credentials", account: NSUserName())

        let acct = Account(provider: .claude, email: "a@b.com")
        let pool = KeychainPool(store: store)
        try pool.save(.apiKey("pool-copy"), for: acct)

        let model = StatusModel(secretStore: store, configURL: configURL,
                                providers: [:], nativeStore: store)
        model.config.accounts = [acct]
        model.removeAccount(acct)

        XCTAssertNil(pool.load(for: acct))
        XCTAssertEqual(store.get(service: "Claude Code-credentials", account: NSUserName()), native)
    }

    /// Sign-out is also what makes re-adding the same address ask for a fresh credential rather
    /// than resurrecting the one the user just removed.
    func testReAddingTheSameAccountDoesNotResurrectTheOldCredential() throws {
        let store = InMemorySecretStore()
        let pool = KeychainPool(store: store)
        let acct = Account(provider: .openaiAPI, email: "work")
        try pool.save(.apiKey("sk-old"), for: acct)

        let model = StatusModel(secretStore: store, configURL: configURL,
                                providers: [:], nativeStore: store)
        model.config.accounts = [acct]
        model.removeAccount(acct)
        model.addAccount(acct)

        XCTAssertNil(pool.load(for: acct))
    }
}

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

/// Sign-out deletes the credential, so both entry points ask first. These pin the request →
/// confirm/cancel state machine; the overlay itself is view code the popover renders from it.
@MainActor
final class SignOutConfirmTests: XCTestCase {
    private var configURL: URL!

    override func setUp() {
        super.setUp()
        configURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("signout-confirm-\(UUID().uuidString).json")
    }
    override func tearDown() {
        try? FileManager.default.removeItem(at: configURL)
        super.tearDown()
    }

    private func fixture() throws -> (StatusModel, KeychainPool, Account) {
        let store = InMemorySecretStore()
        let pool = KeychainPool(store: store)
        let a = Account(provider: .openrouter, email: "ops@example.com")
        try pool.save(.apiKey("or-secret"), for: a)
        let model = StatusModel(secretStore: store, configURL: configURL,
                                providers: [:], nativeStore: store)
        model.config.accounts = [a]
        return (model, pool, a)
    }

    func testRequestingSignOutRemovesNothingYet() throws {
        let (model, pool, a) = try fixture()
        model.requestSignOut(a)
        XCTAssertEqual(model.signOutTarget, a)
        XCTAssertEqual(model.config.accounts, [a])
        XCTAssertNotNil(pool.load(for: a))
    }

    func testCancellingLeavesTheCredentialInPlace() throws {
        let (model, pool, a) = try fixture()
        model.requestSignOut(a)
        model.cancelSignOut()
        XCTAssertNil(model.signOutTarget)
        XCTAssertEqual(model.config.accounts, [a])
        XCTAssertNotNil(pool.load(for: a))
    }

    func testConfirmingRemovesTheAccountAndItsCredential() throws {
        let (model, pool, a) = try fixture()
        model.requestSignOut(a)
        model.confirmSignOut()
        XCTAssertNil(model.signOutTarget)
        XCTAssertTrue(model.config.accounts.isEmpty)
        XCTAssertNil(pool.load(for: a))
    }

    /// Nothing to confirm must be a no-op, not a crash or a delete of some other row.
    func testConfirmingWithNoPendingTargetDoesNothing() throws {
        let (model, pool, a) = try fixture()
        model.confirmSignOut()
        XCTAssertEqual(model.config.accounts, [a])
        XCTAssertNotNil(pool.load(for: a))
    }
}

/// The pool is keyed by provider+email, so the account list must be too — otherwise the same
/// address can sit in the list twice under two labels, sharing one credential slot, and signing
/// out of one row deletes the other's credential.
@MainActor
final class AccountIdentityTests: XCTestCase {
    func testReAddingTheSameAddressUpdatesTheRowInsteadOfDuplicatingIt() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("identity-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = InMemorySecretStore()
        let model = StatusModel(secretStore: store, configURL: url,
                                providers: [:], nativeStore: store)

        model.addAccount(Account(provider: .openrouter, email: "ops@example.com", label: "old"))
        model.addAccount(Account(provider: .openrouter, email: "ops@example.com", label: "new"))

        XCTAssertEqual(model.config.accounts.count, 1)
        XCTAssertEqual(model.config.accounts.first?.label, "new")
    }

    func testTheSameEmailUnderADifferentProviderIsADistinctAccount() throws {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("identity-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = InMemorySecretStore()
        let model = StatusModel(secretStore: store, configURL: url,
                                providers: [:], nativeStore: store)

        model.addAccount(Account(provider: .openrouter, email: "same@example.com"))
        model.addAccount(Account(provider: .anthropicAPI, email: "same@example.com"))

        XCTAssertEqual(model.config.accounts.count, 2)
    }
}

/// Switching Codex must only replace its auth file. The model's switch writer is explicitly
/// scoped to the provider-native store passed to the model, never the app's global native store.
@MainActor
final class SwitchIsolationTests: XCTestCase {
    func testSwitchingCodexLeavesClaudeNativeCredentialIntact() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("switch-isolation-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let nativeStore = InMemorySecretStore()
        let claudeNative = Data(#"{"claudeAiOauth":{"accessToken":"claude-cli"}}"#.utf8)
        try nativeStore.set(claudeNative, service: "Claude Code-credentials", account: NSUserName())

        let codex = Account(provider: .codex, email: "codex@example.com")
        let pool = KeychainPool(store: nativeStore)
        try pool.save(.codex(CodexCred(accessToken: "access", accountId: "account",
                                       idToken: "id", refreshToken: "refresh", lastRefresh: "now")),
                      for: codex)
        let writer = ActiveAccountWriter(secretStore: nativeStore,
                                         codexAuthURL: root.appendingPathComponent(".codex/auth.json"))
        let model = StatusModel(secretStore: nativeStore,
                                configURL: root.appendingPathComponent("config.json"),
                                providers: [:], nativeStore: nativeStore, writer: writer)

        XCTAssertTrue(model.switchTo(codex))
        XCTAssertEqual(nativeStore.get(service: "Claude Code-credentials", account: NSUserName()), claudeNative)
    }
}

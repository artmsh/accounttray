import XCTest
import AccountTrayCore
@testable import AccountTray

/// A router-owned account (switchyard#186) whose token was refused is neither signed out nor
/// failing: the row says who refreshes it, quietly, and offers no "Sign in again". "Use" is offered
/// only when switchyard is configured, and then installs a delegation (dk 1108).
@MainActor
final class RouterOwnedRowTests: XCTestCase {
    private let configURL = FileManager.default.temporaryDirectory
        .appendingPathComponent("router-owned-\(UUID().uuidString).json")

    override func tearDown() {
        try? FileManager.default.removeItem(at: configURL)
        super.tearDown()
    }

    private let owned = Account(provider: .codex, email: "a@x", refreshedBy: Account.switchyard)

    func testRefusedRouterOwnedTokenReadsAsRouterOwned() {
        let vm = RowVM(account: owned,
                       result: .failure(RouterOwnedTokenRefused(owner: "switchyard", status: 401)))
        XCTAssertEqual(vm.kind, .routerOwned)
        XCTAssertEqual(RowVM.routerOwnedText("switchyard"), "refreshed by switchyard · usage unavailable here")
        XCTAssertFalse(RowVM.routerOwnedHelp("switchyard").localizedCaseInsensitiveContains("sign in"))
    }

    /// A real sign-out on the same account still asks for a sign-in.
    func testOtherCodexFailuresAreUnchanged() {
        XCTAssertEqual(RowVM(account: owned, result: .failure(CodexProvider.ProviderError.refreshRejected(400))).kind,
                       .needsLogin)
    }

    private func model() -> StatusModel {
        let store = InMemorySecretStore()
        return StatusModel(secretStore: store, configURL: configURL, providers: [:], nativeStore: store)
    }

    func testRouterOwnedCodexIsNotSwitchableWithoutSwitchyard() {
        let m = model()
        XCTAssertFalse(m.canSwitch(owned))
        XCTAssertTrue(m.canSwitch(Account(provider: .codex, email: "a@x")))
        m.config.accounts = [owned]
        m.requestSwitch(owned)
        XCTAssertNil(m.confirmTarget)
    }

    /// With switchyard configured, "Use" comes back for a router-owned Codex account: it installs a
    /// switchyard delegation (dk 1108). Antigravity is still not switchable.
    func testRouterOwnedCodexIsSwitchableWithSwitchyardConfigured() {
        let m = model()
        m.config.switchyard = SwitchyardSettings(url: "https://sy.test")
        XCTAssertTrue(m.canSwitch(owned))
        XCTAssertFalse(m.canSwitch(Account(provider: .gemini, email: "a@x", refreshedBy: Account.switchyard)))
        m.config.switchyard = SwitchyardSettings(url: " ")
        XCTAssertFalse(m.canSwitch(owned))
    }

    /// End to end through the model: config.json names switchyard, the pool holds the router's
    /// spent real pair, and "Use" installs a freshly minted delegation, never the real pair.
    func testUseOnARouterOwnedCodexAccountInstallsADelegation() async throws {
        let sandbox = TestSandbox()
        let keyFile = sandbox.root.appendingPathComponent("key")
        try FileManager.default.createDirectory(at: sandbox.root, withIntermediateDirectories: true)
        try Data("k\n".utf8).write(to: keyFile)
        try AppConfig(accounts: [owned], switchyard: SwitchyardSettings(url: "https://sy.test",
                                                                        delegationKeyFile: keyFile.path))
            .save(to: sandbox.root.appendingPathComponent("config.json"))
        try sandbox.pool.save(.codex(CodexCred(accessToken: "at", accountId: "acct-1", idToken: "id",
                                               refreshToken: "rt-spent", lastRefresh: "")), for: owned)
        let surrogate = "sycdx_" + String(repeating: "B", count: 43)
        sandbox.http.responses["https://sy.test/codex/accounts.json"] = .init(status: 200,
            body: Data(#"[{"id":31,"email":"a@x","enabled":true,"grant_dead":false}]"#.utf8))
        sandbox.http.responses["https://sy.test/codex/accounts/31/delegations"] = .init(status: 201,
            body: Data(#"{"OPENAI_API_KEY":null,"tokens":{"id_token":"id","access_token":"at-r","refresh_token":"\#(surrogate)","account_id":"acct-1"},"last_refresh":"2026-12-01T00:00:00Z"}"#.utf8))
        let m = sandbox.model()
        XCTAssertTrue(m.reloadConfig())
        m.requestSwitch(owned)
        XCTAssertEqual(m.confirmTarget, owned)
        let switched = await m.switchTo(owned)
        XCTAssertTrue(switched)
        let installed = try CodexAuthFile.parse(Data(contentsOf: sandbox.locations.codexAuthURL))
        XCTAssertEqual(installed.refreshToken, surrogate)
        XCTAssertEqual(installed.accessToken, "at-r")
        XCTAssertFalse(sandbox.http.seen.contains { $0.contains("auth.openai.com") })
    }

    func testARouterRefusalShowsTheRoutersReasonQuietly() {
        let vm = RowVM(account: owned, result: .failure(RouterDelegationRefused(reason: "delegation revoked")))
        XCTAssertEqual(vm.kind, .routerOwned)
        XCTAssertEqual(vm.routerReason, "delegation revoked")
        XCTAssertEqual(RowVM.routerRefusedText("switchyard", reason: "delegation revoked"), "switchyard: delegation revoked")
        XCTAssertFalse(RowVM.routerRefusedHelp("switchyard", reason: "x").localizedCaseInsensitiveContains("sign in again"))
        XCTAssertNil(RowVM(account: owned, result: .failure(RouterOwnedTokenRefused(owner: "switchyard", status: 401))).routerReason)
    }

    func testSettingTheMarkerPersistsByPoolKey() throws {
        let m = model()
        let plain = Account(provider: .codex, email: "a@x")
        m.config.accounts = [plain]
        m.setRefreshedBySwitchyard(true, for: plain)
        XCTAssertEqual(m.config.accounts, [owned])
        XCTAssertEqual(try AppConfig.load(from: configURL).accounts, [owned])
        m.setRefreshedBySwitchyard(false, for: owned)
        XCTAssertEqual(try AppConfig.load(from: configURL).accounts, [plain])
    }

    func testTheMarkerIsOfferedOnlyWhereSwitchyardImports() {
        let m = model()
        let claude = Account(provider: .claude, email: "c@x")
        m.config.accounts = [claude]
        m.setRefreshedBySwitchyard(true, for: claude)
        XCTAssertFalse(m.config.accounts[0].isRouterOwned)
    }

    /// A "Use" confirmation staged before the mark went on holds the unmarked copy. Neither the
    /// stale confirmation nor a direct `switchTo` with that copy may install the router's grant.
    func testAStaleUnmarkedCopyCannotSwitchAfterMarking() async throws {
        let sandbox = TestSandbox()
        let plain = Account(provider: .codex, email: "a@x")
        try sandbox.pool.save(.codex(CodexCred(accessToken: "at", accountId: "acct-1", idToken: "id",
                                               refreshToken: "rt-spent", lastRefresh: "")), for: plain)
        let m = sandbox.model()
        m.config.accounts = [plain]
        m.requestSwitch(plain)
        XCTAssertEqual(m.confirmTarget, plain)
        m.setRefreshedBySwitchyard(true, for: plain)
        XCTAssertNil(m.confirmTarget, "the staged switch must be dropped")
        let switched = await m.switchTo(plain)
        XCTAssertFalse(switched)
        XCTAssertFalse(FileManager.default.fileExists(atPath: sandbox.locations.codexAuthURL.path),
                       "the router's spent refresh token was installed into auth.json")
    }

    /// A stale copy still signs the row out: removal goes by `poolKey`.
    func testRemovingAStaleCopyRemovesTheRow() {
        let m = model()
        let plain = Account(provider: .codex, email: "a@x")
        m.config.accounts = [plain]
        m.setRefreshedBySwitchyard(true, for: plain)
        m.removeAccount(plain)
        XCTAssertTrue(m.config.accounts.isEmpty)
    }

    /// Signing in again replaces the credential, not the marker.
    func testSigningInAgainKeepsTheMarker() {
        let m = model()
        m.config.accounts = [owned]
        m.addAccount(Account(provider: .codex, email: "a@x"))
        XCTAssertEqual(m.config.accounts, [owned])
    }
}

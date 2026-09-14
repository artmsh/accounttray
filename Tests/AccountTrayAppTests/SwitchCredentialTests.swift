import XCTest
import AccountTrayCore
@testable import AccountTray

/// #13: after a Claude "Use", AccountTray's pool copy and Claude Code's keychain item hold the same
/// OAuth grant. Any later refresh — the one every switch ends in, a Codex switch included — must
/// not leave Claude Code holding a refresh token the server has already spent.
///
/// Driven through the real `StatusModel` over a `TestSandbox` and a `FakeClaudeOAuthServer`, which
/// revokes a grant whose spent refresh token is presented again, so a stale exchange shows up as a
/// dead token rather than depending on how lenient the real server happens to be.
@MainActor
final class SwitchCredentialTests: XCTestCase {
    private var sandbox: TestSandbox!
    private var server: FakeClaudeOAuthServer!
    private let claude = Account(provider: .claude, email: "cl@example.com")
    private let codex = Account(provider: .codex, email: "cx@example.com")

    override func setUp() {
        super.setUp()
        sandbox = TestSandbox()
        server = FakeClaudeOAuthServer()
    }
    override func tearDown() { sandbox = nil; server = nil; super.tearDown() }

    private var nowMs: Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    private func nativeClaude() throws -> ClaudeCred {
        let loc = sandbox.locations
        let blob = try XCTUnwrap(sandbox.nativeStore.get(service: loc.claudeService, account: loc.claudeAccount))
        return try XCTUnwrap(ClaudeMerge.extractCred(from: blob))
    }

    private func pooledClaude() throws -> ClaudeCred {
        guard case .claude(let c)? = sandbox.pool.load(for: claude) else {
            XCTFail("no Claude credential in the pool"); throw CancellationError()
        }
        return c
    }

    private func claudeProvider() -> ClaudeProvider {
        ClaudeProvider(http: server, pool: sandbox.pool, nativeStore: sandbox.nativeStore,
                       locations: sandbox.locations)
    }

    /// The issue's repro: an expired pool copy that shares its refresh token with Claude Code, then
    /// a Codex switch and the refresh it triggers.
    func testCodexSwitchThenRefreshLeavesClaudeCodeWithALiveRefreshToken() async throws {
        let shared = server.login(email: claude.email, expiresAt: nowMs - 60_000)
        try sandbox.pool.save(.claude(shared), for: claude)
        try sandbox.pool.save(.codex(CodexCred(accessToken: "cx-at", accountId: "cx-acc", idToken: "cx-id",
                                               refreshToken: "cx-rt", lastRefresh: "2026-09-14T00:00:00Z")),
                              for: codex)
        try ActiveAccountWriter(secretStore: sandbox.nativeStore, locations: sandbox.locations)
            .activateClaude(shared, email: claude.email)

        let model = sandbox.model(providers: [.claude: claudeProvider()])
        model.config.accounts = [claude, codex]
        let switched = await model.switchTo(codex)
        XCTAssertTrue(switched)
        await model.refresh()

        let native = try nativeClaude()
        XCTAssertTrue(server.isLive(refreshToken: native.refreshToken),
                      "Claude Code was left holding a refresh token the server no longer accepts")
        XCTAssertEqual(try pooledClaude().refreshToken, native.refreshToken,
                       "pool and Claude Code must still share one grant")
        XCTAssertEqual(server.reuses, [], "a spent refresh token was presented again")
        if case .failure(let error)? = model.reports[claude] {
            XCTFail("Claude row failed: \(error)")
        }
    }

    /// Codex rotates the refresh token in its own auth.json and rejects a spent one. "Use" another
    /// account and back again must install the token Codex rotated, not the one the pool was given
    /// at login.
    func testSwitchingBackToACodexAccountInstallsTheTokenCodexRotated() async throws {
        let other = Account(provider: .codex, email: "cx2@example.com")
        func cred(_ acc: String, _ rt: String) -> CodexCred {
            CodexCred(accessToken: "at-\(rt)", accountId: acc, idToken: "id", refreshToken: rt,
                      lastRefresh: "2026-09-14T00:00:00Z")
        }
        try sandbox.pool.save(.codex(cred("acc-1", "rt-1")), for: codex)
        try sandbox.pool.save(.codex(cred("acc-2", "rt-2")), for: other)
        let authURL = sandbox.locations.codexAuthURL
        try AtomicFile.write(CodexAuthFile.serialize(cred("acc-1", "rt-1-rotated-by-codex")), to: authURL)

        let model = sandbox.model()
        model.config.accounts = [codex, other]
        let away = await model.switchTo(other)
        let back = await model.switchTo(codex)

        XCTAssertTrue(away && back)
        XCTAssertEqual(try CodexAuthFile.parse(Data(contentsOf: authURL)).refreshToken, "rt-1-rotated-by-codex")
    }

    /// The model's own registry — what production builds — refreshes into the pool store the
    /// model was given (`AppEnv.secretStore` in the app), not into a store of its own.
    func testTheDefaultRegistryRefreshesIntoTheModelsPoolStore() async throws {
        let own = server.login(email: claude.email, expiresAt: nowMs - 60_000)
        try sandbox.pool.save(.claude(own), for: claude)

        let model = sandbox.model(providers: nil, http: server)
        model.config.accounts = [claude]
        await model.refresh()

        let stored = try pooledClaude()
        XCTAssertNotEqual(stored.refreshToken, own.refreshToken)
        XCTAssertTrue(server.isLive(refreshToken: stored.refreshToken))
        guard case .success? = model.reports[claude] else {
            return XCTFail("Claude row did not report: \(String(describing: model.reports[claude]))")
        }
    }
}

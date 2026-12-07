import Testing
import Foundation
@testable import AccountTrayCore

/// `SwitchyardBroker` against a real switchyard (dk 1107), not a stub of it: the wire format is
/// the router's, so it is checked there. Skipped unless `ACCOUNTTRAY_SWITCHYARD_IT_URL` names a
/// router seeded for it, and `ACCOUNTTRAY_SWITCHYARD_IT_KEY_FILE` a file holding its
/// `CODEX_DELEGATION_KEY` (with a trailing newline, as an editor writes it). The router must hold
/// three Codex accounts whose grants refresh at a loopback stand-in:
///
/// - `main@test.invalid` (ChatGPT account `acct-main`), a grant with an id token;
/// - `noid@test.invalid`, a grant without one;
/// - `flaky@test.invalid`, whose access token expires within 900 s and whose refresh the
///   stand-in answers 500, so a broker exchange is the router's `503 temporarily_unavailable`.
///
/// Never point it at a production router: it mints and revokes delegations there.
private let env = ProcessInfo.processInfo.environment
private let itURL = env["ACCOUNTTRAY_SWITCHYARD_IT_URL"]
private let itKeyFile = env["ACCOUNTTRAY_SWITCHYARD_IT_KEY_FILE"]

/// The real client, with every request AccountTray sends recorded.
private final class Recording: HTTPClient, @unchecked Sendable {
    let inner = URLSessionHTTPClient()
    private let lock = NSLock()
    private var _urls: [String] = []
    var urls: [String] { lock.withLock { _urls } }
    func send(_ req: HTTPRequest) async throws -> (Data, Int) {
        lock.withLock { _urls.append(req.method + " " + req.url.absoluteString) }
        return try await inner.send(req)
    }
}

private func account(_ name: String) -> Account {
    Account(provider: .codex, email: "\(name)@test.invalid", refreshedBy: Account.switchyard)
}

@Suite(.enabled(if: itURL != nil && itKeyFile != nil, "set ACCOUNTTRAY_SWITCHYARD_IT_URL and _KEY_FILE"), .serialized)
struct SwitchyardIntegrationTests {
    fileprivate let http = Recording()
    var broker: SwitchyardBroker {
        SwitchyardBroker(settings: SwitchyardSettings(url: itURL ?? "", delegationKeyFile: itKeyFile), http: http)
    }

    /// AccountTray itself never asks the revoke door anything.
    func expectNoRevoke() {
        #expect(!http.urls.contains { $0.contains("/codex/oauth/revoke") }, "\(http.urls)")
    }

    @Test func accountsJSONFindsTheAccountByEmail() async throws {
        let base = try #require(SwitchyardSettings(url: itURL ?? "").baseURL)
        let (data, status) = try await http.send(HTTPRequest(method: "GET", url: base.appendingPathComponent("codex/accounts.json")))
        #expect(status == 200)
        let rows = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
        let main = try #require(rows.first { ($0["email"] as? String) == "main@test.invalid" })
        #expect(Set(main.keys) == ["id", "email", "label", "enabled", "grant_dead"])
        let id = try await broker.routerAccountID(email: "MAIN@test.invalid", base: base)
        #expect(id == "\(main["id"]!)")
        await #expect(throws: RouterDelegationRefused(reason: "no switchyard Codex account for nobody@test.invalid")) {
            _ = try await broker.routerAccountID(email: "nobody@test.invalid", base: base)
        }
    }

    @Test func mintExchangeAndRevoke() async throws {
        let b = broker
        #expect(b.holder.hasPrefix("accounttray@") && b.holder.count <= 64)
        let cred = try await b.mint(for: account("main"))   // the label and the key file as written
        #expect(SwitchyardBroker.isDelegated(cred) && cred.refreshToken.count == 49)
        #expect(cred.accountId == "acct-main")
        #expect(cred.idToken.split(separator: ".").count == 3)
        #expect(cred.lastRefresh.hasSuffix("Z"))
        let pool = KeychainPool(store: InMemorySecretStore())
        try pool.save(.codex(cred), for: account("main"))
        #expect(pool.load(for: account("main")) == .codex(cred))

        let fresh = try await b.refresh(cred, account: account("main"), reason: .proactiveExpiry)
        #expect(!fresh.accessToken.isEmpty && fresh.refreshToken == cred.refreshToken)
        #expect(fresh.accountId == cred.accountId && !fresh.idToken.isEmpty)
        let recovered = try await b.refresh(cred, account: account("main"), reason: .unauthorizedRecovery)
        #expect(recovered.refreshToken == cred.refreshToken)

        // The holder's own revoke (as `codex logout` sends it), outside AccountTray's client.
        var revoke = URLRequest(url: URL(string: (itURL ?? "") + "/codex/oauth/revoke")!)
        revoke.httpMethod = "POST"
        revoke.setValue("application/json", forHTTPHeaderField: "Content-Type")
        revoke.httpBody = try JSONSerialization.data(withJSONObject: ["token": cred.refreshToken])
        let (_, response) = try await URLSession.shared.data(for: revoke)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)

        do {
            _ = try await b.refresh(cred, account: account("main"), reason: .proactiveExpiry)
            Issue.record("a revoked delegation still refreshed")
        } catch let e as RouterDelegationRefused {
            #expect(e.reason.contains("revoked"), "\(e.reason)")
        }
        do {
            _ = try await b.refresh(CodexCred(accessToken: "a", accountId: "x", idToken: "",
                                              refreshToken: "sycdx_" + String(repeating: "Z", count: 43), lastRefresh: ""),
                                    account: account("main"), reason: .proactiveExpiry)
            Issue.record("an unknown surrogate refreshed")
        } catch let e as RouterDelegationRefused {
            #expect(e.reason.contains("unknown"), "\(e.reason)")
        }
        expectNoRevoke()
    }

    /// A grant without an id token: the 201 omits it, the pool takes it anyway, and "Use" installs
    /// an `auth.json` that parses back.
    @Test func aDelegationWithoutAnIdTokenIsStoredAndInstalled() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("sy-it-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let b = broker
        let pool = KeychainPool(store: InMemorySecretStore())
        let p = CodexProvider(usageStore: CodexUsageStore(dbPath: "/nonexistent/logs_2.sqlite"), http: http,
                              authURL: URL(fileURLWithPath: "/nonexistent/auth.json"), pool: pool, broker: b)
        let minted = try #require(try await p.mintMissingCredential(for: account("noid")))
        guard case .codex(let c) = minted else { Issue.record("not a Codex credential"); return }
        #expect(SwitchyardBroker.isDelegated(c) && c.idToken.isEmpty && c.accountId == "acct-noid")
        #expect(pool.load(for: account("noid")) == minted)
        let s = AccountSwitcher(pool: pool, nativeStore: InMemorySecretStore(), locations: .sandbox(root), http: http, broker: b)
        try await s.activate(account("noid"), candidates: [account("noid")])
        let installed = try CodexAuthFile.parse(Data(contentsOf: NativeLocations.sandbox(root).codexAuthURL))
        #expect(installed == c)
        let fresh = try await b.refresh(c, account: account("noid"), reason: .proactiveExpiry)
        #expect(fresh.refreshToken == c.refreshToken && fresh.idToken.isEmpty)
        expectNoRevoke()
    }

    /// The router could not refresh its own grant: transient, not a refusal of the delegation.
    @Test func aRouterThatCannotRefreshIsTransient() async throws {
        let b = broker
        let cred = try await b.mint(for: account("flaky"))
        await #expect(throws: HTTPStatusError(status: 503)) {
            _ = try await b.refresh(cred, account: account("flaky"), reason: .proactiveExpiry)
        }
        #expect(!FetchFailure.needsLogin(HTTPStatusError(status: 503)))
        expectNoRevoke()
    }
}

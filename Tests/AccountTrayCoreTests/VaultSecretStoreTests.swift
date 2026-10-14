import Testing
import Foundation
@testable import AccountTrayCore

/// A Vaultwarden that lives in this process: it derives the same keys the real one would, stores
/// EncStrings, and answers the four endpoints the app uses. Encrypting for real is the point —
/// a stub that handed back plaintext would pass while the client's crypto was wrong, which is the
/// only part of this that a wrong answer makes unrecoverable.
private final class FakeVaultwarden: BlockingHTTP, @unchecked Sendable {
    let email: String
    let password: String
    let iterations = 5_000          // real vaults use 600k; tests do not need the wall-clock
    let vaultKey: BitwardenCrypto.VaultKey
    private let protectedKey: String
    private let lock = NSLock()

    private(set) var ciphers: [String: [String: Any]] = [:]   // id -> cipher JSON
    private(set) var syncCount = 0
    private(set) var loginCount = 0
    /// The account's server-side id: the `sub` of every access token, and what Vaultwarden ≥ 1.35
    /// requires as `encryptedFor` on every cipher write.
    let userID = UUID().uuidString.lowercased()
    /// Set to a status to make the *next* authorized call fail with it, once.
    var failNextAuthorizedWith: Int?

    init(email: String, password: String) throws {
        self.email = email
        self.password = password
        let master = try BitwardenCrypto.masterKey(password: password, email: email, iterations: iterations)
        let symmetric = BitwardenCrypto.randomBytes(64)
        self.vaultKey = .init(enc: symmetric.prefix(32), mac: symmetric.suffix(32))
        self.protectedKey = try BitwardenCrypto.seal(symmetric, key: BitwardenCrypto.stretch(master))
    }

    /// A cipher as the server would return it, from plaintext the test supplies.
    func seed(name: String, value: Data) throws {
        let id = UUID().uuidString
        lock.lock(); defer { lock.unlock() }
        ciphers[id] = ["id": id, "type": 1,
                       "name": try BitwardenCrypto.seal(Data(name.utf8), key: vaultKey),
                       "login": ["password": try BitwardenCrypto.seal(value, key: vaultKey)]]
    }

    func plaintext(name: String) -> Data? {
        lock.lock(); defer { lock.unlock() }
        for c in ciphers.values {
            guard c["deletedDate"] == nil,
                  let n = try? BitwardenCrypto.open(c["name"] as! String, key: vaultKey),
                  String(data: n, encoding: .utf8) == name,
                  let login = c["login"] as? [String: Any], let p = login["password"] as? String
            else { continue }
            return try? BitwardenCrypto.open(p, key: vaultKey)
        }
        return nil
    }

    func send(_ req: HTTPRequest) throws -> (Data, Int) {
        let path = req.url.path + (req.url.query.map { "?\($0)" } ?? "")
        func json(_ o: Any) throws -> (Data, Int) { (try JSONSerialization.data(withJSONObject: o), 200) }

        if path.hasSuffix("/accounts/prelogin") {
            return try json(["kdf": 0, "kdfIterations": iterations])
        }
        if path == "/identity/connect/token" {
            lock.lock(); loginCount += 1; lock.unlock()
            let form = String(data: req.body ?? Data(), encoding: .utf8) ?? ""
            let master = try BitwardenCrypto.masterKey(password: password, email: email, iterations: iterations)
            let expected = try BitwardenCrypto.passwordHash(masterKey: master, password: password)
            guard form.contains("password=\(expected.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!)")
                    || form.contains(expected.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(.init(charactersIn: "-._~")))!)
            else { return (Data(#"{"error":"invalid_grant"}"#.utf8), 400) }
            // A real access token is a JWT whose `sub` is the user id.
            let claims = try JSONSerialization.data(withJSONObject: ["sub": userID, "n": loginCount])
            let b64 = claims.base64EncodedString().replacingOccurrences(of: "=", with: "")
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            return try json(["access_token": "hdr.\(b64).sig", "Key": protectedKey])
        }

        guard req.headers["Authorization"]?.hasPrefix("Bearer ") == true else { return (Data(), 401) }
        if let status = failNextAuthorizedWith {
            failNextAuthorizedWith = nil
            return (Data("boom".utf8), status)
        }

        // Vaultwarden 1.37's CipherData has a non-optional `encryptedFor`: a write without it
        // fails to deserialize and Rocket answers 422 before the handler runs.
        let isCipherWrite = (path == "/api/ciphers" && req.method == "POST")
            || (path.hasPrefix("/api/ciphers/") && !path.hasSuffix("/delete") && req.method == "PUT")
        if isCipherWrite {
            let body = (try? JSONSerialization.jsonObject(with: req.body ?? Data())) as? [String: Any]
            guard let who = body?["encryptedFor"] as? String else {
                return (Data(#"{"error":{"code":422,"reason":"Unprocessable Entity"}}"#.utf8), 422)
            }
            guard who == userID else { return (Data(#"{"message":"Invalid user cipher"}"#.utf8), 422) }
        }

        if path.hasPrefix("/api/sync") {
            lock.lock(); let all = Array(ciphers.values); syncCount += 1; lock.unlock()
            return try json(["ciphers": all])
        }
        if path == "/api/ciphers", req.method == "POST" {
            let body = try JSONSerialization.jsonObject(with: req.body ?? Data()) as! [String: Any]
            let id = UUID().uuidString
            var cipher = body; cipher["id"] = id
            lock.lock(); ciphers[id] = cipher; lock.unlock()
            return try json(cipher)
        }
        if path.hasPrefix("/api/ciphers/"), path.hasSuffix("/delete"), req.method == "PUT" {
            let id = String(path.dropFirst("/api/ciphers/".count).dropLast("/delete".count))
            lock.lock(); ciphers[id]?["deletedDate"] = "2026-01-01T00:00:00Z"; lock.unlock()
            return (Data(), 200)
        }
        if path.hasPrefix("/api/ciphers/"), req.method == "PUT" {
            let id = String(path.dropFirst("/api/ciphers/".count))
            var cipher = try JSONSerialization.jsonObject(with: req.body ?? Data()) as! [String: Any]
            cipher["id"] = id
            lock.lock(); ciphers[id] = cipher; lock.unlock()
            return try json(cipher)
        }
        return (Data(), 404)
    }
}

private func store(_ fake: FakeVaultwarden, poolService: String = KeychainPool.service) -> VaultSecretStore {
    VaultSecretStore(config: .init(serverURL: URL(string: "https://vault.example.com")!,
                                   email: fake.email, password: fake.password),
                     http: fake, poolService: poolService, firstLoadTimeout: 10)
}

@Test func readsAPooledCredentialOutOfTheVault() throws {
    let fake = try FakeVaultwarden(email: "art@example.com", password: "hunter2")
    try fake.seed(name: "accounttray/claude:one@x", value: Data(#"{"tag":"claude"}"#.utf8))
    let s = store(fake)
    #expect(s.get(service: KeychainPool.service, account: "claude:one@x") == Data(#"{"tag":"claude"}"#.utf8))
    #expect(s.get(service: KeychainPool.service, account: "claude:missing@x") == nil)
    #expect(s.status == .ready(items: 1))
}

/// The vault is asked once per process, not once per read: `KeychainPool.load` runs on every
/// refresh of every account, and a network round trip per row would make the popover unusable.
@Test func syncsOnceAndServesEveryLaterReadFromMemory() throws {
    let fake = try FakeVaultwarden(email: "art@example.com", password: "hunter2")
    try fake.seed(name: "accounttray/claude:one@x", value: Data("a".utf8))
    let s = store(fake)
    for _ in 0..<25 { _ = s.get(service: KeychainPool.service, account: "claude:one@x") }
    #expect(fake.syncCount == 1)
}

@Test func writesThroughAndReadsBackWithoutAnotherSync() throws {
    let fake = try FakeVaultwarden(email: "art@example.com", password: "hunter2")
    let s = store(fake)
    let cred = Data(#"{"tag":"codex","v":{"accountId":"ACC-9"}}"#.utf8)
    try s.set(cred, service: KeychainPool.service, account: "codex:two@x")

    #expect(fake.plaintext(name: "accounttray/codex:two@x") == cred)   // encrypted on the server
    #expect(s.get(service: KeychainPool.service, account: "codex:two@x") == cred)
    #expect(fake.syncCount == 1)
}

/// A second `set` must rewrite the item it wrote, not add a twin under the same name — two items
/// with one name means a later read returns whichever the sync happens to list first.
@Test func rewritesTheSameItemOnUpdateRatherThanCreatingATwin() throws {
    let fake = try FakeVaultwarden(email: "art@example.com", password: "hunter2")
    let s = store(fake)
    try s.set(Data("v1".utf8), service: KeychainPool.service, account: "claude:one@x")
    try s.set(Data("v2".utf8), service: KeychainPool.service, account: "claude:one@x")
    #expect(fake.ciphers.count == 1)
    #expect(fake.plaintext(name: "accounttray/claude:one@x") == Data("v2".utf8))
}

/// Deleting a credential soft-deletes it: it leaves the sync and stops being read, and stays
/// recoverable from the vault's trash. Nothing in this app hard-deletes a secret.
@Test func deleteSoftDeletesAndIsIdempotent() throws {
    let fake = try FakeVaultwarden(email: "art@example.com", password: "hunter2")
    let s = store(fake)
    try s.set(Data("v".utf8), service: KeychainPool.service, account: "claude:one@x")
    try s.delete(service: KeychainPool.service, account: "claude:one@x")
    #expect(s.get(service: KeychainPool.service, account: "claude:one@x") == nil)
    #expect(fake.plaintext(name: "accounttray/claude:one@x") == nil)
    #expect(fake.ciphers.count == 1)                       // still there, in the trash
    try s.delete(service: KeychainPool.service, account: "claude:one@x")   // no throw
}

/// The access token lives about an hour and this app lives for days: a 401 must be answered with
/// a fresh login and a retry, not with a credential that reads as missing until the next launch.
@Test func reloginsOnceWhenTheAccessTokenAgesOut() throws {
    let fake = try FakeVaultwarden(email: "art@example.com", password: "hunter2")
    let s = store(fake)
    _ = s.get(service: KeychainPool.service, account: "claude:one@x")   // waits for the first sync
    #expect(fake.loginCount == 1)
    fake.failNextAuthorizedWith = 401
    try s.set(Data("v".utf8), service: KeychainPool.service, account: "claude:one@x")
    #expect(fake.loginCount == 2)
    #expect(fake.plaintext(name: "accounttray/claude:one@x") == Data("v".utf8))
}

/// A vault that will not answer must not silently hand the app back to the keychain — that would
/// re-introduce exactly the prompts the vault exists to remove, at the least expected moment.
/// It reads as unavailable, and says so.
@Test func aVaultThatWillNotAnswerFailsVisiblyRatherThanFallingBack() throws {
    struct DeadVault: BlockingHTTP {
        func send(_ req: HTTPRequest) throws -> (Data, Int) {
            throw BitwardenVault.VaultError.unreachable("connection refused")
        }
    }
    let s = VaultSecretStore(config: .init(serverURL: URL(string: "https://vault.example.com")!,
                                           email: "a@x", password: "p"),
                             http: DeadVault(), firstLoadTimeout: 5)
    #expect(s.get(service: KeychainPool.service, account: "claude:one@x") == nil)
    guard case .failed(let reason) = s.status else { Issue.record("expected .failed, got \(s.status)"); return }
    #expect(reason.contains("unreachable"))
}

/// Migration copies what the keychain still holds and leaves the keychain items alone: an account
/// already in the vault is not re-read (so it cannot prompt), and nothing is deleted as a side
/// effect of turning the vault on.
@Test func migrationMovesOnlyWhatTheVaultDoesNotHaveYet() throws {
    let fake = try FakeVaultwarden(email: "art@example.com", password: "hunter2")
    let one = Account(provider: .claude, email: "one@x")
    let two = Account(provider: .codex, email: "two@x")
    try fake.seed(name: "accounttray/\(one.poolKey)", value: Data("already-in-vault".utf8))

    let keychain = InMemorySecretStore()
    try keychain.set(Data("stale-keychain-copy".utf8), service: KeychainPool.service, account: one.poolKey)
    try keychain.set(Data("needs-moving".utf8), service: KeychainPool.service, account: two.poolKey)

    let s = store(fake)
    #expect(try s.migrate(accounts: [one, two], from: keychain) == [two.poolKey])
    #expect(fake.plaintext(name: "accounttray/\(one.poolKey)") == Data("already-in-vault".utf8))
    #expect(fake.plaintext(name: "accounttray/\(two.poolKey)") == Data("needs-moving".utf8))
    #expect(keychain.get(service: KeychainPool.service, account: two.poolKey) != nil)   // left in place
}

/// The whole pool round-trips through the vault as `KeychainPool` sees it — the tagged envelope
/// survives, which is what "the app works with no keychain" actually means.
@Test func theCredentialPoolRoundTripsThroughTheVault() throws {
    let fake = try FakeVaultwarden(email: "art@example.com", password: "hunter2")
    let pool = KeychainPool(store: store(fake))
    let account = Account(provider: .codex, email: "two@x")
    let cred = CodexCred(accessToken: "AT", accountId: "ACC-9", idToken: "ID", refreshToken: "RT", lastRefresh: "T")
    try pool.save(.codex(cred), for: account)
    guard case .codex(let back)? = pool.load(for: account) else { Issue.record("no credential"); return }
    #expect(back == cred)
}

@Test func itemNamesKeepTheServiceOutOfTheWayForThePoolOnly() {
    #expect(VaultSecretStore.itemName(service: KeychainPool.service, account: "claude:one@x",
                                      poolService: KeychainPool.service) == "accounttray/claude:one@x")
    #expect(VaultSecretStore.itemName(service: "other.service", account: "k",
                                      poolService: KeychainPool.service) == "accounttray/other.service/k")
}

import Foundation

/// A blocking HTTP call. `SecretStore` is a synchronous protocol and every call site of it —
/// `KeychainPool`, `ActiveDetector`, the add-account flow — is synchronous too, so the vault
/// transport is synchronous as well rather than turning the whole tree `async`.
public protocol BlockingHTTP: Sendable {
    func send(_ req: HTTPRequest) throws -> (Data, Int)
}

public struct URLSessionBlockingHTTP: BlockingHTTP {
    private let timeout: TimeInterval
    public init(timeout: TimeInterval = 15) { self.timeout = timeout }

    public func send(_ req: HTTPRequest) throws -> (Data, Int) {
        var r = URLRequest(url: req.url, timeoutInterval: timeout)
        r.httpMethod = req.method
        r.httpBody = req.body
        for (k, v) in req.headers { r.setValue(v, forHTTPHeaderField: k) }

        // URLSession's completion runs on its own delegate queue, never the caller's, so waiting
        // here cannot deadlock — not even on the main thread. It can still *block* it, which is
        // why VaultSecretStore does its login and its sync on a background queue.
        let sem = DispatchSemaphore(value: 0)
        var result: Result<(Data, Int), Error> = .failure(BitwardenVault.VaultError.unreachable("no response"))
        URLSession.shared.dataTask(with: r) { data, resp, err in
            if let err { result = .failure(BitwardenVault.VaultError.unreachable(err.localizedDescription)) }
            else { result = .success((data ?? Data(), (resp as? HTTPURLResponse)?.statusCode ?? 0)) }
            sem.signal()
        }.resume()
        _ = sem.wait(timeout: .now() + timeout + 5)
        return try result.get()
    }
}

/// Where the vault lives and who logs into it. All three fields or none — a half-set
/// configuration is a typo, not a preference, and saying so beats starting against a vault this
/// cannot log into and finding out at the first read.
public struct VaultConfig: Sendable, Equatable {
    public var serverURL: URL
    public var email: String
    public var password: String
    public init(serverURL: URL, email: String, password: String) {
        self.serverURL = serverURL; self.email = email; self.password = password
    }
}

/// The slice of the Bitwarden API this app needs against a self-hosted Vaultwarden: password
/// login, one sync, item create/update/soft-delete. No 2FA (a menu-bar app logging in at launch
/// cannot answer a prompt), no organizations, no attachments, no folders.
///
/// `BitwardenCrypto` holds the maths; this holds the protocol. Not internally synchronized —
/// `VaultSecretStore` owns the lock, the same way switchyard's `main.zig` owns its mutex.
public final class BitwardenVault: @unchecked Sendable {

    public enum VaultError: Error, Equatable, CustomStringConvertible {
        case unreachable(String)
        case refused(Int, String)
        case unsupportedKDF(Int)
        case invalidMasterPassword
        case malformedResponse(String)
        case locked
        case itemNotFound

        public var description: String {
            switch self {
            case .unreachable(let m):        return "vault unreachable: \(m)"
            case .refused(let s, let b):     return "vault refused the request (HTTP \(s)): \(b.prefix(200))"
            case .unsupportedKDF(let k):     return "vault uses KDF \(k); this build supports PBKDF2 only"
            case .invalidMasterPassword:     return "vault rejected the email/password"
            case .malformedResponse(let m):  return "vault sent something unexpected: \(m)"
            case .locked:                    return "vault is locked"
            case .itemNotFound:              return "no such item in the vault"
            }
        }
    }

    /// One item as this app uses it: the server-side id (needed to rewrite rather than duplicate),
    /// the decrypted name, and the decrypted payload.
    public struct Item: Sendable, Equatable {
        public let id: String
        public let name: String
        public let value: Data
    }

    private let config: VaultConfig
    private let http: BlockingHTTP
    private var accessToken: String?
    private var key: BitwardenCrypto.VaultKey?

    public init(config: VaultConfig, http: BlockingHTTP = URLSessionBlockingHTTP()) {
        self.config = config
        self.http = http
    }

    // MARK: - login

    public func unlock() throws {
        let pre = try prelogin()
        // `bw-api` refuses anything but PBKDF2 and so does this: a password hash derived by the
        // wrong KDF comes back as bad credentials, which is a confusing way to learn the vault
        // was created with Argon2id.
        guard pre.kdf == 0 else { throw VaultError.unsupportedKDF(pre.kdf) }

        let master = try BitwardenCrypto.masterKey(password: config.password, email: config.email,
                                                   iterations: pre.iterations)
        let hash = try BitwardenCrypto.passwordHash(masterKey: master, password: config.password)
        let token = try tokenRequest(passwordHash: hash)
        key = try BitwardenCrypto.unwrapVaultKey(protected: token.key, stretched: BitwardenCrypto.stretch(master))
        accessToken = token.accessToken
    }

    public var isUnlocked: Bool { accessToken != nil && key != nil }

    private struct Prelogin { let kdf: Int; let iterations: Int }

    private func prelogin() throws -> Prelogin {
        let body = try JSONSerialization.data(withJSONObject: ["email": config.email])
        // Newer servers serve this under /identity; older ones only under /api. Try both before
        // calling the vault unreachable.
        var last: Error = VaultError.unreachable("no attempt")
        for path in ["/identity/accounts/prelogin", "/api/accounts/prelogin"] {
            do {
                let raw = try send(method: "POST", path: path, body: body, json: true, authorized: false)
                guard let o = try? JSONSerialization.jsonObject(with: raw) as? [String: Any] else {
                    throw VaultError.malformedResponse("prelogin is not an object")
                }
                let kdf = (o["kdf"] as? Int) ?? (o["Kdf"] as? Int) ?? 0
                let iters = (o["kdfIterations"] as? Int) ?? (o["KdfIterations"] as? Int) ?? 600_000
                return Prelogin(kdf: kdf, iterations: iters)
            } catch { last = error }
        }
        throw last
    }

    private struct Token { let accessToken: String; let key: String }

    private func tokenRequest(passwordHash: String) throws -> Token {
        // `deviceIdentifier` is the only thing the server remembers between logins. A fixed one
        // keeps this app as one device in the vault's device list rather than a new row per launch.
        let form = [
            "grant_type=password",
            "scope=api%20offline_access",
            "client_id=cli",
            "deviceType=7",
            "deviceName=accounttray",
            "deviceIdentifier=accounttray-menubar",
            "username=\(formEncode(config.email))",
            "password=\(formEncode(passwordHash))",
        ].joined(separator: "&")

        let raw: Data
        do {
            raw = try send(method: "POST", path: "/identity/connect/token", body: Data(form.utf8),
                           json: false, authorized: false)
        } catch VaultError.refused(let status, let body) where status == 400 || status == 401 {
            // Vaultwarden answers a wrong password, an unverified new device and a 2FA challenge
            // all with 400; the body is the only thing that tells them apart, so it is carried.
            if body.contains("TwoFactor") || body.contains("twoFactorProviders") || body.contains("device") {
                throw VaultError.refused(status, body)
            }
            throw VaultError.invalidMasterPassword
        }
        guard let o = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let access = o["access_token"] as? String,
              let key = (o["Key"] as? String) ?? (o["key"] as? String)
        else { throw VaultError.malformedResponse("token response has no access_token/Key") }
        return Token(accessToken: access, key: key)
    }

    // MARK: - items

    /// One `GET /api/sync`, every login cipher whose decrypted name starts with `prefix`.
    ///
    /// Every name on the wire is an EncString, so finding items by name means decrypting all of
    /// them — there is no server-side search over encrypted names, which is the point of
    /// encrypting them. A name that does not decrypt belongs to a key this vault does not hold;
    /// that is a miss, not an error.
    public func items(prefix: String) throws -> [Item] {
        guard let key else { throw VaultError.locked }
        let raw = try send(method: "GET", path: "/api/sync?excludeDomains=true", body: nil,
                           json: false, authorized: true)
        guard let root = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let ciphers = (root["ciphers"] as? [[String: Any]]) ?? (root["Ciphers"] as? [[String: Any]])
        else { throw VaultError.malformedResponse("sync has no ciphers") }

        var out: [Item] = []
        for c in ciphers {
            if c["deletedDate"] as? String != nil { continue }
            guard (c["type"] as? Int) == 1,
                  let id = c["id"] as? String,
                  let nameEnc = c["name"] as? String,
                  let name = try? BitwardenCrypto.open(nameEnc, key: key),
                  let nameText = String(data: name, encoding: .utf8),
                  nameText.hasPrefix(prefix)
            else { continue }
            let login = c["login"] as? [String: Any]
            guard let passEnc = login?["password"] as? String,
                  let payload = try? BitwardenCrypto.open(passEnc, key: key)
            else { continue }
            out.append(Item(id: id, name: nameText, value: payload))
        }
        return out
    }

    /// Create the named item, or rewrite it if the name is already taken.
    ///
    /// Rewriting rather than adding matters: two items under one name means a read returns
    /// whichever the sync happens to list first. Returns the item's server-side id.
    @discardableResult
    public func put(name: String, username: String, value: Data, existingID: String?) throws -> String {
        guard let key else { throw VaultError.locked }
        // Vaultwarden ≥ 1.35 (web-v2025.6.0) rejects a cipher write without `encryptedFor`, the
        // owning user's id — and rejects it as a 422 from the JSON layer, so every create *and*
        // update failed, including writing back rotated OAuth tokens. The id is the access token's
        // `sub`.
        guard let userID = accessToken.flatMap({ JWT.decodePayload($0)?["sub"] as? String })
        else { throw VaultError.malformedResponse("vault access token carries no user id (sub)") }
        let body: [String: Any] = [
            "encryptedFor": userID,
            "type": 1,
            "name": try BitwardenCrypto.seal(Data(name.utf8), key: key),
            "notes": NSNull(),
            "favorite": false,
            "login": ["username": try BitwardenCrypto.seal(Data(username.utf8), key: key),
                      "password": try BitwardenCrypto.seal(value, key: key)],
        ]
        let encoded = try JSONSerialization.data(withJSONObject: body)
        let raw = try send(method: existingID == nil ? "POST" : "PUT",
                           path: existingID.map { "/api/ciphers/\($0)" } ?? "/api/ciphers",
                           body: encoded, json: true, authorized: true)
        if let existingID { return existingID }
        guard let o = try? JSONSerialization.jsonObject(with: raw) as? [String: Any],
              let id = o["id"] as? String
        else { throw VaultError.malformedResponse("create returned no id") }
        return id
    }

    /// Soft-delete: the item lands in the vault's trash, where a mis-click is recoverable and a
    /// sync stops listing it. Nothing here hard-deletes a secret.
    public func softDelete(id: String) throws {
        _ = try send(method: "PUT", path: "/api/ciphers/\(id)/delete", body: nil, json: false, authorized: true)
    }

    // MARK: - transport

    private func send(method: String, path: String, body: Data?, json: Bool, authorized: Bool) throws -> Data {
        guard let url = URL(string: config.serverURL.absoluteString.trimmedTrailingSlash + path) else {
            throw VaultError.unreachable("bad server URL")
        }
        var headers = ["Accept": "application/json"]
        if body != nil { headers["Content-Type"] = json ? "application/json" : "application/x-www-form-urlencoded" }
        if authorized {
            guard let accessToken else { throw VaultError.locked }
            headers["Authorization"] = "Bearer \(accessToken)"
        }
        var (data, status) = try http.send(HTTPRequest(method: method, url: url, headers: headers, body: body))

        // An access token lives about an hour; this app lives for days. A 401 on an authorized
        // call means the token aged out, so log in again once and retry — the password is already
        // in memory, and a fresh login is cheaper than a failed refresh that then has to do this.
        if status == 401, authorized {
            try unlock()
            headers["Authorization"] = "Bearer \(accessToken ?? "")"
            (data, status) = try http.send(HTTPRequest(method: method, url: url, headers: headers, body: body))
        }
        guard (200..<300).contains(status) else {
            throw VaultError.refused(status, String(data: data, encoding: .utf8) ?? "")
        }
        return data
    }

    private func formEncode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}

private extension String {
    var trimmedTrailingSlash: String { hasSuffix("/") ? String(dropLast()) : self }
}

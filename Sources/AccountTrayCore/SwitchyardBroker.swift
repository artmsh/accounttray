import Foundation

/// Where switchyard is and how AccountTray proves it may mint delegations there: the
/// `"switchyard"` object of `config.json`. Absent means router-owned Codex accounts stay read-only,
/// as they were before delegation existed.
public struct SwitchyardSettings: Codable, Sendable, Equatable {
    public static let defaultDelegationKeyFile = "~/.config/account-tray/switchyard-delegation-key"
    public var url: String
    /// A file holding the bare `CODEX_DELEGATION_KEY`; `~` is expanded. Mode 0600 expected.
    public var delegationKeyFile: String?
    public init(url: String, delegationKeyFile: String? = nil) {
        self.url = url; self.delegationKeyFile = delegationKeyFile
    }
    public var baseURL: URL? {
        var s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        guard !s.isEmpty, let u = URL(string: s), u.scheme != nil, u.host != nil else { return nil }
        return u
    }
    public var keyFileURL: URL {
        let path = delegationKeyFile ?? Self.defaultDelegationKeyFile
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath)
    }
}

/// The router turned a delegation down: an unknown, revoked or dead surrogate on refresh
/// (`invalid_grant`), or a mint it would not make (grant dead, account disabled, key refused). The
/// login is the router's, so this is a quiet row in the router's own words, never "Sign in again".
public struct RouterDelegationRefused: Error, Equatable, Sendable {
    public let owner: String
    public let reason: String
    public init(owner: String = Account.switchyard, reason: String) { self.owner = owner; self.reason = reason }
}

/// Router-brokered Codex logins (switchyard dk 1107, accounttray dk 1108).
///
/// Codex refresh tokens are single-use, so two holders of one login kill each other on the second
/// rotation. For a router-owned Codex account the router is the only holder of the real refresh
/// token. AccountTray, and the Codex CLI it installs the login into on "Use", hold a router-minted
/// surrogate (`sycdx_…`) and refresh against `POST <url>/codex/oauth/token`, which answers the
/// router's current access token and echoes the surrogate. Access tokens are reusable, so sharing
/// them is safe.
///
/// Settings arrive after construction (`StatusModel` builds the providers before it reads
/// `config.json`), so they are set through `configure` and read under a lock.
public final class SwitchyardBroker: @unchecked Sendable {
    public static let surrogatePrefix = "sycdx_"
    /// A failed mint is not retried sooner than this: a dead grant stays dead until someone signs
    /// in again on the router, and each attempt is a keyed write there.
    public static let remintInterval: TimeInterval = 3600
    /// switchyard's `broker_margin_s`: a broker exchange with less than this left on the router's
    /// access token makes it refresh for real.
    public static let proactiveMargin: TimeInterval = 900

    public enum RefreshReason: String, Sendable {
        case proactiveExpiry = "proactive_expiry"
        case unauthorizedRecovery = "unauthorized_recovery"
    }

    public static func isDelegated(_ c: CodexCred) -> Bool { c.refreshToken.hasPrefix(surrogatePrefix) }

    let http: HTTPClient
    let now: @Sendable () -> Date
    /// The delegation's label on the router: who holds the surrogate.
    public let holder: String
    let readKey: @Sendable (URL) -> String?

    private let lock = NSLock()
    private var _settings: SwitchyardSettings?
    private var lastMint: [String: (at: Date, reason: String)] = [:]
    private var refreshing: [String: Task<CodexCred, Error>] = [:]

    public init(settings: SwitchyardSettings? = nil, http: HTTPClient,
                now: @escaping @Sendable () -> Date = { Date() },
                hostName: String = ProcessInfo.processInfo.hostName,
                readKey: @escaping @Sendable (URL) -> String? = SwitchyardBroker.readKeyFile) {
        self._settings = settings; self.http = http; self.now = now; self.readKey = readKey
        self.holder = Self.holderLabel(hostName: hostName)
    }

    public func configure(_ settings: SwitchyardSettings?) { lock.withLock { _settings = settings } }
    public var settings: SwitchyardSettings? { lock.withLock { _settings } }
    public var isConfigured: Bool { settings?.baseURL != nil }

    /// `accounttray@<short host>`, at most 64 characters (the router's limit).
    static func holderLabel(hostName: String) -> String {
        let short = hostName.split(separator: ".").first.map(String.init) ?? ""
        let host = short.isEmpty ? "mac" : short.lowercased()
        return String("accounttray@\(host)".prefix(64))
    }

    public static func readKeyFile(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url),
              let key = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !key.isEmpty else { return nil }
        if let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
           let perms = (attrs[.posixPermissions] as? NSNumber)?.int16Value, perms & 0o077 != 0 {
            NSLog("switchyard: %@ is group/world-readable; chmod 600 it", url.path)
        }
        return key
    }

    // MARK: - Mint

    /// The last failed mint for this account is under an hour old; carries its reason.
    struct Throttled: Error, Equatable { let reason: String }
    /// A refusal from missing setup (no key file yet, no key on the router), which is fixed out of
    /// band and so not held against the hourly throttle.
    private struct SetupRefusal: Error { let refusal: RouterDelegationRefused }

    /// Mints a delegation for `account` and returns the Codex auth object the router answers, holding
    /// the surrogate. At most one refused attempt an hour per account: a later call inside the hour
    /// throws `Throttled` with the last reason, without asking the router. A transient failure
    /// (network, 5xx) or missing setup is not counted.
    ///
    /// - Parameter existing: the pool copy the delegation replaces, when there is one. A delegation
    ///   for another ChatGPT account is refused rather than stored over it, and a delegation the
    ///   router answers without an `id_token` (its grant has none) keeps the existing one.
    func mint(for account: Account, replacing existing: CodexCred? = nil) async throws -> CodexCred {
        guard let s = settings, let base = s.baseURL else {
            throw RouterDelegationRefused(reason: "switchyard is not configured")
        }
        let key = account.poolKey
        let at = now()
        if let last = lock.withLock({ lastMint[key] }), at.timeIntervalSince(last.at) < Self.remintInterval {
            throw Throttled(reason: last.reason)
        }
        do {
            var cred = try await mintOnce(account, base: base, keyFile: s.keyFileURL)
            if let existing, !existing.accountId.isEmpty, cred.accountId != existing.accountId {
                throw RouterDelegationRefused(reason: "switchyard's login for \(account.email) is another ChatGPT account")
            }
            if cred.idToken.isEmpty, let existing { cred.idToken = existing.idToken }
            lock.withLock { lastMint[key] = nil }
            NSLog("switchyard: minted a delegation for %@ as %@", account.poolKey, holder)
            return cred
        } catch let e as RouterDelegationRefused {
            lock.withLock { lastMint[key] = (at, e.reason) }
            throw e
        } catch let e as SetupRefusal {
            throw e.refusal
        }
    }

    private func mintOnce(_ account: Account, base: URL, keyFile: URL) async throws -> CodexCred {
        guard let secret = readKey(keyFile) else {
            throw SetupRefusal(refusal: RouterDelegationRefused(reason: "no delegation key in \(keyFile.path)"))
        }
        let id = try await routerAccountID(email: account.email, base: base)
        let body = try JSONSerialization.data(withJSONObject: ["label": holder], options: [.sortedKeys])
        let (data, status) = try await http.send(HTTPRequest(method: "POST",
            url: base.appendingPathComponent("codex/accounts/\(id)/delegations"),
            headers: ["Authorization": "Bearer \(secret)", "Content-Type": "application/json",
                      "Accept": "application/json"],
            body: body))
        switch status {
        case 200, 201:
            guard let cred = Self.parseDelegation(data) else {
                throw RouterDelegationRefused(reason: "switchyard answered an unreadable delegation")
            }
            // Never store a real pair in a router-owned slot, whatever the router sent.
            guard Self.isDelegated(cred) else {
                throw RouterDelegationRefused(reason: "switchyard answered a non-delegated token")
            }
            return cred
        case 401, 403: throw RouterDelegationRefused(reason: "delegation key rejected")
        case 503 where Self.errorCode(data) == "temporarily_unavailable":
            // The router could not read its own grant just now: the next poll retries.
            throw HTTPStatusError(status: status)
        case 503:
            throw SetupRefusal(refusal: RouterDelegationRefused(
                reason: Self.errorText(data) ?? "delegation key not set on switchyard"))
        case 400, 404, 409, 422:
            throw RouterDelegationRefused(reason: Self.errorText(data) ?? "delegation refused (HTTP \(status))")
        default: throw HTTPStatusError(status: status)
        }
    }

    /// The 201 body: a Codex `auth.json` object whose `tokens.id_token` is absent when the router's
    /// grant has none (`CodexAuthFile.parse` requires it, since it reads the CLI's own file).
    static func parseDelegation(_ data: Data) -> CodexCred? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let t = o["tokens"] as? [String: Any],
              let access = t["access_token"] as? String, !access.isEmpty,
              let refresh = t["refresh_token"] as? String,
              let accountId = t["account_id"] as? String, !accountId.isEmpty else { return nil }
        return CodexCred(accessToken: access, accountId: accountId, idToken: (t["id_token"] as? String) ?? "",
                         refreshToken: refresh, lastRefresh: (o["last_refresh"] as? String) ?? "")
    }

    static func errorCode(_ data: Data) -> String? {
        (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
    }

    /// The router's account id for a Codex email: `GET /codex/accounts.json`, else the dashboard's
    /// `/provider-accounts?provider=codex` rows (`data-ping-choice`), for a router without the JSON.
    func routerAccountID(email: String, base: URL) async throws -> String {
        let (data, status) = try await http.send(HTTPRequest(method: "GET",
            url: base.appendingPathComponent("codex/accounts.json"), headers: ["Accept": "application/json"]))
        if status == 200, let rows = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            let matches = rows.filter { ($0["email"] as? String)?.caseInsensitiveCompare(email) == .orderedSame }
            // Two router accounts under one email (workspaces) cannot be told apart from here, and
            // the wrong one's tokens in this slot are worse than none.
            guard matches.count <= 1 else {
                throw RouterDelegationRefused(reason: "\(matches.count) switchyard Codex accounts for \(email)")
            }
            guard let row = matches.first, let rawID = row["id"] else {
                throw RouterDelegationRefused(reason: "no switchyard Codex account for \(email)")
            }
            if (row["enabled"] as? Bool) == false { throw RouterDelegationRefused(reason: "account disabled in switchyard") }
            if (row["grant_dead"] as? Bool) == true { throw RouterDelegationRefused(reason: "grant dead in switchyard") }
            return "\(rawID)"
        }
        guard status == 404 else { throw HTTPStatusError(status: status) }
        var comps = URLComponents(url: base.appendingPathComponent("provider-accounts"), resolvingAgainstBaseURL: false)!
        comps.queryItems = [URLQueryItem(name: "provider", value: "codex")]
        let (html, htmlStatus) = try await http.send(HTTPRequest(method: "GET", url: comps.url!))
        guard htmlStatus == 200 else { throw HTTPStatusError(status: htmlStatus) }
        if let id = Self.idFromDashboard(String(decoding: html, as: UTF8.self), email: email) { return id }
        throw RouterDelegationRefused(reason: "no switchyard Codex account for \(email)")
    }

    static func idFromDashboard(_ html: String, email: String) -> String? {
        let pattern = #"data-ping-choice="([^"]+)"\s+data-ping-choice-label="([^"]*)""#
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = html as NSString
        let ids = Set(re.matches(in: html, range: NSRange(location: 0, length: ns.length)).compactMap { m in
            ns.substring(with: m.range(at: 2)).caseInsensitiveCompare(email) == .orderedSame
                ? ns.substring(with: m.range(at: 1)) : nil
        })
        return ids.count == 1 ? ids.first : nil
    }

    // MARK: - Refresh

    /// The router's current access token for a delegated credential. Single-flight per account,
    /// forgotten on completion: the surrogate is echoed unchanged, so a memoized result would pin
    /// an old access token (or an old refusal) forever. Never calls `auth.openai.com`.
    func refresh(_ c: CodexCred, account: Account, reason: RefreshReason) async throws -> CodexCred {
        guard Self.isDelegated(c) else {
            // A real refresh token must never leave AccountTray for the router.
            throw RouterDelegationRefused(reason: "not a delegated credential")
        }
        guard let base = settings?.baseURL else {
            throw RouterDelegationRefused(reason: "switchyard is not configured")
        }
        let key = account.poolKey
        let task: Task<CodexCred, Error> = lock.withLock {
            if let running = refreshing[key] { return running }
            let t = Task { try await self.refreshOnce(c, base: base, reason: reason) }
            refreshing[key] = t
            return t
        }
        defer { lock.withLock { if refreshing[key] == task { refreshing[key] = nil } } }
        return try await task.value
    }

    private func refreshOnce(_ c: CodexCred, base: URL, reason: RefreshReason) async throws -> CodexCred {
        let body = try JSONSerialization.data(withJSONObject: [
            "client_id": OAuthBuilders.codexClientID, "grant_type": "refresh_token",
            "refresh_reason": reason.rawValue, "refresh_token": c.refreshToken,
        ], options: [.sortedKeys])
        let (data, status) = try await http.send(HTTPRequest(method: "POST",
            url: base.appendingPathComponent("codex/oauth/token"),
            headers: ["Content-Type": "application/json", "Accept": "application/json"], body: body))
        if status == 400 || status == 401 {
            throw RouterDelegationRefused(reason: Self.errorText(data) ?? "refresh refused (HTTP \(status))")
        }
        guard status == 200, let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = o["access_token"] as? String, !access.isEmpty else {
            throw HTTPStatusError(status: status)
        }
        var next = c
        next.accessToken = access
        if let id = o["id_token"] as? String, !id.isEmpty { next.idToken = id }
        if let rt = o["refresh_token"] as? String, rt.hasPrefix(Self.surrogatePrefix) { next.refreshToken = rt }
        next.lastRefresh = ISO8601DateFormatter().string(from: now())
        return next
    }

    /// Whether the access token's `exp` is within `proactiveMargin`, the margin inside which the
    /// router refreshes its grant on a broker exchange, so asking earlier gets the same token back.
    /// An opaque token (no readable `exp`) is left to the 401 path.
    func expiresSoon(_ c: CodexCred) -> Bool {
        guard let exp = (JWT.decodePayload(c.accessToken)?["exp"] as? NSNumber)?.doubleValue else { return false }
        return exp - now().timeIntervalSince1970 < Self.proactiveMargin
    }

    /// `error_description`, else `error`, else a short plain-text body.
    static func errorText(_ data: Data) -> String? {
        if let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let d = o["error_description"] as? String, !d.isEmpty { return d }
            if let e = o["error"] as? String, !e.isEmpty { return e }
            if let e = o["error"] as? [String: Any], let m = e["message"] as? String, !m.isEmpty { return m }
            return nil
        }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty || text.count > 200 || text.hasPrefix("<") ? nil : text
    }
}

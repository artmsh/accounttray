import Foundation

/// Makes a pooled account the one its provider's CLI uses — a "Use".
///
/// A switch overwrites the provider-native location, and what it overwrites is not a copy of the
/// pool: it is the copy the CLI has been refreshing. Codex rotates the refresh token in
/// `~/.codex/auth.json` and rejects a spent one (`refresh_token_reused`); Claude Code does the same
/// to its keychain item. A pool that still holds the departing account's older pair would install a
/// spent refresh token the next time that account is "Use"d, logging the CLI out (#13). So the
/// departing native copy is adopted into the pool before it is overwritten — but only into a slot
/// it can be attributed to, because writing one account's tokens into another's slot is worse
/// than losing them.
public struct AccountSwitcher: Sendable {
    public enum SwitchError: Error, Equatable {
        case noCredential
        case notSwitchable(ProviderID)
        /// A router-owned account with no delegation to install: switchyard is not configured, or
        /// is not Codex. The pool copy of a router-owned grant may hold a refresh token the router
        /// has already spent; installing it would have the CLI present it again — reuse, which can
        /// revoke the router's login (switchyard#186). Only a delegated copy (`sycdx_`) is installed.
        case routerOwned
    }

    let pool: KeychainPool
    let writer: ActiveAccountWriter
    let nativeStore: SecretStore
    let locations: NativeLocations
    let http: HTTPClient
    /// Mints the delegation a router-owned Codex account is installed with.
    let broker: SwitchyardBroker?

    public init(pool: KeychainPool, nativeStore: SecretStore, locations: NativeLocations, http: HTTPClient,
                broker: SwitchyardBroker? = nil) {
        self.pool = pool; self.nativeStore = nativeStore; self.locations = locations; self.http = http
        self.broker = broker
        self.writer = ActiveAccountWriter(secretStore: nativeStore, locations: locations)
    }

    /// - Parameter candidates: the configured accounts a departing native copy may belong to.
    /// - Throws: `SwitchError`, or the store error when an adoption could not be saved — in which
    ///   case nothing native has been overwritten.
    public func activate(_ target: Account, candidates: [Account]) async throws {
        if target.isRouterOwned {
            guard target.provider == .codex, broker?.isConfigured == true else { throw SwitchError.routerOwned }
        }
        switch target.provider {
        case .codex:
            try adoptDepartingCodex(candidates: candidates)
            var cred: CodexCred?
            if case .codex(let c)? = pool.load(for: target) { cred = c }
            if target.isRouterOwned, let broker, cred.map(SwitchyardBroker.isDelegated) != true {
                // No delegation yet (a real pair, maybe spent, or nothing): mint one, and keep it in
                // the pool before it goes anywhere else.
                do { cred = try await broker.mint(for: target, replacing: cred) }
                catch { throw CodexProvider.quiet(error) }
                try pool.save(.codex(cred!), for: target)
            }
            guard let c = cred else { throw SwitchError.noCredential }
            guard !target.isRouterOwned || SwitchyardBroker.isDelegated(c) else { throw SwitchError.routerOwned }
            try writer.activateCodex(c)
        case .claude:
            try await adoptDepartingClaude(candidates: candidates)
            guard case .claude(let c)? = pool.load(for: target) else { throw SwitchError.noCredential }
            try writer.activateClaude(c, email: target.email)
        default:
            throw SwitchError.notSwitchable(target.provider)
        }
    }

    // MARK: - Codex

    /// Attributed by `account_id`, which the provider keeps stable across refreshes. ChatGPT
    /// workspace members can share one, so when the id token names an email, that must match too.
    private func adoptDepartingCodex(candidates: [Account]) throws {
        guard let data = try? Data(contentsOf: locations.codexAuthURL),
              let live = try? CodexAuthFile.parse(data) else { return }
        let claimedEmail = JWT.decodePayload(live.idToken)?["email"] as? String
        let owners = candidates.filter { a in
            guard a.provider == .codex, case .codex(let pooled)? = pool.load(for: a),
                  pooled.accountId == live.accountId else { return false }
            return claimedEmail.map { $0.caseInsensitiveCompare(a.email) == .orderedSame } ?? true
        }
        guard owners.count == 1, let owner = owners.first else {
            if owners.count > 1 {
                NSLog("switch: ~/.codex/auth.json matches %d pooled Codex accounts; not adopting it", owners.count)
            }
            return
        }
        // A router-owned slot takes only a delegation (`sycdx_`). A real pair in `auth.json` for that
        // account is a separate login the user made, and a second copy of a single-use token.
        guard !owner.isRouterOwned || SwitchyardBroker.isDelegated(live),
              pool.load(for: owner) != .codex(live) else { return }
        try pool.save(.codex(live), for: owner)
    }

    // MARK: - Claude

    /// Attributed by refresh-token equality (one grant, so sound in that direction), else by
    /// `/api/oauth/profile` on the item's own access token. An expired item cannot be asked; the
    /// markers alone are not trusted to pick a pool slot, so it is left out, and logged.
    private func adoptDepartingClaude(candidates: [Account]) async throws {
        guard let blob = nativeStore.get(service: locations.claudeService, account: locations.claudeAccount),
              let live = ClaudeMerge.extractCred(from: blob) else { return }
        let claude = candidates.filter { $0.provider == .claude }
        let pooled: [(Account, ClaudeCred)] = claude.compactMap { a in
            if case .claude(let c)? = pool.load(for: a) { return (a, c) }
            return nil
        }

        let owner: (Account, ClaudeCred)?
        if let rt = live.refreshToken, let same = pooled.first(where: { $0.1.refreshToken == rt }) {
            owner = same
        } else if let exp = live.expiresAt, exp - Int64(Date().timeIntervalSince1970 * 1000) > 60_000,
                  let email = await profileEmail(accessToken: live.accessToken) {
            owner = pooled.first { ClaudeProvider.sameEmail(email, $0.0.email) }
        } else {
            if live.refreshToken != nil {
                NSLog("switch: Claude Code's credential is expired and matches no pooled refresh token; not adopting it")
            }
            owner = nil
        }
        guard let (account, current) = owner else { return }
        var adopted = live
        if adopted.scopes.isEmpty { adopted.scopes = current.scopes }
        if adopted.subscriptionType == nil { adopted.subscriptionType = current.subscriptionType }
        if adopted.rateLimitTier == nil { adopted.rateLimitTier = current.rateLimitTier }
        guard adopted != current else { return }
        try pool.save(.claude(adopted), for: account)
    }

    private func profileEmail(accessToken: String) async -> String? {
        let h = ["Authorization": "Bearer \(accessToken)", "anthropic-beta": "oauth-2025-04-20"]
        guard let (data, status) = try? await http.send(HTTPRequest(method: "GET",
                url: URL(string: "https://api.anthropic.com/api/oauth/profile")!, headers: h)),
              status == 200 else { return nil }
        return try? ClaudeProfileParser.parse(data).email
    }
}

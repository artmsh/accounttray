import Foundation

public struct ClaudeProvider: Provider {
    public enum ProviderError: Error, Equatable {
        case http(Int)
        /// The token endpoint turned the refresh token down (400/401): spent, revoked or expired.
        /// Not retried — presenting a spent refresh token again is what makes a server revoke the
        /// whole grant — so the row reads as needing a re-login, which is what it needs.
        case refreshRejected(Int)
    }

    public let id = ProviderID.claude
    let http: HTTPClient
    let pool: KeychainPool
    /// Claude Code's own keychain item lives here — the uncached store, because Claude Code rotates it.
    let nativeStore: SecretStore
    let locations: NativeLocations
    let ledger = RefreshLedger()

    /// No defaults for the stores, on purpose: a defaulted `KeychainPool()` is how rotated tokens
    /// used to land in the raw keychain while the app read its pool from the vault (#13).
    public init(http: HTTPClient, pool: KeychainPool, nativeStore: SecretStore, locations: NativeLocations) {
        self.http = http; self.pool = pool; self.nativeStore = nativeStore; self.locations = locations
    }

    public func fetchUsage(_ cred: Credential, account: Account) async throws -> UsageReport {
        guard case let .claude(original) = cred else { return UsageReport() }
        let c = try await usableCredential(original, account: account)
        let h = ["Authorization": "Bearer \(c.accessToken)",
                 "Content-Type": "application/json", "anthropic-beta": "oauth-2025-04-20"]
        let (uData, uStatus) = try await http.send(HTTPRequest(method: "GET",
            url: URL(string: "https://api.anthropic.com/api/oauth/usage")!, headers: h))
        guard uStatus == 200 else { throw ProviderError.http(uStatus) }
        let (windows, extra) = try ClaudeUsageParser.parse(uData)
        let (pData, pStatus) = try await http.send(HTTPRequest(method: "GET",
            url: URL(string: "https://api.anthropic.com/api/oauth/profile")!, headers: h))
        guard pStatus == 200 else { throw ProviderError.http(pStatus) }
        let profile = try ClaudeProfileParser.parse(pData)
        return UsageReport(plan: profile.plan, windows: windows, extra: extra, nextBilling: profile.nextBilling)
    }

    // MARK: - Refresh

    /// The credential to fetch with, refreshed only within ~60 s of expiry (the endpoint is
    /// rate-limited).
    ///
    /// A pooled credential is not always AccountTray's alone. A Claude "Use" copies it into Claude
    /// Code's keychain item, and from then on the two copies are one OAuth grant with one current
    /// refresh token, which Claude Code rotates whenever it refreshes. Exchanging that token from
    /// the pool spends it under Claude Code — which is how a Codex switch, whose refresh reached
    /// the Claude account, logged Claude Code out (#13) — and exchanging a pool copy Claude Code
    /// has already rotated presents a spent token, which a server with reuse detection answers by
    /// revoking the grant outright. So before any exchange the native item is consulted:
    ///
    /// - When Claude Code holds this account's grant and its pair is still fresh, AccountTray
    ///   adopts that pair into the pool and exchanges nothing. Claude Code owns rotation.
    /// - When Claude Code holds it but its pair has expired too (Claude Code has not run), AccountTray
    ///   exchanges *Claude Code's* refresh token and writes the result back only if the item still
    ///   holds the token it exchanged — acting as one more Claude Code instance would.
    /// - Otherwise the grant is AccountTray's own and is exchanged from the pool.
    ///
    /// Adoption is preferred over compare-and-swap because it is the only one that cannot race:
    /// the keychain has no atomic compare-and-swap, and a Claude Code refresh that starts between
    /// our read and our exchange presents the same token, one of the two is spent, and no write
    /// afterwards repairs a grant the server revoked. Adoption never presents a token Claude Code
    /// holds; the exchange-and-write-back fallback is confined to the case where Claude Code's own
    /// copy is expired, i.e. it is not refreshing, which is when that race is least likely.
    func usableCredential(_ original: ClaudeCred, account: Account) async throws -> ClaudeCred {
        let c = await catchUp(original, account: account)
        guard let exp = c.expiresAt, let rt = c.refreshToken else { return c }
        let nowMs = Self.nowMs()
        guard exp - nowMs <= 60_000 else { return c }

        // The native read happens only here, when an exchange is on the table: `nativeStore` is the
        // uncached keychain, and reading Claude Code's item can prompt on an ad-hoc-signed build.
        if let native = readNative(), let nativeRT = native.refreshToken {
            let holder = await holder(of: native, for: account, poolRefreshToken: rt, nowMs: nowMs)
            switch holder {
            case .notThisAccount:
                break
            case .undetermined:
                // Claude Code's copy might be this account's; exchanging the pool's token could spend
                // one it already rotated past. Sit this cycle out rather than guess.
                return c
            case .sameGrant, .verified, .presumed:
                let theirs = Self.carryingMetadata(native, from: c)
                if Self.isFresh(native, nowMs: nowMs) {   // never true for .presumed
                    save(theirs, for: account, reason: "adopting Claude Code's refreshed credential")
                    return theirs
                }
                guard let rotated = try await exchange(nativeRT, template: theirs, account: account, nowMs: nowMs)
                else { return c }
                writeBack(rotated, ifNativeStillHolds: nativeRT)
                if holder == .presumed {
                    // Identity came from the markers alone; confirm it with the pair just minted
                    // before it goes into this account's pool slot.
                    switch await profileEmail(accessToken: rotated.accessToken) {
                    case .email(let e) where Self.sameEmail(e, account.email):
                        break
                    case .email:
                        // Claude Code's grant belongs to someone else. It has its fresh pair back;
                        // this account's own copy still needs refreshing below.
                        return try await exchangeOwn(c, refreshToken: rt, account: account, nowMs: nowMs)
                    case .rejected, .unknown:
                        return c
                    }
                }
                save(rotated, for: account, reason: "refreshing the grant shared with Claude Code")
                return rotated
            }
        }
        return try await exchangeOwn(c, refreshToken: rt, account: account, nowMs: nowMs)
    }

    /// An exchange of a refresh token only AccountTray holds.
    private func exchangeOwn(_ c: ClaudeCred, refreshToken rt: String, account: Account, nowMs: Int64) async throws -> ClaudeCred {
        guard let rotated = try await exchange(rt, template: c, account: account, nowMs: nowMs) else { return c }
        save(rotated, for: account, reason: "refreshing")
        // A "Use" of this account can copy `rt` into Claude Code's item while the exchange is in
        // flight; without this, that switch installs a token the exchange just spent.
        writeBack(rotated, ifNativeStillHolds: rt)
        return rotated
    }

    /// One exchange per refresh token, however many fetches ask for it at once: a switch, the
    /// timer and a manual refresh overlap, and two exchanges of one token spend it twice.
    ///
    /// - Returns: `nil` when the exchange failed transiently (network, 5xx, rate limit); the caller
    ///   carries on with the current access token and the next refresh tries again.
    private func exchange(_ rt: String, template: ClaudeCred, account: Account, nowMs: Int64) async throws -> ClaudeCred? {
        do {
            return try await ledger.exchange(rt) { [http] in
                let (data, status) = try await http.send(OAuthBuilders.claudeRefresh(refreshToken: rt))
                if status == 400 || status == 401 { throw ProviderError.refreshRejected(status) }
                guard status == 200,
                      var refreshed = OAuthFlows.claudeCred(fromTokenJSON: data, nowMs: nowMs,
                                                            subscriptionType: template.subscriptionType)
                else { throw ProviderError.http(status) }
                if refreshed.refreshToken == nil { refreshed.refreshToken = rt } // some responses omit rotation
                // A response without `scope` must not strip Claude Code's scopes when written back.
                if refreshed.scopes.isEmpty { refreshed.scopes = template.scopes }
                refreshed.rateLimitTier = template.rateLimitTier
                return refreshed
            }
        } catch ProviderError.refreshRejected(let status) {
            NSLog("claude: refresh token for %@ rejected (HTTP %d); the account needs a new login",
                  account.poolKey, status)
            throw ProviderError.refreshRejected(status)
        } catch {
            NSLog("claude: token refresh for %@ failed, keeping the current token: %@",
                  account.poolKey, String(describing: error))
            return nil
        }
    }

    /// A pool read can trail an exchange that already spent its token: a fetch that loaded the pool
    /// before a concurrent one saved, or a save that failed. Presenting the spent token again is a
    /// reuse, so follow the ledger to the newest pair — and retry the save the pool missed.
    private func catchUp(_ c: ClaudeCred, account: Account) async -> ClaudeCred {
        guard let rt = c.refreshToken, let newest = await ledger.newest(from: rt) else { return c }
        if case .claude(let stored)? = pool.load(for: account), stored.refreshToken == rt {
            save(newest, for: account, reason: "retrying an unsaved refresh")
        }
        return newest
    }

    /// Never `try?`: after an exchange the old refresh token is dead, so a lost save is a lost
    /// login. The ledger still holds the pair for this process and `catchUp` retries the save.
    private func save(_ cred: ClaudeCred, for account: Account, reason: String) {
        do { try pool.save(.claude(cred), for: account) }
        catch {
            NSLog("claude: could not store the credential for %@ (%@): %@ — holding it in memory; "
                  + "it is lost if AccountTray quits before a later save succeeds",
                  account.poolKey, reason, String(describing: error))
        }
    }

    // MARK: - Claude Code's item

    enum Holder: Equatable {
        /// Same refresh token: one grant, right now. Byte equality is sound in this direction — a
        /// refresh token belongs to exactly one grant — which is not the identity comparison the
        /// wiki warns about, where *unequal* bytes were read as "different account".
        case sameGrant
        /// A different, fresh pair that `/api/oauth/profile` says is this account's: Claude Code
        /// rotated the shared grant, or holds a login of its own for the same account.
        case verified
        /// An expired pair the two markers attribute to this account. An expired access token
        /// cannot ask `/profile`, so this is confirmed after the exchange.
        case presumed
        case notThisAccount
        /// `/profile` could not be reached and the markers say this account.
        case undetermined
    }

    func holder(of native: ClaudeCred, for account: Account, poolRefreshToken rt: String, nowMs: Int64) async -> Holder {
        if native.refreshToken == rt { return .sameGrant }
        let markers = ClaudeActiveMarker.resolve(
            cli: ClaudeActiveMarker.readCLIMarker(at: locations.claudeConfigURL),
            ours: ClaudeActiveMarker.readSwitchRecord(at: locations.claudeSwitchRecordURL))
        guard Self.isFresh(native, nowMs: nowMs) else {
            return Self.sameEmail(markers, account.email) ? .presumed : .notThisAccount
        }
        switch await profileEmail(accessToken: native.accessToken) {
        case .email(let e): return Self.sameEmail(e, account.email) ? .verified : .notThisAccount
        case .rejected:     return .notThisAccount   // a dead grant is nothing to protect
        case .unknown:      return Self.sameEmail(markers, account.email) ? .undetermined : .notThisAccount
        }
    }

    enum ProfileAnswer: Equatable { case email(String), rejected, unknown }

    private func profileEmail(accessToken: String) async -> ProfileAnswer {
        let h = ["Authorization": "Bearer \(accessToken)", "anthropic-beta": "oauth-2025-04-20"]
        guard let (data, status) = try? await http.send(HTTPRequest(method: "GET",
                url: URL(string: "https://api.anthropic.com/api/oauth/profile")!, headers: h))
        else { return .unknown }
        if status == 401 || status == 403 { return .rejected }
        guard status == 200, let email = try? ClaudeProfileParser.parse(data).email else { return .unknown }
        return .email(email)
    }

    private func readNative() -> ClaudeCred? {
        nativeStore.get(service: locations.claudeService, account: locations.claudeAccount)
            .flatMap(ClaudeMerge.extractCred(from:))
    }

    /// Compare-and-swap into Claude Code's item, merged so `mcpOAuth` and every other sibling key
    /// survive. The keychain offers no atomic version; the remaining window is this read-then-write,
    /// against a Claude Code refresh that would have to present `expected` — which the exchange
    /// just spent, so that refresh fails instead of racing to the write.
    private func writeBack(_ rotated: ClaudeCred, ifNativeStillHolds expected: String) {
        guard let blob = nativeStore.get(service: locations.claudeService, account: locations.claudeAccount),
              ClaudeMerge.extractCred(from: blob)?.refreshToken == expected else { return }
        do {
            try nativeStore.set(ClaudeMerge.merge(existing: blob, newCred: rotated),
                                service: locations.claudeService, account: locations.claudeAccount)
        } catch {
            NSLog("claude: exchanged Claude Code's refresh token but could not write the new pair back: %@",
                  String(describing: error))
        }
    }

    private static func isFresh(_ c: ClaudeCred, nowMs: Int64) -> Bool {
        guard let exp = c.expiresAt else { return false }
        return exp - nowMs > 60_000
    }

    /// Claude Code's blob can lack fields the pool copy has; never drop them on adoption.
    private static func carryingMetadata(_ native: ClaudeCred, from pooled: ClaudeCred) -> ClaudeCred {
        var c = native
        if c.scopes.isEmpty { c.scopes = pooled.scopes }
        if c.subscriptionType == nil { c.subscriptionType = pooled.subscriptionType }
        if c.rateLimitTier == nil { c.rateLimitTier = pooled.rateLimitTier }
        return c
    }

    /// The pool key keeps the email as typed; /profile and the markers use the provider's casing.
    static func sameEmail(_ a: String?, _ b: String) -> Bool {
        a.map { $0.caseInsensitiveCompare(b) == .orderedSame } ?? false
    }

    private static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    public func currentActiveEmail() -> String? {
        guard let cred = readNative() else { return nil }
        // identity isn't in the blob; expose the token presence by returning nil-safe marker.
        // The app matches active by comparing this token's account via /profile when online.
        return cred.accessToken.isEmpty ? nil : "active"
    }
}

/// Refresh-token exchanges, one per token, remembered for the life of the process.
///
/// Remembering is the point: a refresh token is single-use, so once an exchange has spent one,
/// every later caller holding it — a stale pool read, a save that failed — must get the pair it
/// was exchanged for, never a second exchange. Transient failures are forgotten so the next refresh
/// retries; a rejection is kept, because presenting a rejected token again cannot succeed and
/// may count as reuse.
actor RefreshLedger {
    private var exchanges: [String: Task<ClaudeCred, Error>] = [:]

    func exchange(_ refreshToken: String,
                  _ run: @escaping @Sendable () async throws -> ClaudeCred) async throws -> ClaudeCred {
        if let running = exchanges[refreshToken] { return try await running.value }
        let task = Task { try await run() }
        exchanges[refreshToken] = task
        do {
            return try await task.value
        } catch {
            var rejected = false
            if let e = error as? ClaudeProvider.ProviderError, case .refreshRejected = e { rejected = true }
            if !rejected, exchanges[refreshToken] == task { exchanges[refreshToken] = nil }
            throw error
        }
    }

    /// The newest pair reachable from `refreshToken` through successful exchanges, or `nil` if it
    /// has never been exchanged. Awaits an exchange still in flight.
    func newest(from refreshToken: String) async -> ClaudeCred? {
        var newest: ClaudeCred?
        var key = refreshToken
        while let task = exchanges[key], let next = try? await task.value {
            newest = next
            guard let nextKey = next.refreshToken, nextKey != key else { break }
            key = nextKey
        }
        return newest
    }
}

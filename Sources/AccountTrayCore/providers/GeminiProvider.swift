import Foundation

/// The Antigravity provider (persisted as `gemini`). AccountTray signs in with Antigravity's own
/// OAuth client and owns the resulting grant — refreshing it and writing it back to the pool — so
/// no account depends on `agy` being installed, running, or signed in as that account. A
/// router-owned account (`Account.refreshedBy`) is the exception: read, and refreshed in memory,
/// but never written back.
public struct GeminiProvider: Provider {
    public enum ProviderError: Error, Equatable {
        case http(Int)
        /// Google turned the refresh token down (400/401): revoked or expired. Needs a new login.
        case refreshRejected(Int)
        /// Every quota RPC answered 403. A grant minted by another OAuth client (Gemini CLI, which
        /// older builds signed in with) reads the plan but never the quota; signing in again fixes it.
        case quotaDenied
        /// A credential with no `clientID` was minted by Gemini CLI's client, which older builds
        /// signed in with. Every quota and generate RPC answers it 403, so it is not fetched at all.
        case legacyGrant
    }

    public let id = ProviderID.gemini
    let http: HTTPClient
    /// Where a refreshed credential is written back. `nil` only in tests that never refresh.
    let pool: KeychainPool?
    /// Refreshed access tokens of router-owned accounts, which are never written back: without it
    /// every poll after the hourly expiry would exchange again.
    let routerOwnedTokens = GeminiTokenMemo()

    public init(http: HTTPClient = URLSessionHTTPClient(), pool: KeychainPool? = nil) {
        self.http = http; self.pool = pool
    }

    public func fetchUsage(_ cred: Credential, account: Account) async throws -> UsageReport {
        guard case let .gemini(original) = cred else { return UsageReport() }
        guard original.clientID != nil else { throw ProviderError.legacyGrant }
        var c = try await usableCredential(original, account: account)
        let h = ["Authorization": "Bearer \(c.accessToken)", "Content-Type": "application/json",
                 "User-Agent": "antigravity"]
        // The daily endpoint reports the desktop app's quota. It includes the Gemini pool
        // only for a recent versioned desktop user agent.
        var summaryHeaders = h
        summaryHeaders["User-Agent"] = "antigravity/2.36.0"
        let (summaryData, summaryStatus) = try await http.send(HTTPRequest(method: "POST",
            url: URL(string: "https://daily-cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary")!,
            headers: summaryHeaders, body: Data("{}".utf8)))
        let summary = summaryStatus == 200 ? GeminiQuotaParser.parseQuotaSummary(summaryData) : nil
        let (lData, lStatus) = try await http.send(HTTPRequest(method: "POST",
            url: URL(string: "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!,
            headers: h,
            body: try? JSONSerialization.data(withJSONObject: ["metadata": ["ideType": "IDE_UNSPECIFIED", "pluginType": "GEMINI"]])))
        // A 401 here is a dead token, not an account without quota — the row must read as failed.
        guard lStatus == 200 else { throw ProviderError.http(lStatus) }
        let load = try GeminiQuotaParser.parseLoad(lData)
        storeLoad(load, into: &c, account: account)
        var windows: [Window] = summary ?? []
        var buckets: [Bucket] = []
        if summary == nil {
            let (modelsData, modelsStatus) = try await http.send(HTTPRequest(method: "POST",
                url: URL(string: "https://cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels")!,
                headers: h, body: Data("{}".utf8)))
            windows = modelsStatus == 200 ? GeminiQuotaParser.parseAvailableModels(modelsData) : []
            if windows.isEmpty, let project = load.project {
                // Enterprise Code Assist and older deployments may not expose the summary RPC.
                let (qData, status) = try await http.send(HTTPRequest(method: "POST",
                    url: URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota")!,
                    headers: h, body: try? JSONSerialization.data(withJSONObject: ["project": project])))
                if status == 200 { buckets = (try? GeminiQuotaParser.parseQuota(qData)) ?? [] }
            }
            if windows.isEmpty, buckets.isEmpty, summaryStatus == 403, modelsStatus == 403 {
                throw ProviderError.quotaDenied
            }
        }
        let staticLimits = await fetchStaticLimits(project: account.gcpProject, headers: h)
        return UsageReport(plan: load.tier, windows: windows, buckets: buckets, staticLimits: staticLimits)
    }

    // MARK: - Refresh

    /// The credential to fetch with, refreshed within ~60 s of expiry. Google refresh tokens do not
    /// rotate, so — unlike Claude's — an exchange cannot spend the stored token and needs no ledger.
    ///
    /// A router-owned account (`Account.refreshedBy`, switchyard#186) is refreshed in memory only.
    /// Because the token does not rotate, AccountTray and the router refreshing the same grant
    /// side by side is safe; writing back is not — the vault item is the router's import source.
    func usableCredential(_ stored: GeminiCred, account: Account) async throws -> GeminiCred {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        var c = stored
        if account.isRouterOwned, let memo = await routerOwnedTokens.get(account.poolKey),
           memo.refreshToken == c.refreshToken, memo.clientID == c.clientID, memo.expiryDate > c.expiryDate {
            c.accessToken = memo.accessToken; c.expiryDate = memo.expiryDate
            if !memo.idToken.isEmpty { c.idToken = memo.idToken }
        }
        guard c.expiryDate - 60_000 <= nowMs, !c.refreshToken.isEmpty else { return c }
        let (data, status) = try await http.send(
            OAuthBuilders.googleRefresh(refreshToken: c.refreshToken, clientID: c.clientID))
        if status == 400 || status == 401 {
            NSLog("antigravity: refresh token for %@ rejected (HTTP %d); the account needs a new login",
                  account.poolKey, status)
            throw ProviderError.refreshRejected(status)
        }
        guard status == 200,
              var fresh = OAuthFlows.geminiCred(fromTokenJSON: data, nowMs: nowMs, clientID: c.clientID)
        else {
            NSLog("antigravity: token refresh for %@ failed (HTTP %d), keeping the current token",
                  account.poolKey, status)
            return c
        }
        // A refresh response carries neither a new refresh token nor, always, an id token.
        if fresh.refreshToken.isEmpty { fresh.refreshToken = c.refreshToken }
        if fresh.idToken.isEmpty { fresh.idToken = c.idToken }
        if fresh.scope.isEmpty { fresh.scope = c.scope }
        // Nor does it know the Code Assist project; dropping it here would erase it from the
        // vault item on every hourly refresh.
        fresh.project = c.project
        fresh.tier = c.tier
        if account.isRouterOwned {
            await routerOwnedTokens.set(fresh, for: account.poolKey)
            return fresh
        }
        do { try pool?.save(.gemini(fresh), for: account) }
        catch {
            NSLog("antigravity: could not store the refreshed credential for %@: %@ — the next fetch refreshes again",
                  account.poolKey, String(describing: error))
        }
        return fresh
    }

    /// Records the project and plan `loadCodeAssist` just reported, writing the credential back
    /// only when either changed — once per account, then again only if Google moves it.
    private func storeLoad(_ load: GeminiLoad, into c: inout GeminiCred, account: Account) {
        let project = load.project ?? c.project, tier = load.tier ?? c.tier
        guard project != c.project || tier != c.tier else { return }
        c.project = project; c.tier = tier
        // The router's import already carries what it needs; its vault item is not ours to edit.
        guard !account.isRouterOwned else { return }
        do { try pool?.save(.gemini(c), for: account) }
        catch {
            NSLog("antigravity: could not store the Code Assist project for %@: %@",
                  account.poolKey, String(describing: error))
        }
    }

    /// Optional secondary panel: GCP-project static RPM/RPD/TPM/TPD ceilings,
    /// gated on `account.gcpProject`. Best-effort — any failure (missing
    /// project, 403 from a missing `roles/serviceusage.serviceUsageConsumer`,
    /// network error) yields no static limits, not a failed fetch.
    private func fetchStaticLimits(project: String?, headers: [String: String]) async -> [StaticLimit] {
        guard let project, !project.isEmpty else { return [] }
        var allMetrics: [[String: Any]] = []
        var pageToken: String?
        repeat {
            var url = "https://serviceusage.googleapis.com/v1beta1/projects/\(project)" +
                "/services/generativelanguage.googleapis.com/consumerQuotaMetrics?view=FULL"
            if let pageToken { url += "&pageToken=\(pageToken)" }
            guard let reqURL = URL(string: url),
                  let (data, status) = try? await http.send(HTTPRequest(method: "GET", url: reqURL, headers: headers)),
                  status == 200
            else { return [] }
            allMetrics += GeminiServiceUsageParser.parseMetrics(data)
            pageToken = GeminiServiceUsageParser.nextPageToken(data)
        } while pageToken != nil
        return GeminiServiceUsageParser.parseMetrics(allMetrics)
    }

    /// Not switchable, and AccountTray no longer reads `agy`'s sign-in: there is no active account.
    public func currentActiveEmail() -> String? { nil }
}

/// In-process access tokens, by `Account.poolKey`, for grants AccountTray may refresh but not store.
actor GeminiTokenMemo {
    private var byKey: [String: GeminiCred] = [:]
    func get(_ key: String) -> GeminiCred? { byKey[key] }
    func set(_ c: GeminiCred, for key: String) { byKey[key] = c }
}

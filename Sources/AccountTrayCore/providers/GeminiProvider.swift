import Foundation

public struct GeminiProvider: Provider {
    public let id = ProviderID.gemini
    let http: HTTPClient
    let antigravityCredential: AntigravityCredentialSource?
    let localProbe: AntigravityLocalQuotaProbe?
    public init(http: HTTPClient = URLSessionHTTPClient(), nativeStore: SecretStore? = nil) {
        self.http = http
        self.antigravityCredential = nativeStore.map(AntigravityCredentialSource.init(store:))
        self.localProbe = nil
    }
    init(http: HTTPClient, nativeStore: SecretStore?, localProbe: AntigravityLocalQuotaProbe) {
        self.http = http
        self.antigravityCredential = nativeStore.map(AntigravityCredentialSource.init(store:))
        self.localProbe = localProbe
    }

    public func fetchUsage(_ cred: Credential, account: Account) async throws -> UsageReport {
        guard case let .gemini(c) = cred else { return UsageReport() }
        // agy owns and rotates this grant; AccountTray only borrows its current access token.
        let native = antigravityCredential?.read()
        let nativeEmail = native?.idToken.flatMap { JWT.decodePayload($0)?["email"] as? String }
        let nativeMatches = nativeEmail?.caseInsensitiveCompare(account.email) == .orderedSame
        let nativeFresh = native?.expiry.map { $0 > Date() } ?? true
        let accessToken = nativeMatches && nativeFresh ? native!.accessToken : c.accessToken
        let h = ["Authorization": "Bearer \(accessToken)", "Content-Type": "application/json",
                 "User-Agent": "antigravity"]
        let (summaryData, summaryStatus) = try await http.send(HTTPRequest(method: "POST",
            url: URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuotaSummary")!,
            headers: h, body: Data("{}".utf8)))
        var summary = summaryStatus == 200 ? GeminiQuotaParser.parseQuotaSummary(summaryData) : nil
        if summary == nil, nativeMatches, let localData = await localProbe?.fetch() {
            summary = GeminiQuotaParser.parseQuotaSummary(localData)
        }
        let (lData, _) = try await http.send(HTTPRequest(method: "POST",
            url: URL(string: "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!,
            headers: h,
            body: try? JSONSerialization.data(withJSONObject: ["metadata": ["ideType": "IDE_UNSPECIFIED", "pluginType": "GEMINI"]])))
        let load = try GeminiQuotaParser.parseLoad(lData)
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
        }
        let staticLimits = await fetchStaticLimits(project: account.gcpProject, headers: h)
        return UsageReport(plan: load.tier, windows: windows, buckets: buckets, staticLimits: staticLimits)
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

    public func currentActiveEmail() -> String? {
        if let idToken = antigravityCredential?.read()?.idToken,
           let email = JWT.decodePayload(idToken)?["email"] as? String { return email }
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/oauth_creds.json")
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let idToken = obj["id_token"] as? String else { return nil }
        return JWT.decodePayload(idToken)?["email"] as? String
    }
}

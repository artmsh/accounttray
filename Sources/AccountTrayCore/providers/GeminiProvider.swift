import Foundation

public struct GeminiProvider: Provider {
    public let id = ProviderID.gemini
    let http: HTTPClient
    public init(http: HTTPClient = URLSessionHTTPClient()) { self.http = http }

    public func fetchUsage(_ cred: Credential, account: Account) async throws -> UsageReport {
        guard case let .gemini(c) = cred else { return UsageReport() }
        let h = ["Authorization": "Bearer \(c.accessToken)", "Content-Type": "application/json"]
        let (lData, _) = try await http.send(HTTPRequest(method: "POST",
            url: URL(string: "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!,
            headers: h,
            body: try? JSONSerialization.data(withJSONObject: ["metadata": ["ideType": "IDE_UNSPECIFIED", "pluginType": "GEMINI"]])))
        let load = try GeminiQuotaParser.parseLoad(lData)
        var buckets: [Bucket] = []
        if let project = load.project {
            let (qData, status) = try await http.send(HTTPRequest(method: "POST",
                url: URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota")!,
                headers: h, body: try? JSONSerialization.data(withJSONObject: ["project": project])))
            if status == 200 { buckets = (try? GeminiQuotaParser.parseQuota(qData)) ?? [] }
            // 403 (enterprise/Workspace) → leave buckets empty, show tier only.
        }
        let staticLimits = await fetchStaticLimits(project: account.gcpProject, headers: h)
        return UsageReport(plan: load.tier, buckets: buckets, staticLimits: staticLimits)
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
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/oauth_creds.json")
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let idToken = obj["id_token"] as? String else { return nil }
        return JWT.decodePayload(idToken)?["email"] as? String
    }
}

import Foundation

public struct GeminiProvider: Provider {
    public let id = ProviderID.gemini
    let http: HTTPClient
    public init(http: HTTPClient = URLSessionHTTPClient()) { self.http = http }

    public func fetchUsage(_ cred: Credential) async throws -> UsageReport {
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
        return UsageReport(plan: load.tier, buckets: buckets)
    }

    public func currentActiveEmail() -> String? {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/oauth_creds.json")
        guard let data = try? Data(contentsOf: url),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let idToken = obj["id_token"] as? String else { return nil }
        return JWT.decodePayload(idToken)?["email"] as? String
    }
}

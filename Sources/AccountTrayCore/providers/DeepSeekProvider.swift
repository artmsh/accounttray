import Foundation

public struct DeepSeekProvider: Provider {
    public let id = ProviderID.deepseek
    let http: HTTPClient
    let baseURL: String
    public init(http: HTTPClient = URLSessionHTTPClient(), baseURL: String = "https://api.deepseek.com") {
        self.http = http; self.baseURL = baseURL
    }

    public func fetchUsage(_ cred: Credential, account _: Account) async throws -> UsageReport {
        guard case let .deepseek(key) = cred else { return UsageReport() }
        let (data, _) = try await http.send(HTTPRequest(method: "GET",
            url: URL(string: "\(baseURL)/user/balance")!,
            headers: ["Authorization": "Bearer \(key)", "Accept": "application/json"]))
        return UsageReport(balance: try DeepSeekBalanceParser.parse(data))
    }

    public func currentActiveEmail() -> String? { nil } // no active concept
}

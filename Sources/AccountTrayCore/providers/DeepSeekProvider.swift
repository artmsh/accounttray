import Foundation

public struct DeepSeekProvider: Provider {
    public enum ProviderError: Error { case badBaseURL, http(Int) }

    public let id = ProviderID.deepseek
    let http: HTTPClient
    let baseURL: String
    public init(http: HTTPClient = URLSessionHTTPClient(), baseURL: String = "https://api.deepseek.com") {
        self.http = http; self.baseURL = baseURL
    }

    public func fetchUsage(_ cred: Credential, account _: Account) async throws -> UsageReport {
        guard case let .deepseek(key) = cred else { return UsageReport() }
        guard let url = URL(string: "\(baseURL)/user/balance") else { throw ProviderError.badBaseURL }
        let (data, status) = try await http.send(HTTPRequest(method: "GET",
            url: url,
            headers: ["Authorization": "Bearer \(key)", "Accept": "application/json"]))
        // Auth/rate-limit/5xx bodies are not balances; parsing them would report a bogus figure.
        guard status == 200 else { throw ProviderError.http(status) }
        return UsageReport(balance: try DeepSeekBalanceParser.parse(data))
    }

    public func currentActiveEmail() -> String? { nil } // no active concept
}

import Foundation

public struct HTTPRequest: Sendable {
    public var method: String
    public var url: URL
    public var headers: [String: String]
    public var body: Data?
    public init(method: String, url: URL, headers: [String: String] = [:], body: Data? = nil) {
        self.method = method; self.url = url; self.headers = headers; self.body = body
    }
}

public protocol HTTPClient: Sendable {
    func send(_ req: HTTPRequest) async throws -> (Data, Int)
}

public struct URLSessionHTTPClient: HTTPClient {
    public init() {}
    public func send(_ req: HTTPRequest) async throws -> (Data, Int) {
        var r = URLRequest(url: req.url)
        r.httpMethod = req.method
        r.httpBody = req.body
        for (k, v) in req.headers { r.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await URLSession.shared.data(for: r)
        return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
    }
}

public final class StubHTTPClient: HTTPClient, @unchecked Sendable {
    public struct Stub { public var status: Int; public var body: Data
        public init(status: Int, body: Data) { self.status = status; self.body = body } }
    public var responses: [String: Stub] = [:]
    public init() {}
    public func send(_ req: HTTPRequest) async throws -> (Data, Int) {
        guard let s = responses[req.url.absoluteString] else { return (Data(), 404) }
        return (s.body, s.status)
    }
}

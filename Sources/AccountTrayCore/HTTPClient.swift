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

/// Test double. `@unchecked Sendable` is only honest because every access to `responses` goes
/// through the lock — tests hand the same stub to concurrently running provider tasks.
public final class StubHTTPClient: HTTPClient, @unchecked Sendable {
    public struct Stub: Sendable { public var status: Int; public var body: Data
        public init(status: Int, body: Data) { self.status = status; self.body = body } }
    private var _responses: [String: Stub] = [:]
    private let lock = NSLock()
    public var responses: [String: Stub] {
        get { lock.lock(); defer { lock.unlock() }; return _responses }
        set { lock.lock(); _responses = newValue; lock.unlock() }
    }
    public init() {}
    public func send(_ req: HTTPRequest) async throws -> (Data, Int) {
        // `withLock` rather than lock()/unlock(): the latter is unavailable in async contexts.
        guard let s = lock.withLock({ _responses[req.url.absoluteString] }) else {
            return (Data(), 404)
        }
        return (s.body, s.status)
    }
}

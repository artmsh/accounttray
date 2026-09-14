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

/// Refuses every request without touching the network. What the app target's defaults resolve to
/// under `swift test`, so a test that forgets to inject a stub fails a fetch instead of calling a
/// provider with a real account's token.
public struct OfflineHTTPClient: HTTPClient {
    public init() {}
    public func send(_ req: HTTPRequest) async throws -> (Data, Int) {
        throw URLError(.notConnectedToInternet)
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
    private var _seen: [String] = []
    /// Every URL asked for, in order — so a test can assert what was *not* called (a metered
    /// endpoint) as well as the exact shape of what was.
    public var seen: [String] { lock.withLock { _seen } }
    public init() {}
    public func send(_ req: HTTPRequest) async throws -> (Data, Int) {
        // `withLock` rather than lock()/unlock(): the latter is unavailable in async contexts.
        let s = lock.withLock { () -> Stub? in
            _seen.append(req.url.absoluteString)
            return _responses[req.url.absoluteString]
        }
        guard let s else {
            return (Data(), 404)
        }
        return (s.body, s.status)
    }
}

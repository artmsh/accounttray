import Foundation

/// A minimal TCP server that captures one OAuth callback redirect.
/// Uses BSD sockets + GCD (NWListener fails without a network entitlement in SwiftPM test builds).
public final class LoopbackServer: @unchecked Sendable {
    public struct Callback: Sendable { public let code: String?; public let state: String? }
    public enum LoopbackError: Error { case timeout, bindFailed }

    private let fd: Int32
    private let path: String
    public let port: Int
    private var continuation: CheckedContinuation<Callback, Error>?
    private let lock = NSLock()

    /// - Parameter port: 0 picks an OS-assigned ephemeral port (Gemini — no fixed redirect_uri
    ///   requirement). Codex's OAuth client only allow-lists `http://localhost:1455/auth/callback`
    ///   (same as the official Codex CLI), so its caller must pass `1455` explicitly — any other
    ///   port is rejected by `auth.openai.com` with `invalid_authorize_request`.
    public init(path: String, port: Int = 0) throws {
        self.path = path
        let sock = socket(AF_INET, SOCK_STREAM, 0)
        guard sock >= 0 else { throw LoopbackError.bindFailed }
        var yes: Int32 = 1
        setsockopt(sock, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_in()
        addr.sin_family = UInt8(AF_INET)
        addr.sin_port = UInt16(port).bigEndian
        addr.sin_addr.s_addr = INADDR_LOOPBACK.bigEndian
        let bindResult = withUnsafeMutablePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(sock, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
            }
        }
        guard bindResult == 0 else { close(sock); throw LoopbackError.bindFailed }
        var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
        withUnsafeMutablePointer(to: &addr) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getsockname(sock, $0, &addrLen)
            }
        }
        listen(sock, 5)
        self.fd = sock
        self.port = Int(UInt16(bigEndian: addr.sin_port))
    }

    /// Await the first callback, then stop listening.
    public func waitForCallback(timeout: TimeInterval) async throws -> Callback {
        return try await withThrowingTaskGroup(of: Callback.self) { group in
            group.addTask {
                try await withCheckedThrowingContinuation { c in
                    self.lock.lock(); self.continuation = c; self.lock.unlock()
                    self.startAccepting()
                }
            }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                throw LoopbackError.timeout
            }
            let first = try await group.next()!
            group.cancelAll()
            close(self.fd)
            return first
        }
    }

    private func startAccepting() {
        DispatchQueue.global().async {
            var clientAddr = sockaddr_in()
            var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
            let clientFd = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    accept(self.fd, $0, &addrLen)
                }
            }
            guard clientFd >= 0 else { return }
            var buf = [UInt8](repeating: 0, count: 8192)
            let n = read(clientFd, &buf, buf.count - 1)
            defer { close(clientFd) }
            guard n > 0, let req = String(bytes: buf.prefix(n), encoding: .utf8) else { return }
            // First line: "GET /path?... HTTP/1.1"
            let firstLine = req.split(separator: "\r\n").first.map(String.init) ?? ""
            let target = firstLine.split(separator: " ").dropFirst().first.map(String.init) ?? ""
            guard target.hasPrefix(self.path),
                  let comps = URLComponents(string: "http://x\(target)") else { return }
            let code = comps.queryItems?.first { $0.name == "code" }?.value
            let state = comps.queryItems?.first { $0.name == "state" }?.value
            let html = "HTTP/1.1 200 OK\r\nContent-Type: text/html\r\nConnection: close\r\n\r\n<html><body>You can close this window.</body></html>"
            _ = html.withCString { write(clientFd, $0, strlen($0)) }
            self.resume(.init(code: code, state: state))
        }
    }

    private func resume(_ cb: Callback) {
        lock.lock(); let c = continuation; continuation = nil; lock.unlock()
        c?.resume(returning: cb)
    }
}

import Foundation

/// A minimal TCP server that captures one OAuth callback redirect.
/// Uses BSD sockets + GCD (NWListener fails without a network entitlement in SwiftPM test builds).
public final class LoopbackServer: @unchecked Sendable {
    /// `error` is the provider's refusal (`access_denied`, …) when it redirected without a code.
    public struct Callback: Sendable {
        public let code: String?; public let state: String?; public var error: String? = nil
    }
    public enum LoopbackError: Error { case timeout, bindFailed }

    private let fd: Int32
    private let path: String
    public let port: Int

    private var continuation: CheckedContinuation<Callback, Error>?
    /// Set when the outcome is decided before a waiter has installed its continuation.
    private var earlyResult: Result<Callback, Error>?
    private var finished = false
    private var socketClosed = false
    private let lock = NSLock()

    /// - Parameter port: 0 picks an OS-assigned ephemeral port (Gemini — no fixed redirect_uri
    ///   requirement). Codex's OAuth client only allow-lists `http://localhost:1455/auth/callback`
    ///   (same as the official Codex CLI), so its caller must pass `1455` explicitly — any other
    ///   port is rejected by `auth.openai.com` with `invalid_authorize_request`.
    public init(path: String, port: Int = 0) throws {
        // UInt16(port) below traps outside this range, and a caller computing a port is exactly
        // the code that can get it wrong.
        guard (0...65535).contains(port) else { throw LoopbackError.bindFailed }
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
    ///
    /// The timeout is delivered by resuming the waiter directly rather than by racing tasks in a
    /// group: a cancelled `withCheckedThrowingContinuation` is never resumed, so a group-based
    /// race would leave the accept task parked forever and hang this call instead of throwing.
    public func waitForCallback(timeout: TimeInterval) async throws -> Callback {
        let timeoutTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
            guard !Task.isCancelled else { return }
            self?.finish(.failure(LoopbackError.timeout))
        }
        defer { timeoutTask.cancel(); closeSocket() }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                lock.lock()
                if let early = earlyResult {
                    earlyResult = nil
                    lock.unlock()
                    c.resume(with: early)
                    return
                }
                continuation = c
                lock.unlock()
                startAccepting()
            }
        } onCancel: {
            finish(.failure(CancellationError()))
        }
    }

    /// Resume the waiter exactly once and stop listening.
    private func finish(_ result: Result<Callback, Error>) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        finished = true
        let c = continuation
        continuation = nil
        if c == nil { earlyResult = result }
        lock.unlock()
        closeSocket()   // also unblocks a thread parked in accept()
        c?.resume(with: result)
    }

    deinit { closeSocket() }   // a server that is never awaited must not leak its listener

    private func closeSocket() {
        lock.lock()
        let shouldClose = !socketClosed
        socketClosed = true
        lock.unlock()
        guard shouldClose else { return }
        shutdown(fd, SHUT_RDWR)
        close(fd)
    }

    private var isFinished: Bool {
        lock.lock(); defer { lock.unlock() }; return finished
    }

    private func startAccepting() {
        DispatchQueue.global().async { [self] in
            while !isFinished {
                var clientAddr = sockaddr_in()
                var addrLen = socklen_t(MemoryLayout<sockaddr_in>.size)
                let clientFd = withUnsafeMutablePointer(to: &clientAddr) { ptr in
                    ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        accept(fd, $0, &addrLen)
                    }
                }
                guard clientFd >= 0 else {
                    if errno == EINTR { continue }
                    return   // listener closed by success, timeout or cancellation
                }
                let captured = handle(clientFd: clientFd)
                close(clientFd)
                // A browser preconnect, a /favicon.ico fetch or a wrong-path probe must not
                // consume the one accept the real OAuth callback needs — keep listening.
                if captured { return }
            }
        }
    }

    /// Returns true when this request was the awaited OAuth callback.
    private func handle(clientFd: Int32) -> Bool {
        var buf = [UInt8](repeating: 0, count: 8192)
        let n = read(clientFd, &buf, buf.count - 1)
        guard n > 0, let req = String(bytes: buf.prefix(n), encoding: .utf8) else { return false }
        // First line: "GET /path?... HTTP/1.1"
        let firstLine = req.split(separator: "\r\n").first.map(String.init) ?? ""
        let target = firstLine.split(separator: " ").dropFirst().first.map(String.init) ?? ""
        // Exact path, not a prefix: `hasPrefix` would also accept /auth/callbackevil.
        guard let comps = URLComponents(string: "http://x\(target)"), comps.path == path else {
            respond(clientFd, status: "404 Not Found", body: "Not found.")
            return false
        }
        let code = comps.queryItems?.first { $0.name == "code" }?.value
        let state = comps.queryItems?.first { $0.name == "state" }?.value
        let error = comps.queryItems?.first { $0.name == "error" }?.value
        respond(clientFd, status: "200 OK", body: "<html><body>You can close this window.</body></html>")
        finish(.success(.init(code: code, state: state, error: error)))
        return true
    }

    private func respond(_ clientFd: Int32, status: String, body: String) {
        let http = "HTTP/1.1 \(status)\r\nContent-Type: text/html\r\nConnection: close\r\n\r\n\(body)"
        _ = http.withCString { write(clientFd, $0, strlen($0)) }
    }
}

import Testing
import Foundation
@testable import AccountTrayCore

@Test func loopbackCapturesCodeAndState() async throws {
    let server = try LoopbackServer(path: "/callback")
    let port = server.port
    async let captured = server.waitForCallback(timeout: 5)

    // Drive the callback like a browser redirect would.
    let url = URL(string: "http://127.0.0.1:\(port)/callback?code=ABC&state=XYZ")!
    _ = try? await URLSession.shared.data(from: url)

    let result = try await captured
    #expect(result.code == "ABC")
    #expect(result.state == "XYZ")
}

/// The timeout must actually surface. A task-group race cannot deliver it: cancelling a
/// `withCheckedThrowingContinuation` never resumes it, so the call would hang instead.
@Test func loopbackTimesOutInsteadOfHanging() async throws {
    let server = try LoopbackServer(path: "/callback")
    let started = Date()
    await #expect(throws: LoopbackServer.LoopbackError.self) {
        _ = try await server.waitForCallback(timeout: 0.3)
    }
    #expect(Date().timeIntervalSince(started) < 3)
}

/// Browser preconnects and /favicon.ico hit the listener before the redirect does; they must not
/// consume the one accept the real callback needs.
@Test func loopbackIgnoresNonCallbackRequests() async throws {
    let server = try LoopbackServer(path: "/callback")
    let port = server.port
    async let captured = server.waitForCallback(timeout: 5)

    _ = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/favicon.ico")!)
    _ = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/callback?code=ABC&state=XYZ")!)

    let result = try await captured
    #expect(result.code == "ABC")
    #expect(result.state == "XYZ")
}

/// The redirect path must match exactly — a prefix match would also answer /callbackevil.
@Test func loopbackIgnoresPathPrefixImposters() async throws {
    let server = try LoopbackServer(path: "/callback")
    let port = server.port
    async let captured = server.waitForCallback(timeout: 5)

    _ = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/callbackevil?code=BAD&state=BAD")!)
    _ = try? await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/callback?code=ABC&state=XYZ")!)

    let result = try await captured
    #expect(result.code == "ABC")
}

@Test func loopbackRejectsOutOfRangePort() {
    #expect(throws: LoopbackServer.LoopbackError.self) { _ = try LoopbackServer(path: "/x", port: 70_000) }
    #expect(throws: LoopbackServer.LoopbackError.self) { _ = try LoopbackServer(path: "/x", port: -1) }
}

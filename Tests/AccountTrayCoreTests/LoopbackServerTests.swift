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

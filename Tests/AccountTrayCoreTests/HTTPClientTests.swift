import Testing
import Foundation
@testable import AccountTrayCore

@Test func stubReturnsProgrammedResponse() async throws {
    let stub = StubHTTPClient()
    stub.responses["https://x/usage"] = .init(status: 200, body: Data("ok".utf8))
    let (data, status) = try await stub.send(HTTPRequest(method: "GET", url: URL(string: "https://x/usage")!))
    #expect(status == 200)
    #expect(data == Data("ok".utf8))
}

import Testing
import Foundation
@testable import AccountTrayCore

@Test func inMemoryStoreRoundTrips() throws {
    let s = InMemorySecretStore()
    try s.set(Data("hello".utf8), service: "svc", account: "a")
    #expect(s.get(service: "svc", account: "a") == Data("hello".utf8))
    try s.set(Data("world".utf8), service: "svc", account: "a")   // update
    #expect(s.get(service: "svc", account: "a") == Data("world".utf8))
    try s.delete(service: "svc", account: "a")
    #expect(s.get(service: "svc", account: "a") == nil)
}

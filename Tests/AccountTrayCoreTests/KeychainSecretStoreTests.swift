import Testing
import Foundation
@testable import AccountTrayCore

@Test func keychainRoundTripWithTempService() throws {
    let svc = "dev.corevector.accounttray.test.\(UUID().uuidString)"
    let store = KeychainSecretStore()
    defer { try? store.delete(service: svc, account: "a") }
    try store.set(Data("v1".utf8), service: svc, account: "a")
    #expect(store.get(service: svc, account: "a") == Data("v1".utf8))
    try store.set(Data("v2".utf8), service: svc, account: "a")   // exercises update path
    #expect(store.get(service: svc, account: "a") == Data("v2".utf8))
}

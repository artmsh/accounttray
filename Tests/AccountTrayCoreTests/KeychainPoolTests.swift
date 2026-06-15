import Testing
import Foundation
@testable import AccountTrayCore

@Test func poolStoresAndLoadsTypedCredential() throws {
    let pool = KeychainPool(store: InMemorySecretStore())
    let acc = Account(provider: .deepseek, email: "work")
    try pool.save(.deepseek(apiKey: "sk-1"), for: acc)
    guard case let .deepseek(k) = pool.load(for: acc) else { Issue.record("missing"); return }
    #expect(k == "sk-1")
}

@Test func poolRoundTripsClaude() throws {
    let pool = KeychainPool(store: InMemorySecretStore())
    let acc = Account(provider: .claude, email: "a@b")
    try pool.save(.claude(ClaudeCred(accessToken: "AT", scopes: ["user:profile"])), for: acc)
    guard case let .claude(c) = pool.load(for: acc) else { Issue.record("missing"); return }
    #expect(c.accessToken == "AT")
}

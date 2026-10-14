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

/// switchyard reads `accounttray/gemini:<email>` and `accounttray/codex:<email>` straight out of the
/// vault (docs/VAULT.md, *Consumer contract*). A renamed field, tag or item name breaks the router
/// silently, so the exact stored shape is pinned here.
@Test func vaultItemShapeIsAConsumerContract() throws {
    let store = InMemorySecretStore()
    let pool = KeychainPool(store: store)
    func stored(_ acc: Account) throws -> [String: Any] {
        let raw = try #require(store.get(service: KeychainPool.service, account: acc.poolKey))
        return try #require(try JSONSerialization.jsonObject(with: raw) as? [String: Any])
    }

    let gemini = Account(provider: .gemini, email: "a@x")
    #expect(VaultSecretStore.itemName(service: KeychainPool.service, account: gemini.poolKey,
                                      poolService: KeychainPool.service) == "accounttray/gemini:a@x")
    try pool.save(.gemini(GeminiCred(accessToken: "at", refreshToken: "rt", idToken: "id",
                                     expiryDate: 1_700_000_000_000, scope: "s", tokenType: "Bearer",
                                     clientID: "cid", project: "proj", tier: "Pro")), for: gemini)
    let g = try stored(gemini)
    #expect(g["tag"] as? String == "gemini")
    let gv = try #require(g["v"] as? [String: Any])
    #expect(Set(gv.keys) == ["accessToken", "refreshToken", "idToken", "expiryDate", "scope",
                             "tokenType", "clientID", "project", "tier"])
    #expect((gv["expiryDate"] as? NSNumber)?.int64Value == 1_700_000_000_000)  // ms, not seconds

    let codex = Account(provider: .codex, email: "a@x")
    #expect(VaultSecretStore.itemName(service: KeychainPool.service, account: codex.poolKey,
                                      poolService: KeychainPool.service) == "accounttray/codex:a@x")
    try pool.save(.codex(CodexCred(accessToken: "at", accountId: "acc", idToken: "id",
                                   refreshToken: "rt", lastRefresh: "2026-10-14T00:00:00Z")), for: codex)
    let c = try stored(codex)
    #expect(c["tag"] as? String == "codex")
    let cv = try #require(c["v"] as? [String: Any])
    #expect(Set(cv.keys) == ["accessToken", "accountId", "idToken", "refreshToken", "lastRefresh"])
}

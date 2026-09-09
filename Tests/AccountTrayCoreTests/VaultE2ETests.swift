import Testing
import Foundation
@testable import AccountTrayCore

/// End-to-end against a real Bitwarden-compatible server, because the parts most likely to be
/// wrong are the ones a fake cannot check: the exact prelogin/token/sync shapes, the form encoding
/// of the password hash, and whether the server accepts an item this client built.
///
/// Opt-in — `swift test` stays hermetic and offline without these:
///
///     ACCOUNTTRAY_E2E_VAULT_URL=https://vault.example.com \
///     ACCOUNTTRAY_E2E_VAULT_EMAIL=... ACCOUNTTRAY_E2E_VAULT_PASSWORD=... swift test --filter E2E
///
/// Point it at a throwaway account. It creates, rewrites and trashes items under
/// `accounttray/e2e-<uuid>` and does not touch anything else in the vault.
private func e2eConfig() -> VaultConfig? {
    let env = ProcessInfo.processInfo.environment
    guard let raw = env["ACCOUNTTRAY_E2E_VAULT_URL"], let url = URL(string: raw),
          let email = env["ACCOUNTTRAY_E2E_VAULT_EMAIL"],
          let password = env["ACCOUNTTRAY_E2E_VAULT_PASSWORD"]
    else { return nil }
    return VaultConfig(serverURL: url, email: email, password: password)
}

@Test func e2eLogsInAndRoundTripsACredentialThroughARealVault() async throws {
    guard let config = e2eConfig() else { return }
    let store = VaultSecretStore(config: config, firstLoadTimeout: 60)
    let account = Account(provider: .codex, email: "e2e-\(UUID().uuidString)@example.com")
    let cred = CodexCred(accessToken: "AT", accountId: "ACC-9", idToken: "ID", refreshToken: "RT", lastRefresh: "T")
    let pool = KeychainPool(store: store)

    try pool.save(.codex(cred), for: account)
    guard case .ready = store.status else { Issue.record("vault not ready: \(store.status)"); return }

    // Read back through this process's map…
    guard case .codex(let same)? = pool.load(for: account) else { Issue.record("no credential"); return }
    #expect(same == cred)

    // …and through a *second* client, which is the read that proves it is really in the vault
    // and really decryptable — not merely remembered by the writer.
    let reader = VaultSecretStore(config: config, firstLoadTimeout: 60)
    guard case .codex(let fromServer)? = KeychainPool(store: reader).load(for: account) else {
        Issue.record("second client could not read the item back: \(reader.status)"); return
    }
    #expect(fromServer == cred)

    // Rewrite, not duplicate: the second client must see the update, once.
    let rotated = CodexCred(accessToken: "AT2", accountId: "ACC-9", idToken: "ID", refreshToken: "RT2", lastRefresh: "T2")
    try pool.save(.codex(rotated), for: account)
    let afterUpdate = VaultSecretStore(config: config, firstLoadTimeout: 60)
    guard case .codex(let updated)? = KeychainPool(store: afterUpdate).load(for: account) else {
        Issue.record("update not visible"); return
    }
    #expect(updated == rotated)

    try pool.delete(account)
    let afterDelete = VaultSecretStore(config: config, firstLoadTimeout: 60)
    #expect(KeychainPool(store: afterDelete).load(for: account) == nil)
}

/// A wrong password must read as a wrong password, not as an empty vault — the difference decides
/// whether the Settings pane tells the user to fix their config or leaves them guessing.
@Test func e2eReportsABadPasswordAsSuch() async throws {
    guard var config = e2eConfig() else { return }
    config.password += "-wrong"
    let vault = BitwardenVault(config: config)
    #expect(throws: BitwardenVault.VaultError.invalidMasterPassword) { try vault.unlock() }
}

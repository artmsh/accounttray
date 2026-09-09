import Testing
import Foundation
@testable import AccountTrayCore

@Test func activateClaudeMergesIntoNativeKeychain() throws {
    let store = InMemorySecretStore()
    // simulate Claude Code's existing item with mcpOAuth
    let existing = #"{"claudeAiOauth":{"accessToken":"OLD"},"mcpOAuth":{"gh":1}}"#
    try store.set(Data(existing.utf8), service: "Claude Code-credentials", account: "art")

    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("writer-\(UUID().uuidString)")
    let record = dir.appendingPathComponent("active-claude.json")
    defer { try? FileManager.default.removeItem(at: dir) }
    let writer = ActiveAccountWriter(secretStore: store, claudeAccount: "art", claudeSwitchRecordURL: record)
    try writer.activateClaude(ClaudeCred(accessToken: "NEW", scopes: []), email: "new@x")

    let blob = store.get(service: "Claude Code-credentials", account: "art")!
    let obj = try JSONSerialization.jsonObject(with: blob) as! [String: Any]
    #expect((obj["claudeAiOauth"] as! [String: Any])["accessToken"] as? String == "NEW")
    #expect(obj["mcpOAuth"] != nil) // preserved

    // The switch is recorded, because detection reads that record instead of re-reading — and
    // re-prompting for — this keychain item on every refresh.
    #expect(ClaudeActiveMarker.readSwitchRecord(at: record)?.email == "new@x")
}

@Test func activateCodexWritesAtomicAuthJson() throws {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("codex-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    let authPath = dir.appendingPathComponent("auth.json")

    let writer = ActiveAccountWriter(secretStore: InMemorySecretStore(),
                                     claudeAccount: "art", codexAuthURL: authPath)
    let cred = CodexCred(accessToken: "at", accountId: "acc", idToken: "id",
                         refreshToken: "rt", lastRefresh: "2026-06-08T16:45:26Z")
    try writer.activateCodex(cred)

    let written = try Data(contentsOf: authPath)
    let back = try CodexAuthFile.parse(written)
    #expect(back.accessToken == "at")
    #expect(back.lastRefresh == "2026-06-08T16:45:26Z") // carried verbatim
}

/// End-to-end for `activateCodex` on a machine that has never run Codex: the directory must be
/// created, created private (it holds a 0600 credential), and the file must be real JSON — a
/// serialization failure must throw rather than blank out the CLI's auth.json.
@Test func activateCodexCreatesAPrivateDirectoryAndValidJSON() throws {
    let root = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("aaw-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: root) }
    let authURL = root.appendingPathComponent(".codex/auth.json")

    let writer = ActiveAccountWriter(secretStore: InMemorySecretStore(), codexAuthURL: authURL)
    let cred = CodexCred(accessToken: "at", accountId: "acc", idToken: "id",
                         refreshToken: "rt", lastRefresh: "2026-06-08T16:45:26Z")
    try writer.activateCodex(cred)

    let fm = FileManager.default
    let dirPerms = try fm.attributesOfItem(atPath: authURL.deletingLastPathComponent().path)[.posixPermissions] as! NSNumber
    #expect(dirPerms.int16Value == 0o700)
    let filePerms = try fm.attributesOfItem(atPath: authURL.path)[.posixPermissions] as! NSNumber
    #expect(filePerms.int16Value == 0o600)
    #expect(try CodexAuthFile.parse(Data(contentsOf: authURL)) == cred)
}

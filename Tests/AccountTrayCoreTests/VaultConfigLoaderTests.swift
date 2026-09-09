import Testing
import Foundation
@testable import AccountTrayCore

private func tempFile(_ json: String) throws -> URL {
    let dir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("vaultcfg-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let url = dir.appendingPathComponent("vault.json")
    try Data(json.utf8).write(to: url)
    return url
}

/// No file and no environment is the ordinary case, and it is not an error: the app keeps using
/// the keychain, and nobody who never asked for a vault sees a word about one.
@Test func noConfigMeansNoVault() throws {
    let missing = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nope-\(UUID().uuidString).json")
    #expect(try VaultConfigLoader.load(from: missing, environment: [:]) == nil)
}

@Test func readsTheThreeFieldsFromTheFile() throws {
    let url = try tempFile(#"{"url":"https://vault.example.com","email":"a@x","password":"pw"}"#)
    let cfg = try VaultConfigLoader.load(from: url, environment: [:])
    #expect(cfg?.serverURL.absoluteString == "https://vault.example.com")
    #expect(cfg?.email == "a@x")
    #expect(cfg?.password == "pw")
}

/// A half-written config is a typo, not a preference. Reporting it beats falling back to the
/// keychain silently and leaving the user to wonder why their vault "did nothing".
@Test func aHalfWrittenConfigIsReportedRatherThanIgnored() throws {
    let url = try tempFile(#"{"url":"https://vault.example.com","email":"a@x"}"#)
    #expect(throws: VaultConfigLoader.LoadError.incomplete(["password"])) {
        try VaultConfigLoader.load(from: url, environment: [:])
    }
}

@Test func aUnusableURLIsReported() throws {
    let url = try tempFile(#"{"url":"vault.example.com","email":"a@x","password":"pw"}"#)
    #expect(throws: VaultConfigLoader.LoadError.badURL("vault.example.com")) {
        try VaultConfigLoader.load(from: url, environment: [:])
    }
}

/// The environment is the override, not the source: a GUI app launched from Finder has none, so
/// the file has to work on its own — but `swift run` and CI want to point somewhere else.
@Test func theEnvironmentOverridesTheFile() throws {
    let url = try tempFile(#"{"url":"https://vault.example.com","email":"a@x","password":"pw"}"#)
    let cfg = try VaultConfigLoader.load(from: url, environment: ["ACCOUNTTRAY_VAULT_EMAIL": "b@y"])
    #expect(cfg?.email == "b@y")
    #expect(cfg?.password == "pw")
}

/// `passwordFile` keeps the password out of a config file the user may want to sync or diff.
@Test func readsThePasswordFromAPasswordFile() throws {
    let url = try tempFile(#"{"url":"https://vault.example.com","email":"a@x"}"#)
    let pwFile = url.deletingLastPathComponent().appendingPathComponent("pw")
    try Data("secret\n".utf8).write(to: pwFile)   // trailing newline is the shell's, not the password's
    let cfg = try VaultConfigLoader.load(from: url, environment: ["ACCOUNTTRAY_VAULT_PASSWORD_FILE": pwFile.path])
    #expect(cfg?.password == "secret")
}

@Test func anUnreadablePasswordFileIsReported() throws {
    let url = try tempFile(#"{"url":"https://vault.example.com","email":"a@x","passwordFile":"/nope/nowhere"}"#)
    #expect(throws: VaultConfigLoader.LoadError.unreadablePasswordFile("/nope/nowhere")) {
        try VaultConfigLoader.load(from: url, environment: [:])
    }
}

/// The file is the only thing guarding the password — no prompt stands in front of it — so its
/// mode is worth checking out loud.
@Test func flagsAConfigAnyoneCanRead() throws {
    let url = try tempFile(#"{"url":"https://vault.example.com","email":"a@x","password":"pw"}"#)
    try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
    #expect(VaultConfigLoader.isOverlyPermissive(url))
    try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    #expect(!VaultConfigLoader.isOverlyPermissive(url))
}

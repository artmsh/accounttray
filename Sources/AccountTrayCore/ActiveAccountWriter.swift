import Foundation

public struct ActiveAccountWriter {
    let secretStore: SecretStore
    let claudeService: String
    let claudeAccount: String
    let codexAuthURL: URL

    public init(secretStore: SecretStore,
                claudeService: String = "Claude Code-credentials",
                claudeAccount: String = NSUserName(),
                codexAuthURL: URL = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent(".codex/auth.json")) {
        self.secretStore = secretStore
        self.claudeService = claudeService
        self.claudeAccount = claudeAccount
        self.codexAuthURL = codexAuthURL
    }

    /// Read-merge-write the Claude keychain item, preserving mcpOAuth + unknown keys.
    public func activateClaude(_ cred: ClaudeCred) throws {
        let existing = secretStore.get(service: claudeService, account: claudeAccount)
        let merged = try ClaudeMerge.merge(existing: existing, newCred: cred)
        try secretStore.set(merged, service: claudeService, account: claudeAccount)
    }

    /// Atomically overwrite ~/.codex/auth.json (0600, backup, OPENAI_API_KEY null, last_refresh carried).
    public func activateCodex(_ cred: CodexCred) throws {
        try AtomicFile.write(CodexAuthFile.serialize(cred), to: codexAuthURL)   // serialize throws
    }
}

import Foundation

public struct ActiveAccountWriter {
    let secretStore: SecretStore
    let claudeService: String
    let claudeAccount: String
    let codexAuthURL: URL
    let claudeSwitchRecordURL: URL

    public init(secretStore: SecretStore,
                claudeService: String = "Claude Code-credentials",
                claudeAccount: String = NSUserName(),
                codexAuthURL: URL = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent(".codex/auth.json"),
                claudeSwitchRecordURL: URL = ClaudeActiveMarker.defaultSwitchRecordURL) {
        self.secretStore = secretStore
        self.claudeService = claudeService
        self.claudeAccount = claudeAccount
        self.codexAuthURL = codexAuthURL
        self.claudeSwitchRecordURL = claudeSwitchRecordURL
    }

    /// Read-merge-write the Claude keychain item, preserving mcpOAuth + unknown keys.
    ///
    /// `email` is what the switch just made active. Recording it lets `ActiveDetector` answer
    /// from disk instead of re-reading this keychain item on every refresh — the CLI's own
    /// `~/.claude.json` still names the previous account until the CLI re-checks its profile.
    /// The record is a breadcrumb: a failure to write it costs a prompt, not correctness.
    public func activateClaude(_ cred: ClaudeCred, email: String? = nil) throws {
        let existing = secretStore.get(service: claudeService, account: claudeAccount)
        let merged = try ClaudeMerge.merge(existing: existing, newCred: cred)
        try secretStore.set(merged, service: claudeService, account: claudeAccount)
        if let email {
            try? ClaudeActiveMarker.writeSwitchRecord(.init(email: email, at: Date()),
                                                      to: claudeSwitchRecordURL)
        }
    }

    /// Atomically overwrite ~/.codex/auth.json (0600, backup, OPENAI_API_KEY null, last_refresh carried).
    public func activateCodex(_ cred: CodexCred) throws {
        try AtomicFile.write(CodexAuthFile.serialize(cred), to: codexAuthURL)   // serialize throws
    }
}

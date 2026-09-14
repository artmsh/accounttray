import Foundation

public struct ActiveAccountWriter: Sendable {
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

    public init(secretStore: SecretStore, locations: NativeLocations) {
        self.init(secretStore: secretStore, claudeService: locations.claudeService,
                  claudeAccount: locations.claudeAccount, codexAuthURL: locations.codexAuthURL,
                  claudeSwitchRecordURL: locations.claudeSwitchRecordURL)
    }

    /// Read-merge-write the Claude keychain item, preserving mcpOAuth + unknown keys.
    ///
    /// `email` is what the switch just made active, and it is not optional: recording it is what
    /// lets `ActiveDetector` answer from disk instead of re-reading this keychain item — and
    /// prompting — on every refresh. The CLI's own `~/.claude.json` names the previous account
    /// until the CLI re-checks its profile, so the record is the only thing that knows better.
    /// A failed write costs a prompt, not correctness: the detector re-derives and re-writes it.
    public func activateClaude(_ cred: ClaudeCred, email: String) throws {
        let existing = secretStore.get(service: claudeService, account: claudeAccount)
        let merged = try ClaudeMerge.merge(existing: existing, newCred: cred)
        try secretStore.set(merged, service: claudeService, account: claudeAccount)
        try? ClaudeActiveMarker.writeSwitchRecord(.init(email: email, at: Date()),
                                                  to: claudeSwitchRecordURL)
    }

    /// Atomically overwrite ~/.codex/auth.json (0600, backup, OPENAI_API_KEY null, last_refresh carried).
    public func activateCodex(_ cred: CodexCred) throws {
        try AtomicFile.write(CodexAuthFile.serialize(cred), to: codexAuthURL)   // serialize throws
    }
}

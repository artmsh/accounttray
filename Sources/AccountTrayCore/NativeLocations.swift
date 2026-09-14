import Foundation

/// Every on-disk and keychain location AccountTray reads or writes that belongs to, or sits beside,
/// a provider's own CLI: the Claude CLI's keychain item and `~/.claude.json`, AccountTray's switch
/// record, and Codex's `auth.json` and log database.
///
/// One value rather than a default per initializer, because the defaults are the user's live
/// credentials. `ActiveDetector`, `ActiveAccountWriter`, `ClaudeProvider` and `CodexProvider` each
/// grew their own copy of these paths, and a test that remembered to redirect one of them still
/// wrote the real switch record through another. `sandbox(_:)` redirects all of them at once.
public struct NativeLocations: Sendable, Equatable {
    public var claudeService: String
    public var claudeAccount: String
    public var claudeConfigURL: URL
    public var claudeSwitchRecordURL: URL
    public var codexAuthURL: URL
    public var codexLogsPath: String

    public init(claudeService: String = "Claude Code-credentials",
                claudeAccount: String = NSUserName(),
                claudeConfigURL: URL = ClaudeActiveMarker.defaultCLIConfigURL,
                claudeSwitchRecordURL: URL = ClaudeActiveMarker.defaultSwitchRecordURL,
                codexAuthURL: URL = FileManager.default.homeDirectoryForCurrentUser
                    .appendingPathComponent(".codex/auth.json"),
                codexLogsPath: String = NSHomeDirectory() + "/.codex/logs_2.sqlite") {
        self.claudeService = claudeService; self.claudeAccount = claudeAccount
        self.claudeConfigURL = claudeConfigURL; self.claudeSwitchRecordURL = claudeSwitchRecordURL
        self.codexAuthURL = codexAuthURL; self.codexLogsPath = codexLogsPath
    }

    /// The real locations of the logged-in user.
    public static var standard: NativeLocations { NativeLocations() }

    /// The same layout rooted at `root`, which need not exist. The keychain service keeps its real
    /// name on purpose: it only means anything together with a `SecretStore`, and a test that hands
    /// in an in-memory store is what keeps it off the real keychain.
    public static func sandbox(_ root: URL) -> NativeLocations {
        NativeLocations(claudeAccount: "accounttray-test",
                        claudeConfigURL: root.appendingPathComponent(".claude.json"),
                        claudeSwitchRecordURL: root.appendingPathComponent(".config/account-tray/active-claude.json"),
                        codexAuthURL: root.appendingPathComponent(".codex/auth.json"),
                        codexLogsPath: root.appendingPathComponent(".codex/logs_2.sqlite").path)
    }
}

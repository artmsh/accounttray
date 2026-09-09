import Foundation

/// The active Claude account, read without touching the keychain.
///
/// The Claude CLI records who it is logged in as in `~/.claude.json` under `oauthAccount`, next to
/// `profileFetchedAt` — the moment it last asked `/api/oauth/profile` who that token belongs to.
/// Reading that costs nothing and prompts for nothing, where reading the CLI's keychain item
/// prompts for keychain access on every refresh of an app whose code signature is not stable.
///
/// The catch, and the reason `profileFetchedAt` matters: when AccountTray switches accounts it
/// writes the CLI's *keychain item*, and the CLI's JSON keeps naming the previous account until
/// the CLI itself re-fetches the profile. So AccountTray also records its own switch, and the two
/// are reconciled by time: a profile the CLI fetched after our switch is authoritative, and one
/// fetched before it is stale.
public enum ClaudeActiveMarker {

    public struct CLIMarker: Sendable, Equatable {
        public let email: String?
        public let profileFetchedAt: Date?
        public init(email: String?, profileFetchedAt: Date?) {
            self.email = email; self.profileFetchedAt = profileFetchedAt
        }
    }

    /// What AccountTray last activated, and when. Its own file — nothing else writes it, so
    /// nothing else can clobber it, which is exactly why the CLI's own JSON is not written here.
    public struct SwitchRecord: Sendable, Equatable, Codable {
        public let email: String
        public let at: Date
        public init(email: String, at: Date) { self.email = email; self.at = at }
    }

    public static var defaultCLIConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude.json")
    }

    public static var defaultSwitchRecordURL: URL {
        AppConfig.defaultURL.deletingLastPathComponent().appendingPathComponent("active-claude.json")
    }

    /// `oauthAccount.emailAddress` and `oauthAccount.profileFetchedAt` (epoch milliseconds).
    public static func parseCLIConfig(_ data: Data) -> CLIMarker {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let oauth = root["oauthAccount"] as? [String: Any] else {
            return CLIMarker(email: nil, profileFetchedAt: nil)
        }
        let email = (oauth["emailAddress"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let fetched = (oauth["profileFetchedAt"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
        return CLIMarker(email: email, profileFetchedAt: fetched)
    }

    public static func readCLIMarker(at url: URL = defaultCLIConfigURL) -> CLIMarker {
        guard let data = try? Data(contentsOf: url) else { return CLIMarker(email: nil, profileFetchedAt: nil) }
        return parseCLIConfig(data)
    }

    public static func readSwitchRecord(at url: URL = defaultSwitchRecordURL) -> SwitchRecord? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(SwitchRecord.self, from: data)
    }

    public static func writeSwitchRecord(_ record: SwitchRecord, to url: URL = defaultSwitchRecordURL) throws {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .iso8601
        // No `.bak`: a switch record is a breadcrumb, and a stale copy of one is worse than none.
        try AtomicFile.write(try enc.encode(record), to: url, backup: false)
    }

    /// The active account's email as the two sources agree on it, or `nil` when they cannot
    /// establish one between them and only the keychain can say.
    ///
    /// Our own record wins while the CLI has not re-checked since the switch; the CLI wins the
    /// moment it has, because by then the user may have run `/login` themselves.
    ///
    /// It takes *both* to answer, and each missing half is a different way of being wrong:
    ///
    /// - No CLI marker: nothing to age the record against, so a switch made outside AccountTray
    ///   would never be noticed and a seeded record would stay authoritative forever.
    /// - No switch record: the CLI's marker still names the account from before AccountTray's
    ///   switch — that is exactly the state a switch leaves behind — and nothing contradicts it.
    ///
    /// Either way the caller falls back to the authoritative read, which costs a prompt and then
    /// writes the record that stops the next one.
    public static func resolve(cli: CLIMarker, ours: SwitchRecord?) -> String? {
        guard let email = cli.email, let ours else { return nil }
        guard let fetched = cli.profileFetchedAt else { return ours.email }
        return fetched > ours.at ? email : ours.email
    }
}

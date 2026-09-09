import Foundation

/// Where the vault credentials come from, and the one honest sentence about the trade.
///
/// switchyard reads `SWITCHYARD_BW_*` out of its environment. A menu-bar app launched from
/// Finder or by launchd-at-login has no such environment, so the file is the primary source and
/// the environment is the override (useful for `swift run` and for tests).
///
/// The trade being made: the vault password sits in a 0600 file under the user's home instead of
/// in the login keychain. That is a real downgrade in at-rest protection for **one** secret, in
/// exchange for every *provider* credential leaving the local machine's keychain for a vault, and
/// for the app never prompting for keychain access to its own items again. Anyone who would
/// rather keep the keychain simply does not create the file — with no config, nothing changes.
public enum VaultConfigLoader {

    public static var defaultURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/account-tray/vault.json")
    }

    public enum LoadError: Error, Equatable, CustomStringConvertible {
        case incomplete([String])
        case badURL(String)
        case unreadablePasswordFile(String)

        public var description: String {
            switch self {
            case .incomplete(let missing): return "vault config is missing \(missing.joined(separator: ", "))"
            case .badURL(let u):           return "vault config has an unusable url: \(u)"
            case .unreadablePasswordFile(let p): return "cannot read vault passwordFile at \(p)"
            }
        }
    }

    /// `nil` means "no vault configured", which is not an error: the app keeps using the keychain.
    /// A configuration that exists but is half-written *is* an error, and is reported rather than
    /// silently ignored — a typo in the email should not look like "you never set this up".
    public static func load(from url: URL = defaultURL,
                            environment: [String: String] = ProcessInfo.processInfo.environment) throws -> VaultConfig? {
        var raw: [String: String] = [:]
        if let data = try? Data(contentsOf: url),
           let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (k, v) in o { if let s = v as? String { raw[k] = s } }
        }
        for (key, field) in [("ACCOUNTTRAY_VAULT_URL", "url"),
                             ("ACCOUNTTRAY_VAULT_EMAIL", "email"),
                             ("ACCOUNTTRAY_VAULT_PASSWORD", "password"),
                             ("ACCOUNTTRAY_VAULT_PASSWORD_FILE", "passwordFile")] {
            if let v = environment[key], !v.isEmpty { raw[field] = v }
        }
        if raw.isEmpty { return nil }

        if raw["password"] == nil, let path = raw["passwordFile"] {
            let expanded = (path as NSString).expandingTildeInPath
            guard let text = try? String(contentsOfFile: expanded, encoding: .utf8) else {
                throw LoadError.unreadablePasswordFile(expanded)
            }
            raw["password"] = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let missing = ["url", "email", "password"].filter { (raw[$0] ?? "").isEmpty }
        guard missing.isEmpty else { throw LoadError.incomplete(missing) }

        guard let serverURL = URL(string: raw["url"]!), serverURL.scheme != nil, serverURL.host != nil else {
            throw LoadError.badURL(raw["url"]!)
        }
        return VaultConfig(serverURL: serverURL, email: raw["email"]!, password: raw["password"]!)
    }

    /// True when the file is readable by anyone but its owner. Worth saying out loud once: the
    /// whole point of the file is that no prompt guards it, so the filesystem mode is the guard.
    public static func isOverlyPermissive(_ url: URL = defaultURL) -> Bool {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let perms = (attrs[.posixPermissions] as? NSNumber)?.int16Value else { return false }
        return perms & 0o077 != 0
    }
}

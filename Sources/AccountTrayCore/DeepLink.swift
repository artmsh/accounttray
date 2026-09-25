import Foundation

/// An `accounttray://` URL, parsed. Lets Raycast, Shortcuts, scripts and links in notes drive the
/// app (#34). Parsing lives here, away from AppKit, so every shape a URL can arrive in is testable.
///
/// `switchAccount` only *asks*: the app routes it through the same confirmation the popover's
/// "Use" button raises. Any web page can fire a URL, so a link must never swap live credentials
/// on its own.
public enum DeepLink: Equatable, Sendable {
    case popover
    case refresh
    case stats(rescan: Bool)
    case settings
    case add(provider: ProviderID?)
    case switchAccount(provider: ProviderID, email: String)

    public static let scheme = "accounttray"

    public enum ParseError: Error, Equatable, CustomStringConvertible {
        case wrongScheme(String?)
        case unknownRoute(String)
        case unknownProvider(String)
        case missingParameter(String)

        public var description: String {
            switch self {
            case .wrongScheme(let s):     return "not an \(DeepLink.scheme):// URL (scheme \(s ?? "none"))"
            case .unknownRoute(let r):    return "unknown route \"\(r)\""
            case .unknownProvider(let p): return "unknown provider \"\(p)\""
            case .missingParameter(let p): return "missing parameter \"\(p)\""
            }
        }
    }

    /// Accepts both `accounttray://route?…` and the host-less `accounttray:route?…`; route names
    /// and provider ids are matched case-insensitively. A trailing slash is tolerated, any deeper
    /// path is not — `accounttray://stats/foo` is an unknown route, not `stats`.
    public static func parse(_ url: URL) throws -> DeepLink {
        guard url.scheme?.lowercased() == scheme else { throw ParseError.wrongScheme(url.scheme) }
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw ParseError.unknownRoute(url.absoluteString)
        }
        let route: String
        if let host = parts.host, !host.isEmpty {
            guard parts.path.isEmpty || parts.path == "/" else {
                throw ParseError.unknownRoute(host + parts.path)
            }
            route = host
        } else {
            route = parts.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        }

        // First occurrence wins; an empty value reads as absent.
        var query: [String: String] = [:]
        for item in parts.queryItems ?? [] {
            let key = item.name.lowercased()
            guard query[key] == nil,
                  let v = item.value?.trimmingCharacters(in: .whitespaces), !v.isEmpty else { continue }
            query[key] = v
        }
        func provider(required: Bool) throws -> ProviderID? {
            guard let raw = query["provider"] else {
                if required { throw ParseError.missingParameter("provider") }
                return nil
            }
            guard let p = ProviderID(rawValue: raw.lowercased()) else {
                throw ParseError.unknownProvider(raw)
            }
            return p
        }

        switch route.lowercased() {
        case "popover":  return .popover
        case "refresh":  return .refresh
        case "settings": return .settings
        case "stats":
            let flag = query["rescan"]?.lowercased()
            return .stats(rescan: flag == "1" || flag == "true" || flag == "yes")
        case "add":
            return .add(provider: try provider(required: false))
        case "switch":
            let p = try provider(required: true)!
            guard let email = query["email"] else { throw ParseError.missingParameter("email") }
            return .switchAccount(provider: p, email: email)
        default:
            throw ParseError.unknownRoute(route)
        }
    }

    /// The configured account a `switch` link names. Emails compare case-insensitively: a link
    /// typed by hand should not miss over capitalisation.
    public static func account(provider: ProviderID, email: String, in accounts: [Account]) -> Account? {
        let want = email.lowercased()
        return accounts.first { $0.provider == provider && $0.email.lowercased() == want }
    }
}

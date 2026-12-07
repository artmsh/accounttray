import Foundation

public struct ProviderCapability: Sendable, Equatable {
    public let supportsOAuth: Bool
    public let supportsSwitch: Bool
    public let quotaModel: QuotaModel

    public static func of(_ id: ProviderID) -> ProviderCapability {
        switch id {
        case .claude:   return .init(supportsOAuth: true,  supportsSwitch: true,  quotaModel: .windowed)
        case .codex:    return .init(supportsOAuth: true,  supportsSwitch: true,  quotaModel: .windowed)
        case .gemini:   return .init(supportsOAuth: true,  supportsSwitch: false, quotaModel: .rollingBuckets)
        case .deepseek: return .init(supportsOAuth: false, supportsSwitch: false, quotaModel: .balance)
        // API-key providers: no browser flow to run, and nothing to switch — an API key is not
        // installed anywhere a CLI reads, so there is no "active" account to flip.
        case .anthropicAPI: return .init(supportsOAuth: false, supportsSwitch: false, quotaModel: .spend)
        case .openaiAPI:    return .init(supportsOAuth: false, supportsSwitch: false, quotaModel: .spend)
        case .openrouter:   return .init(supportsOAuth: false, supportsSwitch: false, quotaModel: .spend)
        case .vercelAIGateway:
            return .init(supportsOAuth: false, supportsSwitch: false, quotaModel: .balance)
        }
    }
}

public protocol Provider: Sendable {
    var id: ProviderID { get }
    /// Fetch usage for a stored credential. Implementations may also refresh tokens.
    /// `account` is passed through for provider-specific config (e.g. Gemini's
    /// optional `gcpProject`); most providers ignore it.
    func fetchUsage(_ cred: Credential, account: Account) async throws -> UsageReport
    /// Email/identity of the currently-active account read from the native location.
    func currentActiveEmail() -> String?
}

/// What an API-key provider throws. Shared across all four so the add-account panel can tell
/// "that key is wrong" (which the user must fix) from "the call did not go through" (which they
/// cannot), without matching on a per-provider enum.
public enum APIKeyError: Error, Equatable {
    case badURL
    /// The credential itself was rejected — a 401/403 on an endpoint any valid key may call.
    case invalidKey
    /// Anything else: a rate limit, an outage, an unexpected status.
    case http(Int)
}

/// A provider whose whole credential is a pasted API key. The add-account flow calls
/// `validateKey` before storing anything, so a typo fails in the panel rather than becoming an
/// account that never reports.
/// Query-safe form of a pagination cursor. The admin cost APIs hand back base64-ish tokens whose
/// `+` and `=` would otherwise be read as a space and a separator.
enum PageCursor {
    /// How many pages a single month-to-date sum will ever ask for. A calendar month holds at most
    /// 31 daily buckets, so this is slack, not a policy.
    static let maxPages = 12

    static func escaped(_ token: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return token.addingPercentEncoding(withAllowedCharacters: allowed) ?? token
    }
}

public protocol APIKeyProvider: Provider {
    /// Cheapest authenticated GET the provider offers. Returns normally when the key is good,
    /// throws otherwise. Must not spend tokens.
    func validateKey(_ key: String) async throws
}

/// The providers the app runs, one per `ProviderID`. Lives here rather than in the app target so
/// the "every provider id has a provider" invariant is testable without building a `StatusModel`
/// (which reaches for the real keychain).
///
/// The stores are required, not defaulted. `ClaudeProvider` writes rotated tokens back, and the
/// registry used to build it over a default `KeychainPool()` — the raw keychain — while the app
/// read its pool from `AppEnv.secretStore`, the vault when one is configured. The rotated pair
/// landed where nothing read it, the vault kept the spent refresh token, and the next "Use"
/// installed that dead token into Claude Code (#13). Pass the same pool store the app reads.
/// `http` and `locations` are parameters so tests can build the real registry offline.
public enum ProviderRegistry {
    public static func all(poolStore: SecretStore, nativeStore: SecretStore,
                           http: HTTPClient = URLSessionHTTPClient(),
                           locations: NativeLocations = .standard,
                           broker: SwitchyardBroker? = nil) -> [ProviderID: any Provider] {
        [.claude: ClaudeProvider(http: http, pool: KeychainPool(store: poolStore),
                                 nativeStore: nativeStore, locations: locations),
         .codex: CodexProvider(usageStore: CodexUsageStore(dbPath: locations.codexLogsPath),
                               http: http, authURL: locations.codexAuthURL,
                               pool: KeychainPool(store: poolStore), broker: broker),
         .gemini: GeminiProvider(http: http, pool: KeychainPool(store: poolStore)),
         .deepseek: DeepSeekProvider(http: http),
         .anthropicAPI: AnthropicAPIProvider(http: http), .openaiAPI: OpenAIAPIProvider(http: http),
         .openrouter: OpenRouterProvider(http: http), .vercelAIGateway: VercelAIGatewayProvider(http: http)]
    }
}

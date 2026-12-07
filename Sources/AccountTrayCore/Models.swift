import Foundation

public enum ProviderID: String, Codable, Sendable, CaseIterable {
    case claude, codex, gemini, deepseek
    // `gemini` is shown as "Antigravity" since Google replaced Gemini CLI with it; the case and its
    // raw value keep the old name, because renaming them would orphan every existing account.
    // Raw values are persisted (Account.poolKey, config.json, alert state), so they are chosen to
    // stay true forever. The API-key accounts below are *platform* accounts of vendors that already
    // have a subscription case here — `claude` is Claude Code's OAuth login, `codex` is ChatGPT's —
    // so a bare "anthropic"/"openai" would read as the same thing as those and could never be
    // disambiguated later. The `-api` suffix says which of a vendor's two account kinds it is.
    case anthropicAPI = "anthropic-api"
    case openaiAPI = "openai-api"
    case openrouter
    case vercelAIGateway = "vercel-ai-gateway"
}

public enum QuotaModel: Sendable, Equatable {
    case windowed       // Claude, Codex (5h / 7d)
    case rollingBuckets // Gemini (per-model)
    case balance        // DeepSeek, Vercel AI Gateway (money left)
    // Anthropic/OpenAI publish no balance endpoint; OpenRouter has one, but only a management key
    // may read it, so spend is what an ordinary key of any of the three can always report.
    case spend          // Anthropic/OpenAI/OpenRouter API keys (money already spent)
}

public struct Account: Codable, Sendable, Hashable {
    public var provider: ProviderID
    public var email: String
    public var label: String?
    public var gcpProject: String?
    public var baseURL: String?
    /// Who rotates this account's OAuth grant when it is not AccountTray: `"switchyard"` once the
    /// router has imported the vault item (`switchyard secrets-import`, switchyard#186). Codex
    /// rotates refresh tokens and treats a spent one presented again as reuse, which can revoke the
    /// whole grant, so AccountTray never spends an owned account's refresh token and never writes a
    /// real pair into its pool slot. A Codex account holds a switchyard delegation instead when
    /// `AppConfig.switchyard` is set (`SwitchyardBroker`), and only then offers "Use". Any
    /// non-nil value counts — an owner this build does not know is still not AccountTray. Optional and omitted when nil, so existing
    /// `config.json` entries decode unchanged.
    public var refreshedBy: String?
    public init(provider: ProviderID, email: String, label: String? = nil,
                gcpProject: String? = nil, baseURL: String? = nil, refreshedBy: String? = nil) {
        self.provider = provider; self.email = email; self.label = label
        self.gcpProject = gcpProject; self.baseURL = baseURL; self.refreshedBy = refreshedBy
    }
    /// Stable key for the app's Keychain pool item.
    public var poolKey: String { "\(provider.rawValue):\(email)" }

    /// The router that imports AccountTray's Codex and Antigravity grants.
    public static let switchyard = "switchyard"
    /// Providers whose grants switchyard imports, and so the only ones the marker is offered on.
    public static let routerOwnableProviders: Set<ProviderID> = [.codex, .gemini]
    /// Another process is this grant's only rotator; AccountTray must not spend or rewrite its
    /// refresh token.
    /// All or nothing: a `refreshedBy` hand-set on a provider switchyard does not import (Claude)
    /// is ignored everywhere, rather than blocking "Use" while the refresh carries on.
    public var isRouterOwned: Bool { refreshedBy != nil && Self.routerOwnableProviders.contains(provider) }
}

/// A router-owned account's stored access token was refused, and AccountTray may not refresh it:
/// the router holds the live pair. Not a sign-out — the login is fine, AccountTray just cannot
/// read its usage — so it is a type of its own, outside the provider error enums that
/// `FetchFailure.needsLogin` maps to "Sign in again".
public struct RouterOwnedTokenRefused: Error, Equatable, Sendable {
    public let owner: String
    public let status: Int
    public init(owner: String, status: Int) { self.owner = owner; self.status = status }
}

// MARK: - Per-provider credentials (stored in the app pool)

public struct ClaudeCred: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String?
    public var expiresAt: Int64?   // ms epoch
    public var scopes: [String]
    public var subscriptionType: String?
    public var rateLimitTier: String?
    public init(accessToken: String, refreshToken: String? = nil, expiresAt: Int64? = nil,
                scopes: [String] = [], subscriptionType: String? = nil, rateLimitTier: String? = nil) {
        self.accessToken = accessToken; self.refreshToken = refreshToken; self.expiresAt = expiresAt
        self.scopes = scopes; self.subscriptionType = subscriptionType; self.rateLimitTier = rateLimitTier
    }
}

public struct CodexCred: Codable, Sendable, Equatable {
    public var accessToken: String
    public var accountId: String
    public var idToken: String
    public var refreshToken: String
    public var lastRefresh: String   // RFC3339; carried verbatim, not stamped
    public init(accessToken: String, accountId: String, idToken: String,
                refreshToken: String, lastRefresh: String) {
        self.accessToken = accessToken; self.accountId = accountId; self.idToken = idToken
        self.refreshToken = refreshToken; self.lastRefresh = lastRefresh
    }
}

public struct GeminiCred: Codable, Sendable, Equatable {
    public var accessToken: String
    public var refreshToken: String
    public var idToken: String
    public var expiryDate: Int64    // ms epoch
    public var scope: String
    public var tokenType: String
    /// The OAuth client that minted this grant — a refresh must present the same one. `nil` is a
    /// credential stored before AccountTray signed in with Antigravity's client: Gemini CLI's.
    public var clientID: String?
    /// The Code Assist project `loadCodeAssist` reports (`cloudaicompanionProject`). Stored so a
    /// reader of the vault item (switchyard) can call `generateContent` without a `loadCodeAssist`
    /// of its own; `nil` until the account's first successful fetch.
    public var project: String?
    /// The plan label shown on the row ("Pro", "Free"), from the same `loadCodeAssist` call.
    public var tier: String?
    public init(accessToken: String, refreshToken: String, idToken: String,
                expiryDate: Int64, scope: String, tokenType: String, clientID: String? = nil,
                project: String? = nil, tier: String? = nil) {
        self.accessToken = accessToken; self.refreshToken = refreshToken; self.idToken = idToken
        self.expiryDate = expiryDate; self.scope = scope; self.tokenType = tokenType
        self.clientID = clientID; self.project = project; self.tier = tier
    }
}

public enum Credential: Sendable, Equatable {
    case claude(ClaudeCred)
    case codex(CodexCred)
    case gemini(GeminiCred)
    case deepseek(apiKey: String)
    /// A bare provider API key. Deliberately provider-agnostic: the four API-key providers store
    /// nothing but the key, so one case (and one pool tag) serves all of them. `.deepseek` keeps
    /// its own case — its items are already written under the `deepseek` tag, and re-tagging stored
    /// credentials would buy nothing but a migration.
    case apiKey(String)
}

// MARK: - Usage report (one contract for all providers)

public struct Window: Sendable, Equatable {
    public let label: String
    public let usedPercent: Double
    public let resetsAt: Date?
    public init(label: String, usedPercent: Double, resetsAt: Date?) {
        self.label = label; self.usedPercent = usedPercent; self.resetsAt = resetsAt
    }
}

public struct Bucket: Sendable, Equatable {
    public let model: String
    public let remainingFraction: Double?
    public let resetsAt: Date?
    public let tokenType: String?
    public init(model: String, remainingFraction: Double?, resetsAt: Date?, tokenType: String?) {
        self.model = model; self.remainingFraction = remainingFraction
        self.resetsAt = resetsAt; self.tokenType = tokenType
    }
}

public struct ExtraUsage: Sendable, Equatable {
    public let isEnabled: Bool
    public let usedCredits: Double?
    public let monthlyLimit: Double?
    public let currency: String?
    /// Caption for the spend line, and with it the line's *meaning*. `nil` is Claude's plan
    /// overage — money spent past a subscription, which is an alarm state the moment it is
    /// non-zero. A provider that reports ordinary metered API spend passes its own caption
    /// ("Spend · month"), and that is not an alarm: it is what an API key is for.
    public let label: String?
    public init(isEnabled: Bool, usedCredits: Double?, monthlyLimit: Double?, currency: String?,
                label: String? = nil) {
        self.isEnabled = isEnabled; self.usedCredits = usedCredits
        self.monthlyLimit = monthlyLimit; self.currency = currency; self.label = label
    }
    /// Claude's overage line, which the popover flags; everything else is plain spend.
    public var isOverage: Bool { label == nil }
}

public struct BalanceLine: Sendable, Equatable {
    public let currency: String
    public let total: Decimal
    public let granted: Decimal
    public let toppedUp: Decimal
    public init(currency: String, total: Decimal, granted: Decimal, toppedUp: Decimal) {
        self.currency = currency; self.total = total; self.granted = granted; self.toppedUp = toppedUp
    }
}

/// Static, non-depleting per-model RPM/RPD/TPM/TPD ceilings from
/// `serviceusage.googleapis.com` (GCP-project quota, distinct from the rolling
/// `Bucket` usage above). Optional secondary panel, gated on `Account.gcpProject`.
public struct StaticLimit: Sendable, Equatable {
    public let model: String   // e.g. "gemini-1.5-pro", or "project-wide"
    public let rpm: Int?
    public let rpd: Int?
    public let tpm: Int?
    public let tpd: Int?
    public init(model: String, rpm: Int? = nil, rpd: Int? = nil, tpm: Int? = nil, tpd: Int? = nil) {
        self.model = model; self.rpm = rpm; self.rpd = rpd; self.tpm = tpm; self.tpd = tpd
    }
}

/// A section of the report a *valid* credential is simply not entitled to read.
///
/// This is not an error and never a thrown one: an ordinary Anthropic or OpenAI API key is a
/// perfectly good key that cannot read its organization's spend, and an OpenRouter inference key
/// cannot read the account balance by design. The account is real, the credential works, and the
/// row says which key kind the missing section would need — it does not show an error, and the
/// coordinator does not retry it.
public struct UsageUnavailable: Sendable, Equatable {
    public enum Section: String, Sendable, Equatable {
        case usage      // spend / consumption
        case balance    // money left
    }
    /// Only reasons the app actually emits live here. A section a provider has no endpoint for
    /// at all is not "unavailable" — the row never promised it, and saying so on every refresh
    /// would be noise, not information.
    public enum Reason: String, Sendable, Equatable {
        case requiresAdminKey       // Anthropic Admin API key / OpenAI admin key
        case requiresManagementKey  // OpenRouter management (provisioning) key
    }
    public let section: Section
    public let reason: Reason
    public init(_ section: Section, _ reason: Reason) { self.section = section; self.reason = reason }

    /// One quiet sentence for the row. Sentence case, no full stop, names the remedy.
    public var message: String {
        let what = section == .usage ? "Usage" : "Balance"
        switch reason {
        case .requiresAdminKey:      return "\(what) needs an admin API key"
        case .requiresManagementKey: return "\(what) needs a management key"
        }
    }
}

/// Banked usage-limit resets (Codex, Go/Plus/Pro/Business): resets the user can redeem to clear a
/// reached limit early, each expiring 30 days after it was credited. Not a `Window` — nothing is
/// used up over time — and not the purchased `credits` balance `/wham/usage` also carries.
public struct ResetCredits: Sendable, Equatable {
    public let count: Int
    /// The soonest expiry among the available resets, when the details endpoint said.
    public let nextExpiry: Date?
    public init(count: Int, nextExpiry: Date?) { self.count = count; self.nextExpiry = nextExpiry }
}

public struct UsageReport: Sendable, Equatable {
    public var plan: String?
    public var windows: [Window]
    public var buckets: [Bucket]
    public var extra: ExtraUsage?
    public var balance: [BalanceLine]
    public var nextBilling: Date?
    public var staticLimits: [StaticLimit]
    /// Sections this credential cannot read. See `UsageUnavailable`.
    public var unavailable: [UsageUnavailable]
    /// The provider says the account is blocked right now, whatever its windows read — Codex's
    /// `rate_limit.limit_reached` (or `allowed: false`). The menu-bar gauge draws it as exhausted.
    public var limitReached: Bool
    /// Banked usage-limit resets; nil when the provider has no such thing or did not say.
    public var resetCredits: ResetCredits?
    public init(plan: String? = nil, windows: [Window] = [], buckets: [Bucket] = [],
                extra: ExtraUsage? = nil, balance: [BalanceLine] = [], nextBilling: Date? = nil,
                staticLimits: [StaticLimit] = [], unavailable: [UsageUnavailable] = [],
                limitReached: Bool = false, resetCredits: ResetCredits? = nil) {
        self.plan = plan; self.windows = windows; self.buckets = buckets
        self.extra = extra; self.balance = balance; self.nextBilling = nextBilling
        self.staticLimits = staticLimits; self.unavailable = unavailable
        self.limitReached = limitReached; self.resetCredits = resetCredits
    }
}

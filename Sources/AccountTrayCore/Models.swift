import Foundation

public enum ProviderID: String, Codable, Sendable, CaseIterable {
    case claude, codex, gemini, deepseek
}

public enum QuotaModel: Sendable, Equatable {
    case windowed       // Claude, Codex (5h / 7d)
    case rollingBuckets // Gemini (per-model)
    case balance        // DeepSeek (money)
}

public struct Account: Codable, Sendable, Hashable {
    public var provider: ProviderID
    public var email: String
    public var label: String?
    public var gcpProject: String?
    public var baseURL: String?
    public init(provider: ProviderID, email: String, label: String? = nil,
                gcpProject: String? = nil, baseURL: String? = nil) {
        self.provider = provider; self.email = email; self.label = label
        self.gcpProject = gcpProject; self.baseURL = baseURL
    }
    /// Stable key for the app's Keychain pool item.
    public var poolKey: String { "\(provider.rawValue):\(email)" }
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
    public init(accessToken: String, refreshToken: String, idToken: String,
                expiryDate: Int64, scope: String, tokenType: String) {
        self.accessToken = accessToken; self.refreshToken = refreshToken; self.idToken = idToken
        self.expiryDate = expiryDate; self.scope = scope; self.tokenType = tokenType
    }
}

public enum Credential: Sendable, Equatable {
    case claude(ClaudeCred)
    case codex(CodexCred)
    case gemini(GeminiCred)
    case deepseek(apiKey: String)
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
    public init(isEnabled: Bool, usedCredits: Double?, monthlyLimit: Double?, currency: String?) {
        self.isEnabled = isEnabled; self.usedCredits = usedCredits
        self.monthlyLimit = monthlyLimit; self.currency = currency
    }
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

public struct UsageReport: Sendable, Equatable {
    public var plan: String?
    public var windows: [Window]
    public var buckets: [Bucket]
    public var extra: ExtraUsage?
    public var balance: [BalanceLine]
    public var nextBilling: Date?
    public var staticLimits: [StaticLimit]
    public init(plan: String? = nil, windows: [Window] = [], buckets: [Bucket] = [],
                extra: ExtraUsage? = nil, balance: [BalanceLine] = [], nextBilling: Date? = nil,
                staticLimits: [StaticLimit] = []) {
        self.plan = plan; self.windows = windows; self.buckets = buckets
        self.extra = extra; self.balance = balance; self.nextBilling = nextBilling
        self.staticLimits = staticLimits
    }
}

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

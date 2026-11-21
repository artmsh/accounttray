import Foundation

public struct UsageCoordinator: Sendable {
    public let providers: [ProviderID: any Provider]
    public let credentialFor: @Sendable (Account) -> Credential?

    public init(providers: [ProviderID: any Provider],
                credentialFor: @escaping @Sendable (Account) -> Credential?) {
        self.providers = providers; self.credentialFor = credentialFor
    }

    public func fetchAll(_ accounts: [Account]) async -> [Account: Result<UsageReport, Error>] {
        await withTaskGroup(of: (Account, Result<UsageReport, Error>).self) { group in
            for acc in accounts {
                group.addTask {
                    guard let provider = providers[acc.provider], let cred = credentialFor(acc) else {
                        return (acc, .failure(CoordinatorError.noCredential))
                    }
                    do { return (acc, .success(try await provider.fetchUsage(cred, account: acc))) }
                    catch { return (acc, .failure(error)) }
                }
            }
            var out: [Account: Result<UsageReport, Error>] = [:]
            for await (acc, res) in group { out[acc] = res }
            return out
        }
    }
}

public enum CoordinatorError: Error { case noCredential }

/// Which fetch failures only a new sign-in can fix. A row shows those as "sign in again" rather
/// than as a failure that the next refresh might clear, and a reader of the stored grant
/// (switchyard) must treat the account as unusable until it is replaced.
public enum FetchFailure {
    public static func needsLogin(_ error: Error) -> Bool {
        switch error {
        case CoordinatorError.noCredential:
            return true
        case let e as GeminiProvider.ProviderError:
            switch e {
            case .refreshRejected, .quotaDenied, .legacyGrant, .http(401): return true
            case .http: return false
            }
        case let e as ClaudeProvider.ProviderError:
            if case .refreshRejected = e { return true }
            return false
        case is CodexProvider.ProviderError:
            // Both cases are thrown only after `auth.json` and a refresh have been tried.
            return true
        case is RouterOwnedTokenRefused:
            // The router's login is live; a sign-in here would mint a grant the router never sees.
            return false
        case APIKeyError.invalidKey:
            return true
        case DeepSeekProvider.ProviderError.http(let status):
            return status == 401 || status == 403
        default:
            return false
        }
    }
}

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

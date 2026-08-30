import Foundation

public struct CodexProvider: Provider {
    public let id = ProviderID.codex
    let usageStore: CodexUsageStore
    let authURL: URL
    public init(usageStore: CodexUsageStore = CodexUsageStore(),
                authURL: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/auth.json")) {
        self.usageStore = usageStore; self.authURL = authURL
    }

    public func fetchUsage(_ cred: Credential, account _: Account) async throws -> UsageReport {
        guard case let .codex(c) = cred else { return UsageReport() }
        let plan = (JWT.openAIAuth(c.idToken)?["chatgpt_plan_type"] as? String)?.capitalized
        let windows = (try? usageStore.latestWindows()) ?? []
        return UsageReport(plan: plan, windows: windows)
    }

    public func currentActiveEmail() -> String? {
        guard let data = try? Data(contentsOf: authURL),
              let cred = try? CodexAuthFile.parse(data) else { return nil }
        return JWT.decodePayload(cred.idToken)?["email"] as? String
    }
}

import Testing
import Foundation
@testable import AccountTrayCore

private struct OKProvider: Provider {
    let id: ProviderID
    func fetchUsage(_ c: Credential, account: Account) async throws -> UsageReport { UsageReport(plan: "ok") }
    func currentActiveEmail() -> String? { nil }
}
private struct FailProvider: Provider {
    let id: ProviderID
    struct E: Error {}
    func fetchUsage(_ c: Credential, account: Account) async throws -> UsageReport { throw E() }
    func currentActiveEmail() -> String? { nil }
}

@Test func coordinatorIsolatesFailures() async {
    let a1 = Account(provider: .claude, email: "a@x")
    let a2 = Account(provider: .codex, email: "b@x")
    let coord = UsageCoordinator(
        providers: [.claude: OKProvider(id: .claude), .codex: FailProvider(id: .codex)],
        credentialFor: { _ in .deepseek(apiKey: "x") })
    let results = await coord.fetchAll([a1, a2])
    #expect((try? results[a1]?.get())?.plan == "ok")
    #expect(results[a2] != nil)
    if case .success = results[a2]! { Issue.record("expected failure for a2") }
}

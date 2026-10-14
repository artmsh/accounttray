import XCTest
import AccountTrayCore
@testable import AccountTray

/// A grant only a new sign-in can fix must not read like a failure the next refresh clears (#39).
final class RowVMNeedsLoginTests: XCTestCase {
    private func vm(_ error: Error) -> RowVM {
        RowVM(account: Account(provider: .gemini, email: "a@x"), result: .failure(error))
    }

    func testDeadAntigravityGrantsAskForASignIn() {
        XCTAssertEqual(vm(GeminiProvider.ProviderError.legacyGrant).kind, .needsLogin)
        XCTAssertEqual(vm(GeminiProvider.ProviderError.refreshRejected(400)).kind, .needsLogin)
        XCTAssertEqual(vm(GeminiProvider.ProviderError.quotaDenied).kind, .needsLogin)
    }

    func testTransientFailureStaysFailed() {
        XCTAssertEqual(vm(GeminiProvider.ProviderError.http(503)).kind, .failed)
        XCTAssertEqual(vm(URLError(.timedOut)).kind, .failed)
    }
}

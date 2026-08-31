import XCTest
@testable import AccountTrayCore

final class LaunchAtLoginTests: XCTestCase {
    func testEnabledStatusShowsNoNoteAndNoDeepLink() {
        let decision = launchAtLoginDecision(registrationResult: .success(.enabled))
        XCTAssertEqual(decision.note, "")
        XCTAssertFalse(decision.shouldOpenLoginItemsSettings)
    }

    func testNotRegisteredStatusShowsNoNoteAndNoDeepLink() {
        let decision = launchAtLoginDecision(registrationResult: .success(.notRegistered))
        XCTAssertEqual(decision.note, "")
        XCTAssertFalse(decision.shouldOpenLoginItemsSettings)
    }

    func testRequiresApprovalDeepLinksToLoginItemsSettings() {
        let decision = launchAtLoginDecision(registrationResult: .success(.requiresApproval))
        XCTAssertEqual(decision.note, "approve in System Settings → Login Items")
        XCTAssertTrue(decision.shouldOpenLoginItemsSettings)
    }

    func testRegistrationFailureDeepLinksToLoginItemsSettings() {
        struct Boom: Error {}
        let decision = launchAtLoginDecision(registrationResult: .failure(Boom()))
        XCTAssertEqual(decision.note, "needs a stable signature; open Login Items")
        XCTAssertTrue(decision.shouldOpenLoginItemsSettings)
    }
}

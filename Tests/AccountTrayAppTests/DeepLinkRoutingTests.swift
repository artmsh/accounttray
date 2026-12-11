import XCTest
import AccountTrayCore
@testable import AccountTray

/// `accounttray://switch` must only ever *stage* the confirmation (#34). The delegate is never
/// launched here — no status item, no popover — so these exercise routing, not AppKit.
@MainActor
final class DeepLinkRoutingTests: XCTestCase {
    private var sandbox: TestSandbox!
    private var delegate: AppDelegate!
    private let claude = Account(provider: .claude, email: "me@x.io")
    private let gemini = Account(provider: .gemini, email: "me@x.io")

    override func setUp() {
        super.setUp()
        sandbox = TestSandbox()
        delegate = sandbox.appDelegate()
        delegate.model.config.accounts = [claude, gemini]
    }
    override func tearDown() { delegate = nil; sandbox = nil; super.tearDown() }

    func testSwitchLinkStagesConfirmationInsteadOfSwitching() {
        delegate.open(URL(string: "accounttray://switch?provider=claude&email=ME@x.io")!)
        XCTAssertEqual(delegate.model.confirmTarget, claude)
        XCTAssertNil(delegate.model.activeByProvider[.claude])
    }

    func testSwitchLinkDoesNotRetargetAPendingConfirmation() {
        let other = Account(provider: .claude, email: "other@x.io")
        delegate.model.config.accounts.append(other)
        delegate.model.requestSwitch(claude)
        delegate.open(URL(string: "accounttray://switch?provider=claude&email=other@x.io")!)
        XCTAssertEqual(delegate.model.confirmTarget, claude)
        XCTAssertNotNil(delegate.model.toast)
    }

    func testSwitchLinkToUnknownAccountStagesNothing() {
        delegate.open(URL(string: "accounttray://switch?provider=codex&email=me@x.io")!)
        XCTAssertNil(delegate.model.confirmTarget)
        XCTAssertNotNil(delegate.model.toast)
    }

    func testSwitchLinkToNonSwitchableProviderStagesNothing() {
        delegate.open(URL(string: "accounttray://switch?provider=gemini&email=me@x.io")!)
        XCTAssertNil(delegate.model.confirmTarget)
        XCTAssertNotNil(delegate.model.toast)
    }

    func testUnknownAndForeignLinksAreIgnored() {
        delegate.open(URL(string: "accounttray://quit")!)
        delegate.open(URL(string: "accounttray://stats?rescan=1")!)   // route removed with the usage window
        delegate.open(URL(string: "https://switch?provider=claude&email=me@x.io")!)
        XCTAssertNil(delegate.model.confirmTarget)
        XCTAssertNil(delegate.model.toast)
    }
}

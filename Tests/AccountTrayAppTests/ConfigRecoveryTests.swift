import XCTest
import AccountTrayCore
@testable import AccountTray

@MainActor
final class ConfigRecoveryTests: XCTestCase {
    func testMalformedConfigCannotBeOverwrittenOrDeleteCredentialsAndCanRecover() throws {
        let sandbox = TestSandbox()
        try FileManager.default.createDirectory(at: sandbox.root, withIntermediateDirectories: true)
        let url = sandbox.root.appendingPathComponent("config.json")
        let account = Account(provider: .deepseek, email: "qa-work")
        try sandbox.pool.save(.deepseek(apiKey: "fixture-key"), for: account)
        let originals = [
            #"{"refreshIntervalSec":"300","alertsEnabled":false,"accounts":[{"provider":"deepseek","email":"qa-work"}]}"#,
            #"{"refreshIntervalSec":300,"alertsEnabled":"false","accounts":[]}"#,
            "{invalid JSON"
        ]
        for original in originals {
            try Data(original.utf8).write(to: url)
            let model = sandbox.model()
            model.start()
            XCTAssertNotNil(model.configLoadError)
            XCTAssertFalse(model.canEditConfig)
            model.config.refreshIntervalSec = 120  // same path as Apply
            XCTAssertFalse(model.persist())
            model.addAccount(Account(provider: .codex, email: "new@example.invalid"))
            model.removeAccount(account)
            model.showAddPanel(preset: .openrouter)
            XCTAssertEqual(model.windowMode, .settings)
            XCTAssertEqual(try Data(contentsOf: url), Data(original.utf8))
            XCTAssertNotNil(sandbox.pool.load(for: account))

            try AppConfig(refreshIntervalSec: 600, accounts: [account], alertsEnabled: false).save(to: url)
            XCTAssertTrue(model.reloadConfig())
            XCTAssertNil(model.configLoadError)
            XCTAssertEqual(model.config.accounts, [account])
            XCTAssertFalse(model.config.alertsEnabled)
            XCTAssertEqual(model.config.refreshIntervalSec, 600)
            model.config.refreshIntervalSec = 120
            XCTAssertTrue(model.persist())
            XCTAssertEqual(try AppConfig.load(from: url).accounts, [account])
        }
    }

    func testFailedReloadKeepsLastGoodConfigAndBlocksSave() throws {
        let sandbox = TestSandbox()
        let url = sandbox.root.appendingPathComponent("config.json")
        let account = Account(provider: .codex, email: "fixture@example.invalid")
        try AppConfig(accounts: [account], alertsEnabled: false).save(to: url)
        let model = sandbox.model()
        XCTAssertTrue(model.reloadConfig())
        let invalid = Data("null".utf8)
        try invalid.write(to: url)
        XCTAssertFalse(model.reloadConfig())
        XCTAssertEqual(model.config.accounts, [account])
        XCTAssertFalse(model.persist())
        XCTAssertEqual(try Data(contentsOf: url), invalid)
    }
}

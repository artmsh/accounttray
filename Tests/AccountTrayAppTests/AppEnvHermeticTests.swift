import XCTest
import AccountTrayCore
@testable import AccountTray

/// The backstop behind every app-target test: inside `swift test` the production defaults must
/// not resolve to the user's vault, keychain, CLI files or the network. A green run of any other
/// test says nothing about this — a test passes the same whether its refresh reached
/// api.anthropic.com or not.
@MainActor
final class AppEnvHermeticTests: XCTestCase {
    func testUnitTestProcessIsDetected() {
        XCTAssertTrue(AppEnv.isUnitTesting)
        XCTAssertTrue(AppEnv.isHermetic)
    }

    func testCredentialStoresAreInMemory() {
        XCTAssertTrue(AppEnv.secretStore is InMemorySecretStore)
        XCTAssertTrue(AppEnv.nativeStore is InMemorySecretStore)
        XCTAssertNil(AppEnv.vault)
    }

    func testNetworkIsRefused() async {
        XCTAssertTrue(AppEnv.http is OfflineHTTPClient)
        do {
            _ = try await AppEnv.http.send(HTTPRequest(method: "GET", url: URL(string: "https://api.anthropic.com/api/oauth/profile")!))
            XCTFail("the default HTTP client reached the network under test")
        } catch {}
    }

    func testFileLocationsAreOutsideTheHomeDirectory() throws {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        let loc = AppEnv.nativeLocations
        var paths = [AppEnv.configURL.path, loc.claudeConfigURL.path, loc.claudeSwitchRecordURL.path,
                     loc.codexAuthURL.path, loc.codexLogsPath]
        paths.append(try XCTUnwrap(AppEnv.alertStateURL).path)
        for p in paths {
            XCTAssertFalse(URL(fileURLWithPath: p).standardizedFileURL.path.hasPrefix(home + "/."),
                           "\(p) is a dot-location in the real home directory")
            XCTAssertFalse(p.hasPrefix(home + "/Library/Application Support"), p)
        }
        XCTAssertNotEqual(AppEnv.configURL, AppConfig.defaultURL)
    }

    func testDefaultScratchRootAllowsWrites() throws {
        // Leave a file for AppEnv's process-exit cleanup.
        let probe = AppEnv.configURL.deletingLastPathComponent().appendingPathComponent("write-probe.json")
        let config = AppConfig(refreshIntervalSec: 60)
        try config.save(to: probe)
        XCTAssertEqual(try AppConfig.load(from: probe).refreshIntervalSec, 60)
    }
}

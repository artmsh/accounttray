import XCTest
import AccountTrayCore
@testable import AccountTray

/// The menu-bar reading end to end through `StatusModel`: the window selection itself is covered
/// in `GlanceFormatTests`; this pins what reaches the tooltip. Same inert setup as `SignOutTests` —
/// in-memory store, throwaway config, empty registry — so nothing reads the user's Keychain.
@MainActor
final class GlanceTests: XCTestCase {
    private func model(_ reports: [Account: Result<UsageReport, Error>]) -> StatusModel {
        let store = InMemorySecretStore()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("glance-\(UUID().uuidString).json")
        let m = StatusModel(secretStore: store, configURL: url, providers: [:], nativeStore: store)
        m.config.accounts = Array(reports.keys)
        m.reports = reports
        return m
    }

    func testTooltipNamesTheBindingWindow() throws {
        let claude = Account(provider: .claude, email: "c@example.com")
        let codex = Account(provider: .codex, email: "x@example.com")
        let later = Date().addingTimeInterval(86400)
        let m = model([
            claude: .success(UsageReport(windows: [
                Window(label: "5h", usedPercent: 0, resetsAt: nil),
                Window(label: "7d", usedPercent: 100, resetsAt: nil)])),
            codex: .success(UsageReport(windows: [
                Window(label: "5h", usedPercent: 10, resetsAt: later)], limitReached: true)),
        ])

        let glances = m.glances
        XCTAssertEqual(glances.map(\.provider), [.claude, .codex])
        XCTAssertEqual(glances[0].text, "1w 100%")
        XCTAssertTrue(glances[1].text.hasPrefix("5h 100%"), glances[1].text)
        XCTAssertEqual(glances[1].segments.tail, 0)
    }
}

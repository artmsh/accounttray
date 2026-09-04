import Testing
import Foundation
@testable import AccountTrayCore

@Test func configRoundTripsThroughFile() throws {
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("cfg-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: tmp) }

    var cfg = AppConfig()
    cfg.refreshIntervalSec = 120
    cfg.accounts = [Account(provider: .claude, email: "a@b.com", label: "personal")]
    try cfg.save(to: tmp)

    let loaded = try AppConfig.load(from: tmp)
    #expect(loaded.refreshIntervalSec == 120)
    #expect(loaded.accounts.first?.provider == .claude)
}

@Test func loadMissingFileReturnsDefault() throws {
    let missing = URL(fileURLWithPath: "/nonexistent/\(UUID().uuidString).json")
    let cfg = try AppConfig.load(from: missing)
    #expect(cfg.accounts.isEmpty)
    #expect(cfg.refreshIntervalSec == 300)
}

/// The interval reaches `Timer.scheduledTimer` directly: 0 or a negative value would spin, and a
/// decoded absurd value would make the timer meaningless.
@Test func clampsRefreshIntervalOnEveryPath() throws {
    var cfg = AppConfig()
    cfg.refreshIntervalSec = 0
    #expect(cfg.refreshIntervalSec == AppConfig.refreshIntervalRange.lowerBound)
    cfg.refreshIntervalSec = -5
    #expect(cfg.refreshIntervalSec == AppConfig.refreshIntervalRange.lowerBound)
    cfg.refreshIntervalSec = 999_999_999
    #expect(cfg.refreshIntervalSec == AppConfig.refreshIntervalRange.upperBound)

    let json = #"{"refreshIntervalSec":0,"accounts":[],"alertsEnabled":true}"#
    let decoded = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
    #expect(decoded.refreshIntervalSec == AppConfig.refreshIntervalRange.lowerBound)
}

/// `Int(_:)` traps on these; the settings text field can produce all of them.
@Test func clampsNonFiniteAndOutOfRangeDoubles() {
    #expect(AppConfig.clampedInterval(Double.nan) == AppConfig.defaultRefreshIntervalSec)
    #expect(AppConfig.clampedInterval(Double.infinity) == AppConfig.refreshIntervalRange.upperBound)
    #expect(AppConfig.clampedInterval(1e30) == AppConfig.refreshIntervalRange.upperBound)
    #expect(AppConfig.clampedInterval(120.4) == 120)
}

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

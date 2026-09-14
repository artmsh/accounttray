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

// MARK: - Downgrade (a snapshot channel rolls back as well as forward)

/// A config written by a newer build names a provider this one has never heard of. Before, the
/// whole `[Account]` decode failed, `load` threw, `start()` fell back to an empty AppConfig and the
/// next `persist()` wrote the user's account list away.
@Test func unknownProviderIsSkippedAndTheRestSurvive() throws {
    let json = #"""
    {"refreshIntervalSec":300,"alertsEnabled":true,"accounts":[
      {"provider":"claude","email":"a@b.com","label":"personal"},
      {"provider":"quasar-api","email":"ops@b.com","someNewField":42},
      {"provider":"codex","email":"c@d.com"}
    ]}
    """#
    let cfg = try JSONDecoder().decode(AppConfig.self, from: Data(json.utf8))
    #expect(cfg.accounts.map(\.email) == ["a@b.com", "c@d.com"])
    #expect(cfg.accounts.map(\.provider) == [.claude, .codex])
    #expect(cfg.unreadableAccounts.count == 1)
}

/// And the entry the build cannot read is written back, fields and all — otherwise the downgrade
/// deletes a working account from the file the moment anything touches settings.
@Test func unknownProviderSurvivesALoadSaveRoundTrip() throws {
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("cfg-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: tmp) }
    let json = #"""
    {"refreshIntervalSec":300,"alertsEnabled":true,"accounts":[
      {"provider":"claude","email":"a@b.com"},
      {"provider":"quasar-api","email":"ops@b.com","someNewField":42}
    ]}
    """#
    try Data(json.utf8).write(to: tmp)

    var cfg = try AppConfig.load(from: tmp)
    cfg.accounts.append(Account(provider: .codex, email: "c@d.com"))   // an ordinary edit + persist
    try cfg.save(to: tmp)

    let obj = try JSONSerialization.jsonObject(with: Data(contentsOf: tmp)) as? [String: Any]
    let accounts = try #require(obj?["accounts"] as? [[String: Any]])
    #expect(accounts.count == 3)
    let preserved = try #require(accounts.first { $0["provider"] as? String == "quasar-api" })
    #expect(preserved["email"] as? String == "ops@b.com")
    #expect(preserved["someNewField"] as? Int == 42)   // carried verbatim, not re-derived

    // Re-reading gives the same two readable accounts, in order, with the unknown one still aside.
    let again = try AppConfig.load(from: tmp)
    #expect(again.accounts.map(\.email) == ["a@b.com", "c@d.com"])
    #expect(again.unreadableAccounts.count == 1)
}

/// The Gemini provider is *shown* as Antigravity, but `gemini` is persisted in four places — the
/// config entry, the pool key, the credential envelope tag and the alert-state key. A config and a
/// pool item written before the rename must still come back as the same, signed-in account: a
/// renamed raw value would route the entry to `unreadableAccounts` and the account would vanish.
@Test func preRenameGeminiAccountStillLoadsWithItsCredential() throws {
    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        .appendingPathComponent("cfg-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: tmp) }
    let json = #"""
    {"refreshIntervalSec":300,"alertsEnabled":true,
     "accounts":[{"provider":"gemini","email":"g@example.com","gcpProject":"proj-1"}]}
    """#
    try Data(json.utf8).write(to: tmp)

    let cfg = try AppConfig.load(from: tmp)
    #expect(cfg.unreadableAccounts.isEmpty)
    let account = try #require(cfg.accounts.first)
    #expect(account == Account(provider: .gemini, email: "g@example.com", gcpProject: "proj-1"))
    #expect(account.poolKey == "gemini:g@example.com")

    // The credential envelope exactly as a pre-rename build wrote it.
    let store = InMemorySecretStore()
    let envelope = #"""
    {"tag":"gemini","v":{"accessToken":"AT","refreshToken":"RT","idToken":"ID",
     "expiryDate":1,"scope":"s","tokenType":"Bearer"}}
    """#
    try store.set(Data(envelope.utf8), service: KeychainPool.service, account: "gemini:g@example.com")
    guard case let .gemini(cred) = KeychainPool(store: store).load(for: account) else {
        Issue.record("pre-rename gemini credential did not load"); return
    }
    #expect(cred.refreshToken == "RT")

    // Alert state recorded before the rename keeps applying to the same metric.
    let metric = AlertMetric(provider: .gemini, poolKey: account.poolKey, displayLabel: "g@example.com",
                             metricId: "gemini-flash", metricName: "gemini-flash",
                             kind: .remainingFraction(0.5, resetAt: nil))
    #expect(AlertState().key(for: metric) == "gemini\u{0}gemini:g@example.com\u{0}gemini-flash")

    // And a save writes the entry back under the same raw value.
    try cfg.save(to: tmp)
    let saved = try JSONSerialization.jsonObject(with: Data(contentsOf: tmp)) as? [String: Any]
    let savedAccounts = try #require(saved?["accounts"] as? [[String: Any]])
    #expect(savedAccounts.map { $0["provider"] as? String } == ["gemini"])
}

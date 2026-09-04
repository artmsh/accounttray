import Foundation

public struct AppConfig: Sendable {
    public static let defaultRefreshIntervalSec = 300
    /// Below 30s the pollers would hammer the provider APIs; above a day the timer is pointless.
    public static let refreshIntervalRange: ClosedRange<Int> = 30...86_400

    public static func clampedInterval(_ seconds: Int) -> Int {
        min(max(seconds, refreshIntervalRange.lowerBound), refreshIntervalRange.upperBound)
    }

    /// Clamps in `Double` space first: `Int(_:)` traps on NaN, infinity, and anything past
    /// `Int.max`, all of which a free-form numeric text field can produce. Infinities are ordered
    /// so they clamp to a bound; NaN is not, so it falls back to the default.
    public static func clampedInterval(_ seconds: Double) -> Int {
        guard !seconds.isNaN else { return defaultRefreshIntervalSec }
        let lo = Double(refreshIntervalRange.lowerBound)
        let hi = Double(refreshIntervalRange.upperBound)
        return Int(min(max(seconds.rounded(), lo), hi))
    }

    private var _refreshIntervalSec: Int
    /// Always stores a clamped value, whoever assigns it (settings UI, decoded config, tests).
    public var refreshIntervalSec: Int {
        get { _refreshIntervalSec }
        set { _refreshIntervalSec = Self.clampedInterval(newValue) }
    }
    public var accounts: [Account]
    public var alertsEnabled: Bool
    public init(refreshIntervalSec: Int = defaultRefreshIntervalSec,
                accounts: [Account] = [], alertsEnabled: Bool = true) {
        self._refreshIntervalSec = Self.clampedInterval(refreshIntervalSec)
        self.accounts = accounts
        self.alertsEnabled = alertsEnabled
    }
}

extension AppConfig: Codable {
    private enum CodingKeys: String, CodingKey {
        case refreshIntervalSec, accounts, alertsEnabled
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        _refreshIntervalSec = Self.clampedInterval(try c.decode(Int.self, forKey: .refreshIntervalSec))
        accounts = try c.decode([Account].self, forKey: .accounts)
        alertsEnabled = try c.decodeIfPresent(Bool.self, forKey: .alertsEnabled) ?? true
    }

    // Explicit: the backing store is `_refreshIntervalSec`, which has no matching coding key.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(refreshIntervalSec, forKey: .refreshIntervalSec)
        try c.encode(accounts, forKey: .accounts)
        try c.encode(alertsEnabled, forKey: .alertsEnabled)
    }

    public static var defaultURL: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return home.appendingPathComponent(".config/account-tray/config.json")
    }

    public static func load(from url: URL = defaultURL) throws -> AppConfig {
        guard FileManager.default.fileExists(atPath: url.path) else { return AppConfig() }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(AppConfig.self, from: data)
    }

    public func save(to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try enc.encode(self).write(to: url, options: .atomic)
    }
}

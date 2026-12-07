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
    /// Where switchyard is, for router-owned Codex accounts (`SwitchyardBroker`). Omitted when nil.
    public var switchyard: SwitchyardSettings?

    /// Account entries this build cannot interpret, carried verbatim from the file it was loaded
    /// from and written back out unchanged. Snapshots roll forward *and* back: a build that has not
    /// heard of a `ProviderID` raw value must not decide the account never existed, because the
    /// very next `save()` would then delete a working account out of the user's config for good.
    /// They are invisible to the rest of the app — nothing here can render or refresh them — and
    /// they are appended after the accounts this build does understand, so their presence never
    /// reorders the visible rows.
    var unreadableAccounts: [JSONValue] = []

    public init(refreshIntervalSec: Int = defaultRefreshIntervalSec,
                accounts: [Account] = [], alertsEnabled: Bool = true,
                switchyard: SwitchyardSettings? = nil) {
        self._refreshIntervalSec = Self.clampedInterval(refreshIntervalSec)
        self.accounts = accounts
        self.alertsEnabled = alertsEnabled
        self.switchyard = switchyard
    }
}

extension AppConfig: Codable {
    private enum CodingKeys: String, CodingKey {
        case refreshIntervalSec, accounts, alertsEnabled, switchyard
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        _refreshIntervalSec = Self.clampedInterval(try c.decode(Int.self, forKey: .refreshIntervalSec))
        // Element by element, not `[Account].self`: one entry naming a provider this build does not
        // have would otherwise fail the whole decode, `load` would throw, `start()` would fall back
        // to an empty AppConfig, and the first `persist()` would overwrite the file with no accounts
        // at all. So an entry that cannot be read is set aside rather than fatal — and set aside
        // rather than dropped, so `save` puts it back.
        let raw = try c.decode([JSONValue].self, forKey: .accounts)
        var known: [Account] = []
        var unreadable: [JSONValue] = []
        for entry in raw {
            if let a = entry.decoded(as: Account.self) { known.append(a) } else { unreadable.append(entry) }
        }
        accounts = known
        unreadableAccounts = unreadable
        alertsEnabled = try c.decodeIfPresent(Bool.self, forKey: .alertsEnabled) ?? true
        switchyard = try c.decodeIfPresent(SwitchyardSettings.self, forKey: .switchyard)
    }

    // Explicit: the backing store is `_refreshIntervalSec`, which has no matching coding key.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(refreshIntervalSec, forKey: .refreshIntervalSec)
        if unreadableAccounts.isEmpty {
            try c.encode(accounts, forKey: .accounts)
        } else {
            var arr = try accounts.map { try JSONValue(encoding: $0) }
            arr.append(contentsOf: unreadableAccounts)
            try c.encode(arr, forKey: .accounts)
        }
        try c.encode(alertsEnabled, forKey: .alertsEnabled)
        try c.encodeIfPresent(switchyard, forKey: .switchyard)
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


/// A JSON value carried verbatim, so a config entry this build cannot interpret survives a
/// load/save round trip byte-for-byte in meaning. Deliberately not a general-purpose type: it
/// exists only to make forward/backward compatibility of `config.json` a property of the file
/// format rather than of which build happens to write last.
enum JSONValue: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        // Order matters: JSONDecoder is strict about JSON booleans, and `Int` before `Double` keeps
        // whole numbers from being re-emitted as "3.0".
        if c.decodeNil() { self = .null }
        else if let v = try? c.decode(Bool.self) { self = .bool(v) }
        else if let v = try? c.decode(Int.self) { self = .int(v) }
        else if let v = try? c.decode(Double.self) { self = .double(v) }
        else if let v = try? c.decode(String.self) { self = .string(v) }
        else if let v = try? c.decode([JSONValue].self) { self = .array(v) }
        else if let v = try? c.decode([String: JSONValue].self) { self = .object(v) }
        else {
            throw DecodingError.dataCorruptedError(in: c, debugDescription: "unrepresentable JSON value")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null:            try c.encodeNil()
        case .bool(let v):     try c.encode(v)
        case .int(let v):      try c.encode(v)
        case .double(let v):   try c.encode(v)
        case .string(let v):   try c.encode(v)
        case .array(let v):    try c.encode(v)
        case .object(let v):   try c.encode(v)
        }
    }

    /// Round-trips through JSON so a preserved value can be re-read as a concrete type once the
    /// build does know it — and, on the way in, so an entry that fails is set aside intact.
    func decoded<T: Decodable>(as type: T.Type) -> T? {
        guard let data = try? JSONEncoder().encode(self) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    init<T: Encodable>(encoding value: T) throws {
        let data = try JSONEncoder().encode(value)
        self = try JSONDecoder().decode(JSONValue.self, from: data)
    }
}

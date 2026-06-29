import Foundation

public struct AppConfig: Sendable {
    public var refreshIntervalSec: Int
    public var accounts: [Account]
    public var alertsEnabled: Bool
    public init(refreshIntervalSec: Int = 300, accounts: [Account] = [], alertsEnabled: Bool = true) {
        self.refreshIntervalSec = refreshIntervalSec; self.accounts = accounts
        self.alertsEnabled = alertsEnabled
    }
}

extension AppConfig: Codable {
    private enum CodingKeys: String, CodingKey {
        case refreshIntervalSec, accounts, alertsEnabled
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        refreshIntervalSec = try c.decode(Int.self, forKey: .refreshIntervalSec)
        accounts = try c.decode([Account].self, forKey: .accounts)
        alertsEnabled = try c.decodeIfPresent(Bool.self, forKey: .alertsEnabled) ?? true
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

import Foundation

public struct AppConfig: Codable, Sendable {
    public var refreshIntervalSec: Int
    public var accounts: [Account]
    public init(refreshIntervalSec: Int = 300, accounts: [Account] = []) {
        self.refreshIntervalSec = refreshIntervalSec; self.accounts = accounts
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

import Foundation

public final class AlertStateStore: Sendable {
    private let url: URL

    public init(url: URL? = nil) {
        self.url = url ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("AccountTray/alert-state.json")
    }

    private struct Envelope: Codable {
        let version: Int
        let state: [String: MetricLevel]
    }

    public func load() -> AlertState {
        guard let data = try? Data(contentsOf: url),
              let env = try? JSONDecoder().decode(Envelope.self, from: data),
              env.version == 1
        else { return [:] }
        return env.state
    }

    public func save(_ state: AlertState) {
        let env = Envelope(version: 1, state: state)
        guard let data = try? JSONEncoder().encode(env) else { return }
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            NSLog("AlertStateStore: \(error)")
        }
    }
}

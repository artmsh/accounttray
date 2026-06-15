import Foundation

public protocol SecretStore: Sendable {
    func get(service: String, account: String) -> Data?
    func set(_ data: Data, service: String, account: String) throws
    func delete(service: String, account: String) throws
}

public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private var store: [String: Data] = [:]
    private let lock = NSLock()
    public init() {}
    private func key(_ s: String, _ a: String) -> String { "\(s)\u{0}\(a)" }
    public func get(service: String, account: String) -> Data? {
        lock.lock(); defer { lock.unlock() }; return store[key(service, account)]
    }
    public func set(_ data: Data, service: String, account: String) throws {
        lock.lock(); defer { lock.unlock() }; store[key(service, account)] = data
    }
    public func delete(service: String, account: String) throws {
        lock.lock(); defer { lock.unlock() }; store[key(service, account)] = nil
    }
}

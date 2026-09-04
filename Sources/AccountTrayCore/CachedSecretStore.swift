import Foundation

/// Read-through cache over any SecretStore.
/// First `get()` hits the underlying store; subsequent reads return cached data.
/// `set()` and `delete()` update both cache and underlying store.
public final class CachedSecretStore: SecretStore, @unchecked Sendable {
    private let underlying: SecretStore
    private var cache: [String: Data?] = [:]
    private let lock = NSLock()

    public init(_ underlying: SecretStore) { self.underlying = underlying }

    private func cacheKey(_ service: String, _ account: String) -> String { "\(service)\u{0}\(account)" }

    public func get(service: String, account: String) -> Data? {
        let k = cacheKey(service, account)
        lock.lock()
        if let cached = cache[k] { lock.unlock(); return cached }
        lock.unlock()
        let value = underlying.get(service: service, account: account)
        lock.lock()
        // A set()/delete() may have completed while the underlying read was in flight; its value
        // is newer than ours, so fill the cache only if it is still empty.
        if let cached = cache[k] { lock.unlock(); return cached }
        cache.updateValue(value, forKey: k)
        lock.unlock()
        return value
    }

    public func set(_ data: Data, service: String, account: String) throws {
        try underlying.set(data, service: service, account: account)
        let k = cacheKey(service, account)
        lock.lock(); cache[k] = data; lock.unlock()
    }

    public func delete(service: String, account: String) throws {
        try underlying.delete(service: service, account: account)
        let k = cacheKey(service, account)
        lock.lock(); cache.updateValue(nil, forKey: k); lock.unlock()
    }
}

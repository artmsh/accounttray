import Testing
import Foundation
@testable import AccountTrayCore

/// Spy that records how many times `get` reaches the underlying store,
/// so tests can prove the cache actually suppresses repeat reads.
private final class CountingStore: SecretStore, @unchecked Sendable {
    let inner = InMemorySecretStore()
    private(set) var getCount = 0
    private let lock = NSLock()
    func get(service: String, account: String) -> Data? {
        lock.lock(); getCount += 1; lock.unlock()
        return inner.get(service: service, account: account)
    }
    func set(_ data: Data, service: String, account: String) throws {
        try inner.set(data, service: service, account: account)
    }
    func delete(service: String, account: String) throws {
        try inner.delete(service: service, account: account)
    }
}

@Test func cacheServesPositiveReadWithoutRehitting() throws {
    let spy = CountingStore()
    try spy.set(Data("v".utf8), service: "svc", account: "a")
    let cache = CachedSecretStore(spy)

    #expect(cache.get(service: "svc", account: "a") == Data("v".utf8))
    #expect(cache.get(service: "svc", account: "a") == Data("v".utf8))
    #expect(spy.getCount == 1)   // second read served from cache
}

/// Regression: a miss must be cached as a nil sentinel, not dropped.
/// Before the fix `cache[k] = nil` removed the key, so every get re-hit the store.
@Test func cacheServesNegativeReadWithoutRehitting() throws {
    let spy = CountingStore()
    let cache = CachedSecretStore(spy)

    #expect(cache.get(service: "svc", account: "missing") == nil)
    #expect(cache.get(service: "svc", account: "missing") == nil)
    #expect(spy.getCount == 1)   // miss cached; underlying hit exactly once
}

/// Regression: after delete the negative result must be cached too.
@Test func deleteCachesNegativeResult() throws {
    let spy = CountingStore()
    try spy.set(Data("v".utf8), service: "svc", account: "a")
    let cache = CachedSecretStore(spy)

    _ = cache.get(service: "svc", account: "a")       // prime (getCount = 1)
    try cache.delete(service: "svc", account: "a")
    #expect(cache.get(service: "svc", account: "a") == nil)
    #expect(spy.getCount == 1)   // post-delete read served from negative cache
}

@Test func setUpdatesCacheInPlace() throws {
    let spy = CountingStore()
    let cache = CachedSecretStore(spy)

    _ = cache.get(service: "svc", account: "a")       // caches nil (getCount = 1)
    try cache.set(Data("v".utf8), service: "svc", account: "a")
    #expect(cache.get(service: "svc", account: "a") == Data("v".utf8))
    #expect(spy.getCount == 1)   // set refreshed the cache; no extra underlying read
}

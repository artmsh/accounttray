import Foundation

/// What the vault-backed store is doing, for the Settings pane to show. A failure here is not
/// fatal to the app — the accounts simply read as unavailable until the vault answers.
public enum VaultStatus: Sendable, Equatable {
    case loading
    case ready(items: Int)
    case failed(String)
}

/// A `SecretStore` whose items live in a Bitwarden-compatible vault instead of the login keychain.
///
/// Why this exists: an ad-hoc-signed app gets a new code identity on every build, so the keychain
/// ACL on its own items no longer matches and macOS re-prompts for each one after every update.
/// A vault the app logs into with a password it reads from a config file has no such ACL, so the
/// app's own pool becomes prompt-free. What it cannot help with is the *provider-native* items
/// written by other tools (`Claude Code-credentials`); those stay on `KeychainSecretStore`.
///
/// Shape: log in and sync once, eagerly, on a background queue; serve every `get` from the map
/// that sync produced. `set`/`delete` write through. That is what makes a synchronous, throwing
/// `SecretStore` implementable over a network vault at all.
public final class VaultSecretStore: SecretStore, @unchecked Sendable {

    /// Item names in the vault. The app's own pool service is the common case and gets the short
    /// form so the items stay readable in the vault UI; anything else keeps the service in the path.
    public static func itemName(service: String, account: String, poolService: String) -> String {
        service == poolService ? "accounttray/\(account)" : "accounttray/\(service)/\(account)"
    }

    public static let namePrefix = "accounttray/"

    private let vault: BitwardenVault
    private let poolService: String
    /// Guards the in-memory map. Never held across a network call.
    private let lock = NSLock()
    /// Serializes everything that talks to the vault. `BitwardenVault` holds an access token it
    /// replaces on a 401, and two concurrent writers would also both see "no such item yet" and
    /// create the same item twice. Reads never take this lock: after the warmup they never touch
    /// the network.
    private let vaultLock = NSLock()
    private let loaded = DispatchSemaphore(value: 0)
    private let firstLoadTimeout: TimeInterval

    /// name -> (id, payload). Populated by the sync, kept current by `set`/`delete`; the vault is
    /// asked once per process, exactly like switchyard's per-path cache.
    private var items: [String: (id: String, value: Data)] = [:]
    private var _status: VaultStatus = .loading
    private var didSignal = false

    public var status: VaultStatus { lock.lock(); defer { lock.unlock() }; return _status }

    public init(config: VaultConfig,
                http: BlockingHTTP = URLSessionBlockingHTTP(),
                poolService: String = KeychainPool.service,
                firstLoadTimeout: TimeInterval = 8,
                startWarmup: Bool = true) {
        self.vault = BitwardenVault(config: config, http: http)
        self.poolService = poolService
        self.firstLoadTimeout = firstLoadTimeout
        if startWarmup { DispatchQueue.global(qos: .userInitiated).async { [weak self] in self?.warmup() } }
    }

    // MARK: - warmup

    /// Login + one sync, retried with backoff. Deliberately no keychain fallback: falling back
    /// would re-introduce exactly the prompts the vault exists to remove, and would do it
    /// silently. A vault that is down shows as `.failed` and retries.
    private func warmup(attempt: Int = 0) {
        do {
            vaultLock.lock()
            defer { vaultLock.unlock() }
            try vault.unlock()
            let fetched = try vault.items(prefix: Self.namePrefix)
            lock.lock()
            items = Dictionary(fetched.map { ($0.name, ($0.id, $0.value)) }, uniquingKeysWith: { a, _ in a })
            _status = .ready(items: items.count)
            signalLoadedLocked()
            lock.unlock()
        } catch {
            lock.lock()
            _status = .failed(String(describing: error))
            signalLoadedLocked()   // unblock readers; they get nil, not a hang
            lock.unlock()
            let delay = min(pow(3.0, Double(attempt)) * 5.0, 300.0)
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.retryWarmup(attempt: attempt + 1)
            }
        }
    }

    private func retryWarmup(attempt: Int) {
        lock.lock()
        let stillFailed = { if case .failed = _status { return true } else { return false } }()
        lock.unlock()
        guard stillFailed else { return }
        warmup(attempt: attempt)
    }

    /// The first `get` may land before the sync finishes; it waits, once, rather than reporting a
    /// missing credential that is merely not fetched yet. Bounded, because that read can happen on
    /// the main thread: a vault that is slow costs one refresh cycle, not a frozen menu bar.
    private func waitForFirstLoad() {
        lock.lock()
        let pending = !didSignal
        lock.unlock()
        guard pending else { return }
        _ = loaded.wait(timeout: .now() + firstLoadTimeout)
    }

    private func signalLoadedLocked() {
        guard !didSignal else { return }
        didSignal = true
        loaded.signal()
    }

    // MARK: - SecretStore

    public func get(service: String, account: String) -> Data? {
        waitForFirstLoad()
        let name = Self.itemName(service: service, account: account, poolService: poolService)
        lock.lock(); defer { lock.unlock() }
        return items[name]?.value
    }

    public func set(_ data: Data, service: String, account: String) throws {
        waitForFirstLoad()
        let name = Self.itemName(service: service, account: account, poolService: poolService)
        vaultLock.lock()
        defer { vaultLock.unlock() }
        lock.lock()
        let existing = items[name]?.id
        lock.unlock()
        let id = try vault.put(name: name, username: account, value: data, existingID: existing)
        lock.lock(); items[name] = (id, data); lock.unlock()
    }

    public func delete(service: String, account: String) throws {
        waitForFirstLoad()
        let name = Self.itemName(service: service, account: account, poolService: poolService)
        vaultLock.lock()
        defer { vaultLock.unlock() }
        lock.lock()
        let existing = items[name]?.id
        lock.unlock()
        guard let existing else { return }   // already gone: deleting is idempotent
        try vault.softDelete(id: existing)
        lock.lock(); items[name] = nil; lock.unlock()
    }

    // MARK: - migration

    /// Copy any pool item that the vault does not have yet out of `source` and into the vault.
    ///
    /// Order is what makes this safe to interrupt: write the item, then confirm it is readable
    /// from the map that the write updated. Nothing is removed from the keychain — the old item
    /// simply stops being read, and deleting it is the operator's call, not this function's.
    /// Returns the accounts it moved.
    @discardableResult
    public func migrate(accounts: [Account], from source: SecretStore) throws -> [String] {
        waitForFirstLoad()
        guard case .ready = status else { return [] }
        var moved: [String] = []
        for account in accounts {
            let name = Self.itemName(service: poolService, account: account.poolKey, poolService: poolService)
            lock.lock(); let present = items[name] != nil; lock.unlock()
            if present { continue }
            guard let data = source.get(service: poolService, account: account.poolKey) else { continue }
            try set(data, service: poolService, account: account.poolKey)
            moved.append(account.poolKey)
        }
        return moved
    }
}

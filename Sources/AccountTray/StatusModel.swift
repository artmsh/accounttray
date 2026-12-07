import Foundation
import AccountTrayCore
import Combine
import SwiftUI

@MainActor
final class StatusModel: ObservableObject {
    @Published var config = AppConfig()
    /// A failed read must never turn the next settings save into an empty-account overwrite.
    @Published private(set) var configLoadError: String?
    var canEditConfig: Bool { configLoadError == nil }
    var configPath: String { configURL.path }
    @Published var reports: [Account: Result<UsageReport, Error>] = [:]
    @Published var activeByProvider: [ProviderID: String] = [:]   // email
    @Published var lastRefresh: Date?

    // ── Compact-panel UI state ───────────────────────────────────────────────
    @Published var expandedKey: String?         // Account.poolKey of the expanded row
    @Published var confirmTarget: Account?       // pending switch confirmation
    @Published var signOutTarget: Account?       // pending sign-out confirmation
    @Published var toast: ToastModel?
    @Published var windowMode: WindowMode = .settings   // what the real Window shows
    @Published var addPreset: AddPreset?         // add panel's starting provider (deep link)

    struct ToastModel: Identifiable, Equatable {
        let id = UUID(); let message: String; let icon: String; let color: Color
        static func == (l: ToastModel, r: ToastModel) -> Bool { l.id == r.id }
    }
    enum WindowMode: Equatable { case settings, add }
    /// A link's provider for the add panel, held until the panel applies it. The nonce makes a
    /// second link naming the same provider still a change the open panel sees.
    struct AddPreset: Equatable { let provider: ProviderID; var nonce = UUID() }

    /// Puts the window on the add flow. `preset` comes only from a link; the in-app Add button
    /// passes none, so a preset a link left unapplied never leaks into a later, unrelated add.
    func showAddPanel(preset provider: ProviderID? = nil) {
        guard canEditConfig else { windowMode = .settings; return }
        addPreset = provider.map { AddPreset(provider: $0) }
        windowMode = .add
    }

    @Published var notifAuthStatus: NotifAuthStatus = .notRequested

    private var toastTask: Task<Void, Never>?
    private var prevUsed: [String: Double] = [:]  // "poolKey|window" → usedPercent, for reset detection

    /// Injected so tests can drive the real model over an in-memory store and a throwaway file
    /// instead of the user's own Keychain/vault and `~/.config/account-tray/config.json`.
    private let pool: KeychainPool
    private let configURL: URL
    private let switcher: AccountSwitcher
    /// Brokers router-owned Codex logins through switchyard; configured from `config.switchyard`.
    let broker: SwitchyardBroker
    private let alertCoordinator: AlertCoordinator
    private var timer: Timer?

    private let providers: [ProviderID: any Provider]
    private let detector: ActiveDetector

    /// `providers`, `nativeStore`, `locations`, `http` and `alertStateURL` are injected for the same
    /// reason `secretStore` and `configURL` are: every mutating call ends in `Task { await refresh() }`,
    /// which fans out over the provider registry (live HTTPS to the provider APIs, with whatever
    /// key the pool hands back — and, for an expiring Claude token, a refresh-token rotation), asks
    /// `ActiveDetector` to read the provider-native locations, and rewrites the alert state file.
    /// A switch writes the switch record and `~/.codex/auth.json`. A test that leaves any of these
    /// on their production values reaches the user's real accounts from a detached task that
    /// outlives the assertions. Under `swift test` the `AppEnv` defaults are already throwaway;
    /// pass an empty registry to keep a test's refresh inert.
    ///
    /// `providers: nil` builds the real registry over the injected stores, `http` and `locations` —
    /// over `secretStore` in particular, so a refreshed token lands in the pool this model reads.
    init(secretStore: SecretStore = AppEnv.secretStore,
         configURL: URL = AppEnv.configURL,
         providers: [ProviderID: any Provider]? = nil,
         nativeStore: SecretStore = AppEnv.nativeStore,
         locations: NativeLocations = AppEnv.nativeLocations,
         http: HTTPClient = AppEnv.http,
         alertStateURL: URL? = AppEnv.alertStateURL,
         broker: SwitchyardBroker? = nil) {
        let pool = KeychainPool(store: secretStore)
        self.pool = pool
        self.configURL = configURL
        let broker = broker ?? SwitchyardBroker(http: http)
        self.broker = broker
        self.providers = providers ?? ProviderRegistry.all(poolStore: secretStore, nativeStore: nativeStore,
                                                           http: http, locations: locations, broker: broker)
        self.switcher = AccountSwitcher(pool: pool, nativeStore: nativeStore, locations: locations, http: http,
                                        broker: broker)
        self.detector = ActiveDetector(pool: pool, nativeStore: nativeStore, http: http, locations: locations)
        self.alertCoordinator = AlertCoordinator(store: AlertStateStore(url: alertStateURL),
                                                 delivery: SystemNotificationDelivery.shared)
    }

    func start() {
        reloadConfig()
    }

    /// Retry only after the user repairs the source file. Keep the last good in-memory config
    /// if a later read fails, but pause all writers until a successful read restores trust.
    @discardableResult
    func reloadConfig() -> Bool {
        do {
            config = try AppConfig.load(from: configURL)
            configLoadError = nil
            broker.configure(config.switchyard)
        } catch {
            configLoadError = String(describing: error)
            timer?.invalidate()
            refreshGeneration &+= 1
            confirmTarget = nil
            signOutTarget = nil
            addPreset = nil
            windowMode = .settings
            NSLog("config load failed: %@", String(describing: error))
            return false
        }
        AppEnv.migrateToVaultIfNeeded(accounts: config.accounts)
        scheduleTimer()
        Task { await refresh() }
        return true
    }

    /// Persist config to the active location (real path, or the throwaway file under --uitesting).
    @discardableResult
    func persist() -> Bool {
        guard canEditConfig else { return false }
        do { try config.save(to: configURL); return true }
        catch { NSLog("config save failed: %@", String(describing: error)); return false }
    }

    /// Add an account (if not already present), persist, and reload usage. Centralizes the
    /// mutate→persist→refresh sequence so callers can't drift on the persist/refresh policy.
    /// An account is identified by its `poolKey` (provider + email), because that is what the
    /// credential is stored under. Matching on the whole struct instead let the same address in
    /// twice under two labels, sharing one credential slot — so signing out of one row deleted the
    /// other's credential. Re-adding a known address updates its label in place rather than
    /// creating a second row.
    func addAccount(_ a: Account) {
        guard canEditConfig else { return }
        if let i = config.accounts.firstIndex(where: { $0.poolKey == a.poolKey }) {
            // Signing in again replaces the credential, not the hand-edited config: the add flow
            // knows nothing of a label, gcpProject, baseURL or refreshedBy, so it must not wipe
            // them. A new sign-in for a router-owned account stays router-owned: it is the user
            // who knows whether the router imports the new grant too.
            var merged = a
            merged.label = a.label ?? config.accounts[i].label
            merged.gcpProject = a.gcpProject ?? config.accounts[i].gcpProject
            merged.baseURL = a.baseURL ?? config.accounts[i].baseURL
            merged.refreshedBy = a.refreshedBy ?? config.accounts[i].refreshedBy
            if config.accounts[i] != merged { config.accounts[i] = merged; persist() }
        } else {
            config.accounts.append(a)
            persist()
        }
        Task { await refresh() }
    }

    /// Remove an account, drop its stored credential, persist, and reload usage.
    ///
    /// Signing out has to take the credential with it: leaving it behind means an account the user
    /// removed from the UI still has a live OAuth token or API key sitting in the pool, and adding
    /// the same address back would silently resurrect the old secret instead of asking for a new
    /// one. `KeychainPool.delete` is scoped to the app's own service (`dev.corevector.accounttray`)
    /// and this account's `poolKey`, so it can only ever remove AccountTray's copy — the provider's
    /// own item (the Claude CLI's "Claude Code-credentials", Codex's auth.json) lives behind
    /// `AppEnv.nativeStore` and is untouched. When a vault is configured the pool *is* the vault,
    /// so this deletes there; a pre-vault keychain copy left behind by `migrateToVaultIfNeeded` is
    /// deliberately not chased, for the same reason the migration does not remove it.
    ///
    /// A store that refuses the delete must not strand the account in the list: the row is removed
    /// either way and the failure is logged.
    /// Sign-out asks first, for the same reason a switch does: it is not a hide, it deletes the
    /// credential. An OAuth account costs a full re-login to restore and an API key must be minted
    /// again at the provider, so a mis-aimed trash icon is not recoverable from inside the app.
    func requestSignOut(_ a: Account) {
        guard canEditConfig else { return }
        signOutTarget = a
    }
    func cancelSignOut() { signOutTarget = nil }
    func confirmSignOut() {
        guard canEditConfig, let a = signOutTarget else { return }
        signOutTarget = nil
        removeAccount(a)
        flash("Signed out \(a.email)", icon: "checkmark", color: .green)
    }

    /// Marks an account as refreshed by switchyard (or clears the mark), by `poolKey`: the flag is
    /// part of `Account`'s identity, so the row the caller holds may already be stale. Refreshes,
    /// because the account's report is keyed by the old value and the fetch path changes with it.
    func setRefreshedBySwitchyard(_ on: Bool, for a: Account) {
        guard canEditConfig, Account.routerOwnableProviders.contains(a.provider),
              let i = config.accounts.firstIndex(where: { $0.poolKey == a.poolKey }) else { return }
        let owner = on ? Account.switchyard : nil
        guard config.accounts[i].refreshedBy != owner else { return }
        config.accounts[i].refreshedBy = owner
        // A switch staged before the mark went on holds the unmarked copy; drop it. (`switchTo`
        // re-reads the configured entry anyway, and installs only a delegation.)
        if on, confirmTarget?.poolKey == a.poolKey { confirmTarget = nil }
        persist()
        Task { await refresh() }
    }

    func removeAccount(_ a: Account) {
        guard canEditConfig else { return }
        // By `poolKey`, like the credential below: a caller's copy may predate a marker change.
        config.accounts.removeAll { $0.poolKey == a.poolKey }
        do { try pool.delete(a) }
        catch { NSLog("sign out: could not delete credential for %@: %@", a.poolKey, String(describing: error)) }
        persist()
        Task { await refresh() }
    }

    func scheduleTimer() {
        timer?.invalidate()
        guard canEditConfig else { return }
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(config.refreshIntervalSec), repeats: true) { [weak self] _ in
            Task { await self?.refresh() }
        }
    }

    func accounts(for id: ProviderID) -> [Account] { config.accounts.filter { $0.provider == id } }

    /// Bumped by every `refresh()`; a refresh whose generation is stale on resume drops its
    /// results instead of clobbering the newer ones.
    private var refreshGeneration = 0

    func refresh() async {
        guard canEditConfig else { return }
        refreshGeneration &+= 1
        let generation = refreshGeneration
        // One snapshot for both halves: add/remove during the fetch would otherwise make the
        // usage results and the active-account detection disagree about the account list.
        let snapshot = config.accounts

        let coord = UsageCoordinator(providers: providers) { [pool] acc in pool.load(for: acc) }
        let results = await coord.fetchAll(snapshot)
        var active: [ProviderID: String] = [:]
        for id in ProviderID.allCases {
            let candidates = snapshot.filter { $0.provider == id }
            if let email = await detector.activeEmail(provider: id, candidates: candidates) {
                active[id] = email
            }
        }
        guard generation == refreshGeneration else { return }   // superseded while suspended

        self.reports = results
        self.activeByProvider = active
        self.lastRefresh = Date()
        detectResets(results)   // bell toast when a busy window has just reset (quota freed)
        await alertCoordinator.process(results: results, alertsEnabled: config.alertsEnabled)
    }

    func refreshNotifAuthStatus() {
        Task { notifAuthStatus = await alertCoordinator.delivery.authorizationStatus() }
    }

    func isActive(_ a: Account) -> Bool { activeByProvider[a.provider] == a.email }

    /// A router-owned account is installed into its CLI only as a switchyard delegation, so only a
    /// Codex one, and only with `switchyard` configured: see `AccountSwitcher.SwitchError.routerOwned`.
    func canSwitch(_ a: Account) -> Bool {
        guard ProviderCapability.of(a.provider).supportsSwitch else { return false }
        guard a.isRouterOwned else { return true }
        return a.provider == .codex && config.switchyard?.baseURL != nil
    }

    /// - Returns: whether the account was actually made active. Callers toast on the result;
    ///   a missing credential or an unsupported provider is a failure, not a silent no-op.
    ///
    /// Async because the departing Claude Code credential may need a `/profile` call to be
    /// attributed before it is adopted into the pool — see `AccountSwitcher`.
    @discardableResult
    func switchTo(_ staged: Account) async -> Bool {
        guard canEditConfig else { return false }
        // The configured entry, not the caller's copy: a confirmation staged before the account
        // was marked router-owned still holds the unmarked value, and installing that would hand
        // the CLI the router's spent refresh token.
        guard let a = config.accounts.first(where: { $0.poolKey == staged.poolKey }) else { return false }
        do {
            try await switcher.activate(a, candidates: config.accounts)
            Task { await refresh() }
            return true
        } catch {
            NSLog("switch to %@ failed: %@", a.poolKey, String(describing: error))
            return false
        }
    }

    // ── Compact-panel actions ────────────────────────────────────────────────
    func toggleExpand(_ a: Account) {
        let k = a.poolKey
        withAnimation(.easeOut(duration: 0.16)) { expandedKey = (expandedKey == k ? nil : k) }
    }
    func isExpanded(_ a: Account) -> Bool { expandedKey == a.poolKey }

    /// "Use" on an inactive switchable account → ask for confirmation (live-credential swap).
    func requestSwitch(_ a: Account) {
        guard canEditConfig, canSwitch(a), !isActive(a) else { return }
        confirmTarget = a
    }
    func cancelSwitch() { confirmTarget = nil }
    func confirmSwitch() {
        guard let t = confirmTarget else { return }
        confirmTarget = nil
        Task {
            if await switchTo(t) {
                flash("Switched \(ProviderInfo.of(t.provider).name) → \(t.email)", icon: "checkmark", color: .green)
            } else {
                flash("Could not switch to \(t.email)", icon: "xmark", color: .red)
            }
        }
    }

    func refreshAndToast() {
        Task {
            await refresh()
            flash("Refreshed quota for \(config.accounts.count) accounts", icon: "arrow.clockwise", color: .blue)
        }
    }

    /// Transient bottom toast (auto-dismiss after 3.2s).
    func flash(_ message: String, icon: String = "checkmark", color: Color = .green) {
        toastTask?.cancel()
        toast = ToastModel(message: message, icon: icon, color: color)
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    /// Active account for a provider (or the first one configured) — whose numbers the menu bar
    /// speaks for. Switching accounts changes what the tray reports, which is the point.
    func activeAccount(_ id: ProviderID) -> Account? {
        config.accounts.first { $0.provider == id && isActive($0) }
            ?? config.accounts.first { $0.provider == id }
    }

    /// What one menu-bar row draws: the binding window's spend against the clock (see
    /// `GlanceFormat.reading`). The bar renders the `segments`; `text` ("1w 15%[+5]", naming the
    /// window) survives as the button's tooltip and accessibility label,
    /// because a picture alone leaves VoiceOver with nothing to say.
    struct Glance {
        let provider: ProviderID
        let text: String
        let segments: GlanceFormat.Segments
    }

    /// The rows the tray stacks, in a fixed order rather than by whoever reported first — a gauge
    /// whose rows swap places between refreshes cannot be read at a glance. Providers with no
    /// usable report are dropped, so the item shrinks to what it can actually say.
    var glances: [Glance] { [.claude, .codex].compactMap(glance(for:)) }

    func glance(for id: ProviderID) -> Glance? {
        guard let a = activeAccount(id), case .success(let report)? = reports[a],
              let r = GlanceFormat.reading(windows: report.windows,
                                           limitReached: report.limitReached) else { return nil }
        // The window is named: once the gauge can speak for 5h, 1w or 1m, a bare "100%" no longer
        // says which allowance ran out.
        return Glance(provider: id, text: "\(r.label) \(r.text)", segments: r.segments)
    }

    /// Detect a window that just reset (was busy, now near-empty) and notify once.
    private func detectResets(_ results: [Account: Result<UsageReport, Error>]) {
        var freed: String?
        for (acc, res) in results {
            guard case .success(let r) = res else { continue }
            for w in r.windows {
                let key = "\(acc.poolKey)|\(w.label)"
                if let old = prevUsed[key], old >= 50, w.usedPercent <= 10, freed == nil {
                    freed = "\(ProviderInfo.of(acc.provider).name) · \(acc.email) — \(w.label) reset, quota freed"
                }
                prevUsed[key] = w.usedPercent
            }
        }
        if let msg = freed { flash(msg, icon: "bell.fill", color: .blue) }
    }
}

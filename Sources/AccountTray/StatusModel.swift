import Foundation
import AccountTrayCore
import Combine
import SwiftUI

@MainActor
final class StatusModel: ObservableObject {
    @Published var config = AppConfig()
    @Published var reports: [Account: Result<UsageReport, Error>] = [:]
    @Published var activeByProvider: [ProviderID: String] = [:]   // email
    @Published var lastRefresh: Date?

    // ── Compact-panel UI state ───────────────────────────────────────────────
    @Published var expandedKey: String?         // Account.poolKey of the expanded row
    @Published var confirmTarget: Account?       // pending switch confirmation
    @Published var toast: ToastModel?
    @Published var windowMode: WindowMode = .settings   // what the real Window shows

    struct ToastModel: Identifiable, Equatable {
        let id = UUID(); let message: String; let icon: String; let color: Color
        static func == (l: ToastModel, r: ToastModel) -> Bool { l.id == r.id }
    }
    enum WindowMode: Equatable { case settings, add }

    @Published var notifAuthStatus: NotifAuthStatus = .notRequested

    private var toastTask: Task<Void, Never>?
    private var prevUsed: [String: Double] = [:]  // "poolKey|window" → usedPercent, for reset detection

    private let pool = KeychainPool(store: AppEnv.secretStore)
    private let writer = ActiveAccountWriter(secretStore: AppEnv.nativeStore)
    private let alertCoordinator = AlertCoordinator(delivery: SystemNotificationDelivery.shared)
    private var timer: Timer?

    private lazy var providers: [ProviderID: any Provider] = [
        .claude: ClaudeProvider(), .codex: CodexProvider(),
        .gemini: GeminiProvider(), .deepseek: DeepSeekProvider(),
    ]
    private lazy var detector = ActiveDetector(pool: pool, nativeStore: AppEnv.nativeStore)

    func start() {
        config = (try? AppConfig.load(from: AppEnv.configURL)) ?? AppConfig()
        AppEnv.migrateToVaultIfNeeded(accounts: config.accounts)
        scheduleTimer()
        Task { await refresh() }
    }

    /// Persist config to the active location (real path, or the throwaway file under --uitesting).
    func persist() {
        do { try config.save(to: AppEnv.configURL) }
        catch { NSLog("config save failed: %@", String(describing: error)) }
    }

    /// Add an account (if not already present), persist, and reload usage. Centralizes the
    /// mutate→persist→refresh sequence so callers can't drift on the persist/refresh policy.
    func addAccount(_ a: Account) {
        if !config.accounts.contains(a) {
            config.accounts.append(a)
            persist()
        }
        Task { await refresh() }
    }

    /// Remove an account, persist, and reload usage.
    func removeAccount(_ a: Account) {
        config.accounts.removeAll { $0 == a }
        persist()
        Task { await refresh() }
    }

    func scheduleTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: TimeInterval(config.refreshIntervalSec), repeats: true) { [weak self] _ in
            Task { await self?.refresh() }
        }
    }

    func accounts(for id: ProviderID) -> [Account] { config.accounts.filter { $0.provider == id } }

    /// Bumped by every `refresh()`; a refresh whose generation is stale on resume drops its
    /// results instead of clobbering the newer ones.
    private var refreshGeneration = 0

    func refresh() async {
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

    func canSwitch(_ a: Account) -> Bool { ProviderCapability.of(a.provider).supportsSwitch }

    /// - Returns: whether the account was actually made active. Callers toast on the result;
    ///   a missing credential or an unsupported provider is a failure, not a silent no-op.
    @discardableResult
    func switchTo(_ a: Account) -> Bool {
        guard let cred = pool.load(for: a) else {
            NSLog("switch failed: no stored credential for \(a.email)")
            return false
        }
        do {
            switch cred {
            case .claude(let c): try writer.activateClaude(c, email: a.email)
            case .codex(let c):  try writer.activateCodex(c)
            default:
                NSLog("switch failed: \(a.provider.rawValue) cannot be activated")
                return false
            }
            Task { await refresh() }
            return true
        } catch {
            NSLog("switch failed: \(error)")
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
        guard canSwitch(a), !isActive(a) else { return }
        confirmTarget = a
    }
    func cancelSwitch() { confirmTarget = nil }
    func confirmSwitch() {
        guard let t = confirmTarget else { return }
        let ok = switchTo(t)
        confirmTarget = nil
        if ok {
            flash("Switched \(ProviderInfo.of(t.provider).name) → \(t.email)", icon: "checkmark", color: .green)
        } else {
            flash("Could not switch to \(t.email)", icon: "xmark", color: .red)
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

    /// What one menu-bar row draws: the 5h window's spend against the clock. The bar renders the
    /// `segments`; `text` ("15%[+5]") survives as the button's tooltip and accessibility label,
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
        guard let a = activeAccount(id), case .success(let report)? = reports[a] else { return nil }
        guard let w = report.windows.first(where: { win in
            let l = win.label.lowercased()
            return ["5", "hour", "5h", "5-hour"].contains { l.contains($0) }
        }) ?? report.windows.first else { return nil }
        let spent = min(max(w.usedPercent, 0), 100)
        let elapsed = GlanceFormat.elapsedFraction(
            resetsAt: w.resetsAt,
            windowSeconds: GlanceFormat.windowSeconds(forLabel: w.label))
        return Glance(provider: id,
                      text: GlanceFormat.text(spentPercent: spent, elapsedFraction: elapsed),
                      segments: GlanceFormat.segments(spentPercent: spent, elapsedFraction: elapsed))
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

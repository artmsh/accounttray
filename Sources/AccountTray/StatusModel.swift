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
        scheduleTimer()
        Task { await refresh() }
    }

    /// Persist config to the active location (real path, or the throwaway file under --uitesting).
    func persist() { try? config.save(to: AppEnv.configURL) }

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

    func refresh() async {
        let coord = UsageCoordinator(providers: providers) { [pool] acc in pool.load(for: acc) }
        let results = await coord.fetchAll(config.accounts)
        var active: [ProviderID: String] = [:]
        for id in ProviderID.allCases {
            if let email = await detector.activeEmail(provider: id, candidates: accounts(for: id)) {
                active[id] = email
            }
        }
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

    func switchTo(_ a: Account) {
        guard let cred = pool.load(for: a) else { return }
        do {
            switch cred {
            case .claude(let c): try writer.activateClaude(c)
            case .codex(let c):  try writer.activateCodex(c)
            default: return
            }
            Task { await refresh() }
        } catch { NSLog("switch failed: \(error)") }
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
        switchTo(t)
        confirmTarget = nil
        flash("Switched \(ProviderInfo.of(t.provider).name) → \(t.email)", icon: "checkmark", color: .green)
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

    /// Active Claude account (or first Claude) for the menu-bar glance.
    var activeClaudeAccount: Account? {
        config.accounts.first { $0.provider == .claude && isActive($0) }
            ?? config.accounts.first { $0.provider == .claude }
    }
    /// Menu-bar glance: "78% · 2h14m" + the 5h remaining fraction (label colors it).
    var glance: (text: String, remaining: Double)? {
        guard let a = activeClaudeAccount, case .success? = reports[a] else { return nil }
        let vm = RowVM(account: a, result: reports[a])
        guard vm.kind == .windowed, let rem = vm.h5remaining else { return nil }
        let p = Int((rem * 100).rounded())
        let reset = (vm.h5reset ?? "").replacingOccurrences(of: " ", with: "")
        return (reset.isEmpty ? "\(p)%" : "\(p)% · \(reset)", rem)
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

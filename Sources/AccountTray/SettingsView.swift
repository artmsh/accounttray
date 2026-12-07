import SwiftUI
import AccountTrayCore

// Settings pane shown in the Window (the prototype has no dedicated settings screen — a gear icon
// only — so this is built to the same .pop token system as the popover for visual consistency).

struct SettingsView: View {
    @ObservedObject var model: StatusModel
    @Environment(\.colorScheme) private var scheme
    /// Closes the host window. Not `@Environment(\.dismiss)`: the window is an AppKit NSWindow
    /// (AppDelegate.openSettings), where `dismiss()` was reported as a silent no-op (#33).
    var onDone: () -> Void = {}
    @State private var interval: Double = 300
    @State private var backendSummary = AppEnv.secretBackendSummary
    /// Sign-out deletes the stored credential, so the trash icon opens this rather than acting.
    @State private var confirmingRemoval: Account?

    var body: some View {
        let t = Tokens(scheme)
        return content(t)
            .confirmationDialog(
                confirmingRemoval.map { "Sign out of \($0.email)?" } ?? "",
                isPresented: Binding(get: { confirmingRemoval != nil },
                                     set: { if !$0 { confirmingRemoval = nil } }),
                titleVisibility: .visible,
                presenting: confirmingRemoval
            ) { a in
                Button("Sign out", role: .destructive) {
                    model.removeAccount(a)
                    confirmingRemoval = nil
                }
                Button("Cancel", role: .cancel) { confirmingRemoval = nil }
            } message: { a in
                Text(ProviderCapability.of(a.provider).supportsOAuth
                     ? "AccountTray deletes its copy of the \(ProviderInfo.of(a.provider).name) credential. \(ProviderInfo.of(a.provider).name)'s own login is left alone; adding the account back means signing in again."
                     : "AccountTray deletes its stored \(ProviderInfo.of(a.provider).name) API key. Adding the account back means pasting the key again.")
            }
    }

    @ViewBuilder
    private func content(_ t: Tokens) -> some View {
        VStack(spacing: 0) {
            header(t)
            Rectangle().fill(t.hair).frame(height: 0.5)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if let error = model.configLoadError {
                        configError(error, t)
                    }
                    sectionLabel("ACCOUNTS")
                    if model.config.accounts.isEmpty && model.canEditConfig {
                        Text("No accounts yet.")
                            .font(.system(size: 11.5)).foregroundStyle(t.text3)
                            .padding(.horizontal, 14).padding(.bottom, 4)
                    } else {
                        ForEach(model.config.accounts, id: \.self) { accountRow($0, t) }
                    }
                    Button { model.showAddPanel() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                            Text("Add account…")
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(t.accent)
                        .frame(maxWidth: .infinity).padding(.vertical, 9)
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(t.card))
                    }
                    .buttonStyle(.plain)
                    .disabled(!model.canEditConfig)
                    .accessibilityIdentifier("addAccountButton")
                    .padding(.horizontal, 14).padding(.top, 6)

                    sectionLabel("REFRESH INTERVAL")
                    HStack(spacing: 8) {
                        HStack {
                            TextField("", value: $interval, format: .number)
                                .accessibilityIdentifier("refreshIntervalField")
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(t.text).frame(width: 56)
                            Text("seconds").font(.system(size: 11)).foregroundStyle(t.text2)
                        }
                        .padding(.horizontal, 11).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(t.field))
                        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(t.hairOut, lineWidth: 0.5))
                        Spacer(minLength: 0)
                        Button {
                            model.config.refreshIntervalSec = AppConfig.clampedInterval(interval)
                            interval = Double(model.config.refreshIntervalSec)   // show what was accepted
                            model.persist(); model.scheduleTimer()
                        } label: {
                            Text("Apply").font(.system(size: 12, weight: .medium)).foregroundStyle(t.text)
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(t.cardHi))
                                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(t.hairOut, lineWidth: 0.5))
                        }
                        .buttonStyle(.plain)
                        .disabled(!model.canEditConfig)
                        .accessibilityIdentifier("applyIntervalButton")
                    }
                    .padding(.horizontal, 14)

                    if !AppEnv.isHermetic {
                        LaunchAtLoginToggle().padding(.horizontal, 14).padding(.top, 12)
                    }

                    sectionLabel("QUOTA ALERTS")
                    quotaAlertsSection(t)

                    sectionLabel("CREDENTIAL STORE")
                    credentialStoreSection(t)

                    // Selectable: this is the line a bug report quotes, and retyping a sha is
                    // where it goes wrong.
                    Text("AccountTray \(Self.appVersion)")
                        .font(.system(size: 10.5)).foregroundStyle(t.text3)
                        .textSelection(.enabled)
                        .padding(.horizontal, 14).padding(.top, 16)
                }
                .padding(.bottom, 14)
            }
            .frame(maxHeight: 440)
        }
        .frame(width: Tray.popWidth)
        .background(t.bg)
        .background(.ultraThinMaterial)
        .onAppear {
            interval = Double(model.config.refreshIntervalSec)
            model.refreshNotifAuthStatus()
            backendSummary = AppEnv.secretBackendSummary
        }
        .onChange(of: model.config.refreshIntervalSec) { interval = Double($0) }
    }

    private func configError(_ error: String, _ t: Tokens) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Couldn’t load accounts", systemImage: "exclamationmark.triangle")
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(t.amber)
            Text("Changes are paused to protect your accounts. Repair the configuration file, then reload.")
                .font(.system(size: 11.5)).foregroundStyle(t.text2)
            Text(model.configPath).textSelection(.enabled)
                .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(t.text2)
            Text(error).textSelection(.enabled)
                .font(.system(size: 10.5)).foregroundStyle(t.text3)
            Button("Reload configuration") { model.reloadConfig() }
                .buttonStyle(.plain).foregroundStyle(t.accent)
                .accessibilityIdentifier("reloadConfigButton")
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
    }

    /// Version stamped into the bundle: "v" and the single VERSION integer, plus the build id and
    /// short sha when this is a rolling snapshot build. "dev" when run unbundled. See
    /// `AccountTrayCore.displayVersion`.
    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        return AccountTrayCore.displayVersion(
            short: info?["CFBundleShortVersionString"] as? String,
            build: info?["CFBundleVersion"] as? String,
            snapshotCommit: info?["ATSnapshotCommit"] as? String)
    }

    private func header(_ t: Tokens) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "gearshape").font(.system(size: 14)).foregroundStyle(t.text2)
            Text("Settings").font(.system(size: 13, weight: .semibold)).foregroundStyle(t.text)
            Spacer(minLength: 0)
            Button { onDone() } label: {
                Text("Done").font(.system(size: 12, weight: .medium)).foregroundStyle(t.accent)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settingsDoneButton")
        }
        .padding(.init(top: 10, leading: 14, bottom: 10, trailing: 14))
    }

    private func sectionLabel(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 10, weight: .bold)).tracking(0.8)
            .foregroundStyle(Tokens(scheme).text3)
            .padding(.init(top: 16, leading: 14, bottom: 6, trailing: 14))
    }

    /// Which store the credential pool is in, and — for a vault — whether it has answered.
    /// The vault logs in on a background queue at launch, so this line changes under the reader;
    /// it is polled rather than published because nothing else in the app needs to observe it.
    @ViewBuilder
    private func credentialStoreSection(_ t: Tokens) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(backendSummary).font(.system(size: 12.5)).foregroundStyle(t.text)
            if backendSummary.hasPrefix("Vault") {
                Text("Provider-native items (the Claude CLI's own keychain entry) stay in the Keychain.")
                    .font(.system(size: 10.5)).foregroundStyle(t.text3)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14)
        .onReceive(Timer.publish(every: 2, on: .main, in: .common).autoconnect()) { _ in
            backendSummary = AppEnv.secretBackendSummary
        }
    }

    @ViewBuilder
    private func quotaAlertsSection(_ t: Tokens) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: Binding(
                get: { model.config.alertsEnabled },
                set: { model.config.alertsEnabled = $0; model.persist() }
            )) {
                Text("Quota alerts").font(.system(size: 12.5)).foregroundStyle(t.text)
            }
            .toggleStyle(.switch)
            .disabled(!model.canEditConfig)

            switch model.notifAuthStatus {
            case .allowed:
                Label("Notifications allowed", systemImage: "checkmark.circle")
                    .font(.system(size: 11)).foregroundStyle(t.text3)
            case .denied:
                VStack(alignment: .leading, spacing: 4) {
                    Label("Notifications blocked in System Settings", systemImage: "xmark.circle")
                        .font(.system(size: 11)).foregroundStyle(t.amber)
                    Button("Open Notification Settings") {
                        NSWorkspace.shared.open(
                            URL(string: "x-apple.systempreferences:com.apple.preference.notifications")!)
                    }
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(t.accent)
                    .buttonStyle(.plain)
                }
            case .notRequested:
                Label("Permission requested on first alert", systemImage: "bell.badge")
                    .font(.system(size: 11)).foregroundStyle(t.text3)
            }
        }
        .padding(.horizontal, 14)
    }

    @ViewBuilder
    private func accountRow(_ a: Account, _ t: Tokens) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            accountLine(a, t)
            if Account.routerOwnableProviders.contains(a.provider) {
                refreshedByToggle(a, t)
            }
        }
    }

    /// The router-owned marker (switchyard#186). Offered only on providers whose grants
    /// switchyard imports; off by default. On, the router is the grant's only rotator: a Codex
    /// account holds a switchyard delegation (when `switchyard` is configured) and keeps "Use";
    /// Antigravity refreshes in memory only.
    private func refreshedByToggle(_ a: Account, _ t: Tokens) -> some View {
        Toggle(isOn: Binding(
            get: { a.isRouterOwned },
            set: { model.setRefreshedBySwitchyard($0, for: a) }
        )) {
            Text("Refreshed by switchyard")
                .font(.system(size: 11)).foregroundStyle(t.text2)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .disabled(!model.canEditConfig)
        .help(a.provider == .codex
              ? "Switchyard holds this login and is its only refresher. AccountTray and Use hold a switchyard delegation and refresh through the router, never at OpenAI."
              : "Switchyard imported this login. AccountTray refreshes its access token in memory only and never rewrites the stored grant.")
        .accessibilityIdentifier("refreshedBySwitchyard-\(a.poolKey)")
        .padding(.leading, 14 + 22 + 9).padding(.trailing, 14).padding(.bottom, 8).padding(.top, -4)
    }

    @ViewBuilder
    private func accountLine(_ a: Account, _ t: Tokens) -> some View {
        HStack(spacing: 9) {
            ProviderChip(provider: a.provider, size: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(a.label ?? a.email)
                    .font(.system(size: 12, design: .monospaced))
                    .fontWeight(.medium)
                    .foregroundStyle(t.text)
                    .lineLimit(1).truncationMode(.middle)
                    .accessibilityIdentifier("accountRow-\(a.provider.rawValue)-\(a.email)")
                Text(ProviderInfo.of(a.provider).name)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(t.text3)
            }
            Spacer(minLength: 6)
            if model.isActive(a) {
                HStack(spacing: 3) {
                    Circle().fill(t.accent).frame(width: 5, height: 5)
                    Text("Active")
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.1)
                        .foregroundStyle(t.accent)
                }
                .padding(.vertical, 2.5)
                .padding(.horizontal, 7)
                .background(Capsule().fill(t.accentSoft))
            }
            // The settings window is a real window, so it can raise a native confirmation — unlike
            // the popover, which is `.transient` and closes the moment anything takes key window.
            RemoveButton(label: "Sign out of \(a.email)", identifier: "removeAccount-\(a.poolKey)") {
                confirmingRemoval = a
            }
            .disabled(!model.canEditConfig)
        }
        .padding(.vertical, 8).padding(.horizontal, 14)
    }
}

private struct RemoveButton: View {
    let label: String
    let identifier: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false
    var body: some View {
        let t = Tokens(scheme)
        Button(action: action) {
            Image(systemName: "trash")
                .font(.system(size: 12))
                .foregroundStyle(hovering ? t.red : t.text2)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(hovering ? t.card : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }
}

import ServiceManagement

private extension SMAppService.Status {
    var asLoginItemStatus: LoginItemStatus {
        switch self {
        case .notRegistered: return .notRegistered
        case .enabled: return .enabled
        case .requiresApproval: return .requiresApproval
        case .notFound: return .notFound
        @unknown default: return .notFound
        }
    }
}

struct LaunchAtLoginToggle: View {
    @Environment(\.colorScheme) private var scheme
    @State private var on = SMAppService.mainApp.status == .enabled
    @State private var note = ""

    var body: some View {
        let t = Tokens(scheme)
        VStack(alignment: .leading, spacing: 2) {
            Toggle(isOn: $on) {
                Text("Launch at login").font(.system(size: 12.5)).foregroundStyle(t.text)
            }
            .toggleStyle(.switch)
            .onChange(of: on, perform: { want in
                let result: Result<LoginItemStatus, Error>
                do {
                    if want { try SMAppService.mainApp.register() }
                    else { try SMAppService.mainApp.unregister() }
                    result = .success(SMAppService.mainApp.status.asLoginItemStatus)
                } catch {
                    result = .failure(error)
                }
                let decision = launchAtLoginDecision(registrationResult: result)
                note = decision.note
                if decision.shouldOpenLoginItemsSettings {
                    SMAppService.openSystemSettingsLoginItems()
                }
            })
            if !note.isEmpty {
                Button(action: { SMAppService.openSystemSettingsLoginItems() }) {
                    Text(note).font(.system(size: 10.5)).foregroundStyle(t.amber)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

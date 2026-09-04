import SwiftUI
import AppKit
import AccountTrayCore

// Orchestrates the add-account flow shown in the real Window (the OAuth browser handoff would
// dismiss a menu-bar popover). Uses the design's AddAccountPanel + OAuthWaitingPanel, plus two
// small provider-specific steps the prototype didn't cover: DeepSeek (API key, no browser) and
// Claude (manual paste-code). Codex / Gemini use the loopback "waiting for browser" panel.

struct AddAccountFlow: View {
    @ObservedObject var model: StatusModel
    @Environment(\.colorScheme) private var scheme

    @State private var step: Step = .pick
    @State private var prov: ProviderID = .claude
    @State private var email = ""
    @State private var apiKey = ""
    @State private var claudePaste = ""
    @State private var verifier = PKCE.verifier()
    @State private var state = PKCE.state()
    @State private var errorText: String?
    @State private var busy = false
    /// The in-flight Codex/Gemini loopback login. Kept so that going back, reopening, or picking
    /// another provider tears the listener down — Codex's fixed port 1455 cannot be bound twice.
    @State private var loopbackTask: Task<Void, Never>?

    private let login = LoginController()

    enum Step: Equatable { case pick, deepseekKey, claudePaste, waiting }

    var body: some View {
        Group {
            switch step {
            case .pick:
                AddAccountPanel(onBack: { model.windowMode = .settings },
                                onContinue: handleContinue)
            case .deepseekKey:
                deepseekKeyPanel
            case .claudePaste:
                claudePastePanel
            case .waiting:
                OAuthWaitingPanel(provider: prov, email: email, port: loopbackPort(prov),
                                  onCancel: { back() }, onReopen: { reopen() })
            }
        }
        .frame(width: Tray.popWidth)
    }

    // MARK: routing

    private func handleContinue(_ p: ProviderID, _ e: String) {
        cancelLoopback()
        prov = p; email = e; errorText = nil
        switch p {
        case .deepseek:
            step = .deepseekKey
        case .claude:
            NSWorkspace.shared.open(login.claudeAuthorizeURL(verifier: verifier, state: state))
            step = .claudePaste
        case .codex, .gemini:
            step = .waiting
            loopbackTask = Task { await runLoopback(p, e) }
        }
    }

    private func cancelLoopback() {
        loopbackTask?.cancel()
        loopbackTask = nil
    }

    private func runLoopback(_ p: ProviderID, _ e: String) async {
        do {
            switch p {
            case .codex:  try await login.loginCodex(email: e)
            case .gemini: try await login.loginGemini(email: e)
            default: return
            }
            // Use the provider/email this task was started with: the @State pair may already
            // describe a different flow if the user went back and picked another account.
            finish(provider: p, email: e)
        } catch is CancellationError {
            return   // superseded by back / reopen / another provider — the UI already moved on
        } catch {
            guard !Task.isCancelled else { return }
            errorText = "\(error)"
            step = .pick
            model.flash("Sign-in failed", icon: "xmark", color: .red)
        }
    }

    private func finishDeepSeek() {
        do {
            try login.loginDeepSeek(email: email, apiKey: apiKey)
            finish(provider: .deepseek, email: email)
        } catch {
            errorText = "\(error)"
            model.flash("Could not save key", icon: "xmark", color: .red)
        }
    }

    private func finishClaude() {
        busy = true; errorText = nil
        let e = email
        Task {
            do {
                try await login.loginClaude(email: e, pastedCode: claudePaste,
                                            verifier: verifier, expectedState: state)
                busy = false
                finish(provider: .claude, email: e)
            } catch {
                busy = false
                errorText = "\(error)"
                model.flash("Sign-in failed", icon: "xmark", color: .red)
            }
        }
    }

    private func finish(provider: ProviderID, email addedEmail: String) {
        model.addAccount(Account(provider: provider, email: addedEmail))
        model.flash("Connected \(addedEmail)", icon: "checkmark", color: .green)
        reset()
        model.windowMode = .settings
    }

    private func reset() {
        cancelLoopback()
        step = .pick; email = ""; apiKey = ""; claudePaste = ""
        verifier = PKCE.verifier(); state = PKCE.state(); errorText = nil; busy = false
    }
    private func back() { cancelLoopback(); step = .pick }
    private func reopen() {
        if prov == .claude {
            NSWorkspace.shared.open(login.claudeAuthorizeURL(verifier: verifier, state: state))
        } else {
            handleContinue(prov, email)   // restarts the loopback listener
        }
    }
    private func loopbackPort(_ p: ProviderID) -> Int { p == .codex ? 1455 : 8126 }

    // MARK: DeepSeek key step

    private var deepseekKeyPanel: some View {
        let t = Tokens(scheme)
        return VStack(spacing: 0) {
            FlowHeader(title: "DeepSeek API key", onBack: back)
            Rectangle().fill(t.hair).frame(height: 0.5)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    ProviderChip(provider: .deepseek, size: 22)
                    Text(email).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(t.text2)
                    Spacer(minLength: 0)
                }
                .padding(.init(top: 12, leading: 14, bottom: 6, trailing: 14))

                FieldLabel("API KEY")
                FieldBox {
                    SecureField("sk-…", text: $apiKey)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(t.text)
                        .accessibilityIdentifier("apiKeyField")
                }
                if let errorText { ErrorLine(errorText) }
                Button(action: finishDeepSeek) {
                    Text("Save").frame(maxWidth: .infinity)
                }
                .buttonStyle(PrimaryFlowButton(enabled: !apiKey.isEmpty))
                .disabled(apiKey.isEmpty)
                .accessibilityIdentifier("saveButton")
                .padding(.init(top: 10, leading: 14, bottom: 15, trailing: 14))
            }
        }
    }

    // MARK: Claude paste step

    private var claudePastePanel: some View {
        let t = Tokens(scheme)
        return VStack(spacing: 0) {
            FlowHeader(title: "Finish Claude sign-in", onBack: back)
            Rectangle().fill(t.hair).frame(height: 0.5)
            VStack(spacing: 14) {
                ProviderChip(provider: .claude, size: 40, radius: 11).padding(.top, 22)
                Text("Paste the code from your browser")
                    .font(.system(size: 13.5, weight: .bold)).tracking(-0.2).foregroundStyle(t.text)
                Text("After approving in the browser, copy the code shown and paste it below.")
                    .font(.system(size: 11.5)).foregroundStyle(t.text2)
                    .multilineTextAlignment(.center).frame(maxWidth: 260)
                FieldBox {
                    TextField("code#state", text: $claudePaste)
                        .textFieldStyle(.plain)
                        .font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(t.text)
                        .accessibilityIdentifier("claudeCodeField")
                }
                .padding(.horizontal, 14)
                if let errorText { ErrorLine(errorText) }
            }
            HStack(spacing: 8) {
                Button(action: back) { Text("Cancel").frame(maxWidth: .infinity) }
                    .buttonStyle(SecondaryFlowButton())
                Button(action: finishClaude) {
                    if busy { ProgressView().controlSize(.small) }
                    else { Text("Finish").frame(maxWidth: .infinity) }
                }
                .buttonStyle(PrimaryFlowButton(enabled: !claudePaste.isEmpty && !busy))
                .disabled(claudePaste.isEmpty || busy)
                .accessibilityIdentifier("saveButton")
            }
            .padding(.init(top: 16, leading: 14, bottom: 14, trailing: 14))
        }
    }
}

// MARK: - Small shared flow chrome

private struct FlowHeader: View {
    let title: String
    let onBack: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false
    var body: some View {
        let t = Tokens(scheme)
        HStack(spacing: 9) {
            Image(systemName: "chevron.left")
                .font(.system(size: 16))
                .foregroundStyle(hovering ? t.text : t.text2)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(hovering ? t.cardHi : .clear))
                .contentShape(Rectangle())
                .onTapGesture(perform: onBack)
                .onHover { hovering = $0 }
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(t.text)
            Spacer(minLength: 0)
        }
        .padding(.init(top: 10, leading: 12, bottom: 10, trailing: 12))
    }
}

private struct FieldLabel: View {
    let text: String
    init(_ text: String) { self.text = text }
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .bold)).tracking(0.6)
            .foregroundStyle(Tokens(scheme).text3)
            .padding(.init(top: 12, leading: 14, bottom: 8, trailing: 14))
    }
}

private struct FieldBox<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = Tokens(scheme)
        content
            .padding(.init(top: 9, leading: 11, bottom: 9, trailing: 11))
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(t.field))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(t.hairOut, lineWidth: 0.5))
            .padding(.horizontal, 14)
    }
}

private struct ErrorLine: View {
    let text: String
    init(_ text: String) { self.text = text }
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text(text).font(.system(size: 10.5)).foregroundStyle(Tokens(scheme).red)
            .lineLimit(2).padding(.init(top: 8, leading: 14, bottom: 0, trailing: 14))
    }
}

private struct PrimaryFlowButton: ButtonStyle {
    var enabled: Bool = true
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        let t = Tokens(scheme)
        configuration.label
            .font(.system(size: 12.5, weight: .medium)).foregroundStyle(.white)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(t.accent))
            .opacity(enabled ? (configuration.isPressed ? 0.9 : 1) : 0.5)
    }
}

private struct SecondaryFlowButton: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        let t = Tokens(scheme)
        configuration.label
            .font(.system(size: 12.5, weight: .medium)).foregroundStyle(t.text)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(t.cardHi))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(t.hairOut, lineWidth: 0.5))
            .opacity(configuration.isPressed ? 0.9 : 1)
    }
}

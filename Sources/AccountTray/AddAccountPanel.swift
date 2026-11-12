import SwiftUI
import AccountTrayCore

// Add-account flow: provider/email entry (AddView) → OAuth waiting state (OAuthView),
// recreated from the claude.ai/design Compact tray prototype. Pure presentation:
// inputs + closures, only local @State for the editable fields and the spinner angle.

// MARK: - Add account

struct AddAccountPanel: View {
    var onBack: () -> Void = {}
    var onContinue: (ProviderID, String) -> Void = { _, _ in }
    /// The accounts already configured, whose addresses the email field offers as suggestions.
    /// Accounts rather than a ready-made `[String]`: which addresses to hide depends on the provider
    /// picked, and that selection is this panel's own state.
    var existingAccounts: [Account] = []
    /// Provider to start on instead of Claude — set by an `accounttray://add?provider=` link.
    var preset: StatusModel.AddPreset? = nil
    /// Called once `preset` is applied, so the owner can clear it.
    var onPresetApplied: () -> Void = {}

    @State private var provider: ProviderID = .claude
    @State private var email: String = ""
    @State private var selectionRequest = UUID()
    @Environment(\.colorScheme) private var scheme

    private let order: [ProviderID] = ProviderInfo.displayOrder

    var body: some View {
        let t = Tokens(scheme)
        // An API-key provider's "email" is just a label — nothing signs in as it — so it only needs
        // to be non-empty. Keyed off the capability, not off a provider list that would go stale.
        let usesBrowser = ProviderCapability.of(provider).supportsOAuth
        let identifier = email.trimmingCharacters(in: .whitespacesAndNewlines)
        let emailParts = identifier.split(separator: "@", omittingEmptySubsequences: false)
        let ready = usesBrowser
            ? emailParts.count == 2 && emailParts.allSatisfy { !$0.isEmpty }
            : !identifier.isEmpty

        VStack(spacing: 0) {
            // Header (padding 10px 12px, gap 9)
            HStack(spacing: 9) {
                BackButton(action: onBack)
                Text("Add account")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(t.text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Rectangle().fill(t.hair).frame(height: 0.5)

            // PROVIDER section. The list scrolls inside a fixed height: the window this panel
            // lives in is deliberately non-resizable (see AppDelegate.openSettings), so a provider
            // list that grows with every new provider would push the email field and the Continue
            // button off the bottom instead of making the window taller.
            VStack(alignment: .leading, spacing: 9) {
                SecLabel("PROVIDER")
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(order, id: \.self) { p in
                                providerOption(p, selected: p == provider, t: t).id(p)
                            }
                        }
                        .padding(.vertical, 1)
                    }
                    .onAppear { proxy.scrollTo(provider, anchor: .center) }
                    .onChange(of: selectionRequest) { _ in proxy.scrollTo(provider, anchor: .center) }
                }
                .frame(maxHeight: 196)
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 6)

            // The destination stays visible even when its card scrolls out of view.
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    SecLabel(usesBrowser ? "EMAIL" : "LABEL")
                    Spacer(minLength: 8)
                    Text(ProviderInfo.of(provider).name)
                        .font(.system(size: 10.5, weight: .medium)).foregroundStyle(t.text2)
                        .accessibilityIdentifier("selectedProviderName")
                }
                HStack(spacing: 8) {
                    emailField(usesBrowser ? "you@example.com" : "label (e.g. work)", t: t)
                }
                .padding(.horizontal, 11)
                .padding(.vertical, 9)
                .background(t.field)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(t.hairOut, lineWidth: 0.5))
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 6)

            // Footer (padding 10px 14px 15px)
            Button(action: { if ready { onContinue(provider, identifier) } }) {
                HStack(spacing: 7) {
                    Text(usesBrowser ? "Continue with browser" : "Continue")
                        .font(.system(size: 12.5, weight: .medium))
                    Image(systemName: usesBrowser ? "arrow.up.right" : "chevron.right")
                        .font(.system(size: 13))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity)
                .padding(10)
                .background(t.accent)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(!ready)
            .opacity(ready ? 1 : 0.5)
            .accessibilityIdentifier("continueButton")
            .padding(.horizontal, 14)
            .padding(.top, 10)
            .padding(.bottom, 15)
        }
        .frame(width: Tray.popWidth)
        // onChange too: a second link while the panel is already up does not re-run onAppear.
        .onAppear { apply(preset) }
        .onChange(of: preset) { apply($0) }
    }

    private func apply(_ p: StatusModel.AddPreset?) {
        guard let p else { return }
        provider = p.provider
        selectionRequest = UUID()
        onPresetApplied()
    }

    /// The email field, with the addresses of existing accounts offered as completions on macOS 15+.
    /// `textInputSuggestions` does not exist earlier, and the package still targets macOS 13, so
    /// below 15 it is the plain field it always was.
    @ViewBuilder
    private func emailField(_ placeholder: String, t: Tokens) -> some View {
        let field = TextField(placeholder, text: $email)
            .textFieldStyle(.plain)
            .font(.system(size: 12.5, design: .monospaced))
            .foregroundStyle(t.text)
            .accessibilityLabel(ProviderCapability.of(provider).supportsOAuth ? "Email" : "Label")
            .accessibilityIdentifier("emailField")
        if #available(macOS 15, *) {
            let suggestions = Self.emailSuggestions(existing: existingAccounts, provider: provider, typed: email)
            field.textInputSuggestions {
                ForEach(suggestions, id: \.self) { address in
                    Text(address).textInputCompletion(address)
                }
            }
        } else {
            field
        }
    }

    /// Addresses to offer for `provider`, given what has been `typed` so far.
    ///
    /// - Distinct, case-insensitively; the first spelling in the config wins and config order is kept.
    /// - Prefix-filtered, case-insensitively. Nothing typed offers them all; an exact match is
    ///   dropped, as there is nothing left to complete.
    /// - Addresses `provider` already has are hidden: `StatusModel.addAccount` upserts by pool key,
    ///   so picking one would re-authenticate that account rather than add another.
    /// - Only values containing "@". An API-key account's "email" is a free-form label ("work"),
    ///   which is no address to sign in with, and an API-key provider is offered addresses only.
    static func emailSuggestions(existing: [Account], provider: ProviderID, typed: String) -> [String] {
        func normalized(_ s: String) -> String {
            s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        let taken = Set(existing.filter { $0.provider == provider }.map { normalized($0.email) })
        let prefix = normalized(typed)
        var seen: Set<String> = []
        var out: [String] = []
        for account in existing {
            let address = account.email.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = address.lowercased()
            guard address.contains("@"), !taken.contains(key), key.hasPrefix(prefix), key != prefix,
                  seen.insert(key).inserted else { continue }
            out.append(address)
        }
        return out
    }

    @ViewBuilder
    private func providerOption(_ p: ProviderID, selected: Bool, t: Tokens) -> some View {
        Button(action: { withAnimation(.easeOut(duration: 0.15)) { provider = p } }) {
            HStack(spacing: 10) {
                ProviderChip(provider: p, size: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(ProviderInfo.of(p).name)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(t.text)
                }
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(t.accent)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(selected ? t.accentSoft : t.card)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? t.accent : t.hair, lineWidth: selected ? 1.25 : 0.5))
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.15), value: selected)
        .accessibilityIdentifier("providerCard-\(p.rawValue)")
    }
}

// MARK: - OAuth waiting

struct OAuthWaitingPanel: View {
    let provider: ProviderID
    let email: String
    var port: Int = 8126
    var onCancel: () -> Void = {}
    var onReopen: () -> Void = {}

    @Environment(\.colorScheme) private var scheme
    @State private var angle: Double = 0

    // Pre-typed as `Text` so the 5-segment concatenation doesn't blow up type inference.
    private func bodyText(_ t: Tokens) -> Text {
        Text("Finish signing in to ").foregroundColor(t.text2)
        + Text(ProviderInfo.of(provider).name).foregroundColor(t.text)
        + Text(" as ").foregroundColor(t.text2)
        + Text(email).foregroundColor(t.text)
        + Text(". We'll capture the token and store it in your macOS Keychain.").foregroundColor(t.text2)
    }

    var body: some View {
        let t = Tokens(scheme)

        VStack(spacing: 0) {
            // Header (padding 10px 12px)
            HStack(spacing: 9) {
                Text("Add account")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(t.text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Rectangle().fill(t.hair).frame(height: 0.5)

            // Body (padding 26px 22px 22px)
            VStack(spacing: 0) {
                ZStack {
                    Circle()
                        .stroke(t.track, lineWidth: 2.5)
                    Circle()
                        .trim(from: 0, to: 0.85)
                        .stroke(t.accent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(angle))
                    ProviderChip(provider: provider, size: 40, radius: 11)
                }
                .frame(width: 64, height: 64)
                .padding(.bottom, 18)

                Text("Waiting for browser…")
                    .font(.system(size: 14.5, weight: .bold))
                    .tracking(-0.2)
                    .foregroundStyle(t.text)

                bodyText(t)
                    .font(.system(size: 12))
                    .lineSpacing(3)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 252)
                    .padding(.top, 7)

                HStack(spacing: 7) {
                    Image(systemName: "lock.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(t.text3)
                    (Text("listening on ").foregroundColor(t.text3)
                     + Text("localhost:\(port)").foregroundColor(t.text2))
                }
                .font(.system(size: 10.5, design: .monospaced))
                .padding(.top, 16)
            }
            .padding(.horizontal, 22)
            .padding(.top, 26)
            .padding(.bottom, 22)

            Rectangle().fill(t.hair).frame(height: 0.5)

            // Footer (padding 11px 14px 14px, gap 8)
            HStack(spacing: 8) {
                Button(action: onCancel) {
                    Text("Cancel")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(t.text)
                        .frame(maxWidth: .infinity)
                        .padding(8)
                        .background(t.cardHi)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(t.hairOut, lineWidth: 0.5))
                }
                .buttonStyle(.plain)

                Button(action: onReopen) {
                    Text("Reopen browser")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(8)
                        .background(t.accent)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 14)
            .padding(.top, 11)
            .padding(.bottom, 14)
        }
        .frame(width: Tray.popWidth)
        .onAppear {
            withAnimation(.linear(duration: 0.85).repeatForever(autoreverses: false)) {
                angle = 360
            }
        }
    }
}

// MARK: - Local primitives

private struct BackButton: View {
    var action: () -> Void
    @State private var hover = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = Tokens(scheme)
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(.system(size: 16))
                .foregroundStyle(t.text2)
                .frame(width: 22, height: 22)
                .background(hover ? t.cardHi : .clear)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .accessibilityLabel("Back")
        .accessibilityIdentifier("addBackButton")
    }
}

private struct SecLabel: View {
    let text: String
    @Environment(\.colorScheme) private var scheme
    init(_ text: String) { self.text = text }
    var body: some View {
        let t = Tokens(scheme)
        Text(text)
            .font(.system(size: 10.5, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(t.text3)
    }
}

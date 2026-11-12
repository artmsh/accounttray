import SwiftUI
import AppKit
import AccountTrayCore

// The Compact tray quota-manager popover (prototype `ListView` + the popover shell).
// Provider-grouped account rows with inline 5h/1w meters, tap-to-expand detail, a switch-confirm
// overlay, and a bottom toast. The `+`/gear toolbar opens the real Window (the OAuth browser
// handoff dismisses a menu-bar popover, so add/settings live in a window).

private let ORDER: [ProviderID] = ProviderInfo.displayOrder

/// Resizes the hosting window to a target size.
/// Uses `viewDidMoveToWindow` to catch the first moment `self.window` is non-nil,
/// then also fires on every SwiftUI update so height changes from PreferenceKey take effect.
/// Pins contentMin/MaxSize to prevent NSHostingView auto-layout from fighting back.
private class TrayResizer: NSView {
    var targetSize: CGSize = .zero {
        didSet { guard targetSize != oldValue else { return }; applySize() }
    }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        applySize()
    }
    private func applySize() {
        guard targetSize.height > 0, let window else {
            PopoverSizeLog.log("TrayResizer.applySize skipped target=\(PopoverSizeLog.fmt(targetSize)) "
                               + "window=\(window == nil ? "nil" : "present")")
            return
        }
        window.contentMinSize = targetSize
        window.contentMaxSize = targetSize
        window.setContentSize(targetSize)
        // Both sides of the transport, per the diagnosis technique on the "PreferenceKey does not
        // escape a ScrollView" wiki page. #23 measured the popover at 250x258 against a floor of
        // 362x303.5, and only the asked-for/achieved pair distinguishes "this driver never ran
        // against the popover's window" from "it ran and NSPopover overrode it afterwards".
        PopoverSizeLog.log("TrayResizer.applySize target=\(PopoverSizeLog.fmt(targetSize)) "
                           + "contentLayoutRect=\(PopoverSizeLog.fmt(window.contentLayoutRect.size)) "
                           + "frame=\(PopoverSizeLog.fmt(window.frame.size))")
    }
}

private struct WindowHeightSetter: NSViewRepresentable {
    var width: CGFloat
    var height: CGFloat
    func makeNSView(context: Context) -> TrayResizer { TrayResizer() }
    func updateNSView(_ v: TrayResizer, context: Context) {
        v.targetSize = CGSize(width: width, height: height)
    }
}

struct MenuView: View {
    @ObservedObject var model: StatusModel
    var onOpenPanel: (StatusModel.WindowMode) -> Void = { _ in }
    /// Opens the add panel on this provider, for a row whose grant only a new sign-in can fix.
    var onSignInAgain: (ProviderID) -> Void = { _ in }
    var onOpenStats: () -> Void = {}
    /// Reports the size this view just laid itself out at, so `NSPopover` can be given a size of
    /// its own (see `AppDelegate.setupStatusItem`). A plain closure, not a notification or a
    /// shared singleton: the popover is the only listener, and a broadcast channel would be a
    /// second, untraceable driver over the same frame — which is how every earlier recurrence of
    /// this bug family started (2ddf93b, fd1a73f).
    var onContentSize: (CGSize) -> Void = { _ in }
    @Environment(\.colorScheme) private var scheme
    @State private var groupsH: CGFloat = Tray.popInitialListHeight

    /// top(9) + button(25) + bottom(9) + divider(0.5). On the type rather than a file-scope
    /// `private let`, so the size guard in `AppDelegateCrashTests` can assert against the same
    /// number the view lays out with instead of a copy of it.
    static let headerHeight: CGFloat = 43.5

    /// The single place the popover's size is computed. `body` frames itself with it, `TrayResizer`
    /// drives the hosting window with it, and `AppDelegate` seeds `NSPopover.contentSize` with it.
    /// #23 was the popover rendering 250x258 because nothing had ever handed `NSPopover` a size at
    /// all; a second copy of this arithmetic in `AppDelegate` would only hide the next drift.
    @MainActor
    static func contentSize(forGroupsHeight groupsH: CGFloat = Tray.popInitialListHeight,
                            screen: NSScreen? = NSScreen.main) -> CGSize {
        // Cap against the screen height (minus room for the menu bar + a bottom margin) rather than
        // a fixed constant, so more provider rows keep growing the popover instead of scrolling.
        let screenCap = (screen?.visibleFrame.height ?? 900) - headerHeight - 80
        let scrollH = min(max(groupsH, Tray.popMinListHeight), screenCap)
        return CGSize(width: Tray.popWidth, height: headerHeight + scrollH)
    }

    var body: some View {
        let t = Tokens(scheme)
        let size = Self.contentSize(forGroupsHeight: groupsH)
        let scrollH = size.height - Self.headerHeight
        ZStack {
            VStack(spacing: 0) {
                header(t)
                Rectangle().fill(t.hair).frame(height: 0.5)
                ScrollView { groups(t) }
                    .frame(height: scrollH)
            }
            .frame(width: Tray.popWidth)
            .background(t.bg)
            .background(.ultraThinMaterial)

            if let target = model.confirmTarget {
                SwitchConfirmOverlay(
                    target: target,
                    onCancel: { model.cancelSwitch() },
                    onConfirm: { model.confirmSwitch() })
            } else if let target = model.signOutTarget {
                SignOutConfirmOverlay(
                    target: target,
                    onCancel: { model.cancelSignOut() },
                    onConfirm: { model.confirmSignOut() })
            }
        }
        .frame(width: size.width, height: size.height)
        .fixedSize(horizontal: false, vertical: true)
        .overlay(alignment: .bottom) {
            if let toast = model.toast {
                TrayToast(message: toast.message, systemIcon: toast.icon, color: toast.color)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                    .id(toast.id)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.8), value: model.toast)
        .animation(.easeOut(duration: 0.16), value: model.confirmTarget)
        .animation(.easeOut(duration: 0.16), value: model.signOutTarget)
        .background(WindowHeightSetter(width: size.width, height: size.height))
        // Reported from onAppear/onChange rather than from WindowHeightSetter.updateNSView:
        // updateNSView runs inside the view hierarchy's update pass, and resizing an NSPopover
        // from there is a resize driven from within a layout pass — the shape of the recursion
        // that crashed in 2ddf93b. These fire between passes instead.
        .onAppear { report(size) }
        .onChange(of: size) { s in report(s) }
    }

    private func report(_ size: CGSize) {
        PopoverSizeLog.log("MenuView computed \(PopoverSizeLog.fmt(size)) "
                           + "groupsH=\(String(format: "%.1f", groupsH))")
        onContentSize(size)
    }

    // MARK: header / toolbar (prototype ListView ~165-173)

    private func header(_ t: Tokens) -> some View {
        HStack(spacing: 8) {
            GaugeGlyph(size: 16, stroke: 1.7).foregroundStyle(t.text)
            Text("Quota")
                .font(.system(size: 13, weight: .heavy))
                .foregroundStyle(t.text)
                .tracking(-0.2)
            Spacer(minLength: 8)
            HStack(spacing: 1) {
                TBtn(icon: "arrow.clockwise", help: "Refresh") { model.refreshAndToast() }
                    .disabled(!model.canEditConfig)
                TBtn(icon: "chart.bar", help: "Usage stats") { onOpenStats() }
                TBtn(icon: "plus", help: "Add account") { openPanel(.add) }
                    .disabled(!model.canEditConfig)
                TBtn(icon: "gearshape", help: "Settings") { openPanel(.settings) }
                TBtn(icon: "power", help: "Quit") { NSApplication.shared.terminate(nil) }
            }
        }
        .padding(.init(top: 9, leading: 14, bottom: 9, trailing: 10))
    }

    // MARK: provider groups

    private func groups(_ t: Tokens) -> some View {
        VStack(spacing: 0) {
            let present = ORDER.filter { !model.accounts(for: $0).isEmpty }
            if model.configLoadError != nil {
                VStack(spacing: 10) {
                    Label("Couldn’t load accounts", systemImage: "exclamationmark.triangle")
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(t.amber)
                    Text("Open Settings to repair and reload the configuration.")
                        .font(.system(size: 11)).foregroundStyle(t.text2)
                        .multilineTextAlignment(.center)
                    Button("Settings") { openPanel(.settings) }
                        .buttonStyle(.plain).foregroundStyle(t.accent)
                }
                .padding(24)
            } else if present.isEmpty {
                emptyState(t)
            } else {
                ForEach(Array(present.enumerated()), id: \.element) { gi, g in
                    groupHeader(t, g)
                    let accs = model.accounts(for: g)
                    ForEach(Array(accs.enumerated()), id: \.element) { i, a in
                        CompactAccountRow(
                            account: a,
                            vm: RowVM(account: a, result: model.reports[a]),
                            isActive: model.isActive(a),
                            canSwitch: model.canSwitch(a),
                            isLast: i == accs.count - 1,
                            expanded: model.isExpanded(a),
                            onToggle: { model.toggleExpand(a) },
                            onUse: { model.requestSwitch(a) },
                            onManage: { openManage(a.provider) },
                            onSignOut: { model.requestSignOut(a) },
                            onSignInAgain: { onSignInAgain(a.provider) })
                    }
                    if gi < present.count - 1 {
                        Rectangle().fill(t.hair).frame(height: 0.5).padding(.vertical, 4)
                    }
                }
            }
            Color.clear.frame(height: 6)
        }
        // The measured height is pushed straight into `groupsH`: a PreferenceKey does not survive
        // the trip out of the ScrollView here (the GeometryReader measures the real content height,
        // but `onPreferenceChange` only ever saw 0), which pinned the popover at its seed height.
        .background(GeometryReader { g in
            Color.clear
                .onAppear { setGroupsHeight(g.size.height) }
                .onChange(of: g.size.height) { h in setGroupsHeight(h) }
        })
    }

    private func setGroupsHeight(_ h: CGFloat) {
        guard h > 0, abs(h - groupsH) > 0.5 else { return }
        DispatchQueue.main.async { groupsH = h }
    }

    private func groupHeader(_ t: Tokens, _ g: ProviderID) -> some View {
        HStack(spacing: 6) {
            ProviderChip(provider: g, size: 16, radius: 4.5)
            Text(ProviderInfo.of(g).name)
                .font(.system(size: 11, weight: .bold))
                .tracking(0.1)
                .foregroundStyle(t.text2)
            Spacer(minLength: 0)
        }
        .padding(.init(top: 10, leading: 12, bottom: 4, trailing: 12))
    }

    private func emptyState(_ t: Tokens) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "person.crop.circle.badge.plus")
                .font(.system(size: 30))
                .foregroundStyle(t.text3)
            VStack(spacing: 4) {
                Text("No accounts yet")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(t.text2)
                Text("Tap ＋ above to connect a provider.")
                    .font(.system(size: 11))
                    .foregroundStyle(t.text3)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 40)
    }

    // MARK: actions

    private func openPanel(_ mode: StatusModel.WindowMode) {
        onOpenPanel(mode)
    }

    /// Where "Manage plan" goes: the page the row is reporting on, never the account root. Static
    /// and exhaustive so a newly added provider cannot quietly ship without one.
    static func manageURL(_ provider: ProviderID) -> URL? {
        switch provider {
        case .claude:   return URL(string: "https://claude.ai/settings/usage")
        case .codex:    return URL(string: "https://platform.openai.com/usage")
        // Antigravity publishes no web usage page — its quota is read in the CLI (`/usage`) — and
        // AI Studio's usage page reports Gemini API keys, not this plan quota. So the plan itself.
        case .gemini:   return URL(string: "https://one.google.com/about/google-ai-plans/")
        case .deepseek: return URL(string: "https://platform.deepseek.com/usage")
        case .anthropicAPI: return URL(string: "https://console.anthropic.com/settings/usage")
        case .openaiAPI: return URL(string: "https://platform.openai.com/usage")
        case .openrouter: return URL(string: "https://openrouter.ai/credits")
        // The AI Gateway tab, whose top of page is the credit balance and recent spend this row
        // shows. It is team-scoped and the team slug is not something the app knows, so this is
        // Vercel's own `/d?to=` resolver, taken verbatim from the docs page that documents the
        // reading (docs/ai-gateway/observability-and-spend/usage, "In the dashboard"): the `[team]`
        // and `~` segments are placeholders Vercel fills in for whoever is signed in.
        case .vercelAIGateway:
            return URL(string: "https://vercel.com/d?to=%2F%5Bteam%5D%2F%7E%2Fai-gateway&title=Go+to+AI+Gateway")
        }
    }

    private func openManage(_ provider: ProviderID) {
        if let url = Self.manageURL(provider) { NSWorkspace.shared.open(url) }
    }
}

// MARK: - Toolbar button (.tbtn)

private struct TBtn: View {
    let icon: String
    let help: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        let t = Tokens(scheme)
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(hovering ? t.text : t.text2)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(hovering ? t.card : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(ToolbarPressStyle())
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
        .accessibilityIdentifier("toolbar-\(icon)")
    }
}

private struct ToolbarPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

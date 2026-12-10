import SwiftUI
import AccountTrayCore

// Switch-confirm overlay, toast pill, and the app-icon badge for the "Compact" tray.
// Recreates the prototype's ConfirmAlert / toast / AppIcon, system-adaptive via Tokens(scheme).

// MARK: - App icon badge (prototype AppIcon ~26-34)

/// Gradient rounded square + white gauge glyph. Used in the switch-confirm card.
struct AppIconBadge: View {
    var size: CGFloat = 52

    var body: some View {
        let r = size * 0.26
        RoundedRectangle(cornerRadius: r, style: .continuous)
            .fill(
                // linear-gradient(158deg, #3B82F6 0%, #6D5BD8 100%):
                // 158° ≈ pointing down-and-slightly-left → start top-ish, end bottom-left-ish.
                LinearGradient(
                    colors: [Color(hex: 0x3B82F6), Color(hex: 0x6D5BD8)],
                    startPoint: UnitPoint(x: 0.69, y: 0.07),
                    endPoint: UnitPoint(x: 0.31, y: 0.93))
            )
            .overlay(alignment: .top) {
                // inset 0 1px 0 rgba(255,255,255,0.4) — full-inner-width 1px line flush at the top.
                Rectangle()
                    .fill(Color.white.opacity(0.4))
                    .frame(height: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: r, style: .continuous))
            .overlay(GaugeGlyph(size: size * 0.5, stroke: 1.5).foregroundStyle(.white))
            .frame(width: size, height: size)
            .shadow(color: Color(rgba: 20, 30, 80, 0.4), radius: 8, x: 0, y: 6)
    }
}

// MARK: - Confirm overlays (prototype ConfirmAlert ~274-296)

/// Full-bounds scrim + centered alert card. Place as `.overlay` over the popover content.
///
/// The card's measurements are the prototype's and are shared by every confirmation the popover
/// raises; only the badge, the words and the confirm button's tint differ. A native alert is not an
/// option here — the popover is `.transient`, so anything that takes key window away closes it.
private struct ConfirmCard<Badge: View>: View {
    let title: String
    let message: String
    let confirmLabel: String
    let confirmTint: Color
    let actionIdentifier: String
    @ViewBuilder var badge: () -> Badge
    var onCancel: () -> Void = {}
    var onConfirm: () -> Void = {}

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let t = Tokens(scheme)

        ZStack {
            // .alert-scrim — covers the whole popover, dismisses on tap.
            Color(rgba: 8, 8, 12, 0.42)
                .ignoresSafeArea()
                .contentShape(Rectangle())
                .onTapGesture { onCancel() }

            // .alert — width 264, radius 15, padding 20/20/16.
            VStack(spacing: 0) {
                badge()
                    .padding(.bottom, 13)

                // Title 14pt .bold tracking -0.2 line ~1.3.
                Text(title)
                    .font(.system(size: 14, weight: .bold))
                    .tracking(-0.2)
                    .lineSpacing(14 * 0.3)
                    .foregroundStyle(t.text)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                // Body 11.5pt t.text2 marginTop 8 line 1.45.
                Text(message)
                    .font(.system(size: 11.5))
                    .lineSpacing(11.5 * 0.45)
                    .foregroundStyle(t.text2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)

                // Buttons row — gap 8, marginTop 17.
                HStack(spacing: 8) {
                    Button(action: onCancel) {
                        Text("Cancel")
                            .font(.system(size: 12.5, weight: .medium))
                            .tracking(-0.1)
                            .foregroundStyle(t.text)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(t.cardHi))
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder(t.hairOut, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("\(actionIdentifier).cancel")

                    Button(action: onConfirm) {
                        Text(confirmLabel)
                            .font(.system(size: 12.5, weight: .medium))
                            .tracking(-0.1)
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(confirmTint))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("\(actionIdentifier).confirm")
                }
                .padding(.top, 17)
            }
            .padding(EdgeInsets(top: 20, leading: 20, bottom: 16, trailing: 20))
            .frame(width: 264)
            .background(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .fill(t.confirmation))
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(t.hairOut, lineWidth: 0.5))
            .shadow(color: Color.black.opacity(0.55), radius: 35, x: 0, y: 24)
            // Taps inside the card must not dismiss.
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            .onTapGesture {}
        }
    }
}

/// App icon with the target provider's chip overlapping its bottom-right corner.
private struct ConfirmBadge: View {
    let provider: ProviderID
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let t = Tokens(scheme)
        AppIconBadge(size: 52)
            .overlay(alignment: .bottomTrailing) {
                ProviderChip(provider: provider, size: 24, radius: 7)
                    .background(
                        // 2.5px ring of t.bg around the chip.
                        RoundedRectangle(cornerRadius: 7 + 2.5, style: .continuous)
                            .fill(t.bg)
                            .frame(width: 24 + 5, height: 24 + 5))
                    .offset(x: 5, y: 5)
            }
    }
}

struct SwitchConfirmOverlay: View {
    let target: Account
    var onCancel: () -> Void = {}
    var onConfirm: () -> Void = {}

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let info = ProviderInfo.of(target.provider)
        ConfirmCard(
            title: "Switch \(info.name) to \(target.email)?",
            message: "The live credentials \(info.name) uses will be swapped now. A running session keeps its current limit until it next refreshes.",
            confirmLabel: "Switch",
            confirmTint: Tokens(scheme).accent,
            actionIdentifier: "switchAccount",
            badge: { ConfirmBadge(provider: target.provider) },
            onCancel: onCancel,
            onConfirm: onConfirm)
    }
}

/// Sign-out deletes the stored credential, so it asks first — and its confirm button is red, not
/// accent, because unlike a switch there is nothing in the app that undoes it.
struct SignOutConfirmOverlay: View {
    let target: Account
    var onCancel: () -> Void = {}
    var onConfirm: () -> Void = {}

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let info = ProviderInfo.of(target.provider)
        let capability = ProviderCapability.of(target.provider)
        ConfirmCard(
            title: "Sign out of \(target.email)?",
            message: capability.supportsOAuth
                ? "AccountTray deletes its copy of the \(info.name) credential. \(info.name)'s own login is left alone; adding the account back means signing in again."
                : "AccountTray deletes its stored \(info.name) API key. Adding the account back means pasting the key again.",
            confirmLabel: "Sign out",
            confirmTint: Tokens(scheme).red,
            actionIdentifier: "signOut",
            badge: { ConfirmBadge(provider: target.provider) },
            onCancel: onCancel,
            onConfirm: onConfirm)
    }
}

// MARK: - Toast pill (prototype toast ~101-105, 392-397)

/// Fixed dark chip regardless of scheme; parent pins it near bottom-center of the popover.
struct TrayToast: View {
    let message: String
    var systemIcon: String = "checkmark"
    var color: Color = .green

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemIcon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(color)
            Text(message)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.white)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .fixedSize(horizontal: true, vertical: false)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(rgba: 22, 22, 26, 0.95)))
        .overlay(
            // inset hairline border
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
        .shadow(color: Color.black.opacity(0.45), radius: 18, x: 0, y: 10)
    }
}

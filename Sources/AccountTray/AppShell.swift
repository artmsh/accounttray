import SwiftUI
import AppKit
import AccountTrayCore

// Shell views shared by the production app AND the XCUITest host. Kept out of AccountTrayApp.swift
// because the host target excludes that file (it carries the production @main) but still needs
// WindowPanel to drive the settings ↔ add-account flow.

/// Menu-bar readout: a gauge + the active Claude account's "% · countdown", recolored
/// green→amber→red as the 5-hour window depletes (prototype menu-bar glance).
struct MenuBarLabel: View {
    @ObservedObject var model: StatusModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 5) {
            GaugeGlyph(size: 14, stroke: 1.6, color: .primary)
            if let g = model.glance {
                Text(g.text)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(glanceColor(g.remaining))
            }
        }
    }

    private func glanceColor(_ rem: Double) -> Color {
        if scheme == .light {
            if rem < 0.15 { return Color(hex: 0xC0392B) }
            if rem < 0.35 { return Color(hex: 0xB9770E) }
            return Color(hex: 0x1B9E54)
        } else {
            if rem < 0.15 { return Color(hex: 0xFF6961) }
            if rem < 0.35 { return Color(hex: 0xFFB340) }
            return Color(hex: 0x34D17A)
        }
    }
}

/// Routes the real Window between settings and the add-account flow, and owns the
/// menu-bar-app activation policy (restored to .accessory when the window closes).
struct WindowPanel: View {
    @ObservedObject var model: StatusModel
    var body: some View {
        Group {
            switch model.windowMode {
            case .settings: SettingsView(model: model)
            case .add:      AddAccountFlow(model: model)
            }
        }
        .onDisappear { NSApp.setActivationPolicy(.accessory) }
    }
}

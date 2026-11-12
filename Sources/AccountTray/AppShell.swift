import SwiftUI
import AppKit
import AccountTrayCore

// Shell views shared by the production app AND the XCUITest host. Kept out of AccountTrayApp.swift
// because the host target excludes that file (it carries the production @main) but still needs
// WindowPanel to drive the settings ↔ add-account flow.

/// Routes the real Window between settings and the add-account flow, and owns the
/// menu-bar-app activation policy (restored to .accessory when the window closes).
struct WindowPanel: View {
    @ObservedObject var model: StatusModel
    /// Settings' Done. The owner closes its window through AppKit so `windowWillClose` runs.
    var onDone: () -> Void = {}
    var body: some View {
        Group {
            switch model.canEditConfig ? model.windowMode : .settings {
            case .settings: SettingsView(model: model, onDone: onDone)
            case .add:      AddAccountFlow(model: model)
            }
        }
        .onDisappear { NSApp.setActivationPolicy(.accessory) }
    }
}

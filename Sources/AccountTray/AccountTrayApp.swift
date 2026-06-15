import SwiftUI
import AppKit

@main
struct AccountTrayApp: App {
    @StateObject private var model = StatusModel()
    var body: some Scene {
        MenuBarExtra {
            MenuView(model: model).onAppear { model.start() }
        } label: {
            MenuBarLabel(model: model)
        }
        .menuBarExtraStyle(.window)

        // Settings + add-account live in a real Window, not a sheet on the MenuBarExtra popover.
        // A .window-style popover dismisses on focus loss (e.g. when the OAuth browser opens) and
        // cannot reliably host sheets / keyboard input, so those flows run in their own window.
        Window("AccountTray Settings", id: "settings") {
            WindowPanel(model: model)
        }
        .windowResizability(.contentSize)
    }
}

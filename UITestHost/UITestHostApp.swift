import SwiftUI
import AccountTrayCore

/// A minimal host that presents the real `WindowPanel` (settings ↔ add-account flow) in a normal
/// window so XCUITest can drive the add-account flow end to end. It reuses the production
/// views/model; `AppEnv` (triggered by the `--uitesting` launch arg) routes credentials to an
/// in-memory store and config to a throwaway file, so the test never touches the real Keychain.
@main
struct UITestHostApp: App {
    @StateObject private var model = StatusModel()
    var body: some Scene {
        WindowGroup("AccountTray Settings") {
            WindowPanel(model: model).onAppear { AppEnv.prepareForTestingIfNeeded(); model.start() }
        }
    }
}

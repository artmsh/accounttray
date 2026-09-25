import SwiftUI
import AccountTrayCore

/// A minimal host that presents the real `WindowPanel` (settings ↔ add-account flow) in a normal
/// window so XCUITest can drive the add-account flow end to end. It reuses the production
/// views/model; `AppEnv` (triggered by the `--uitesting` launch arg) routes credentials to an
/// in-memory store and config to a throwaway file, so the test never touches the real Keychain.
@main
struct UITestHostApp: App {
    @StateObject private var model = StatusModel()
    @State private var started = false

    var body: some Scene {
        WindowGroup("AccountTray Settings") {
            // Fail closed: without `--uitesting`, AppEnv would hand this host the real Keychain
            // and the real config file. A test host must never touch those.
            if AppEnv.isUITesting {
                // Done closes through AppKit, as in the app: without an onDone it would do nothing.
                WindowPanel(model: model, onDone: { NSApp.keyWindow?.performClose(nil) }).onAppear {
                    guard !started else { return }   // onAppear can fire again on re-layout
                    started = true
                    AppEnv.prepareForTestingIfNeeded()
                    model.start()
                }
            } else {
                Text("Launch this host with --uitesting.")
                    .padding(40)
            }
        }
    }
}

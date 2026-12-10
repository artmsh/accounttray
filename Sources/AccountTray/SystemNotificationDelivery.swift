import Foundation
import UserNotifications
import AccountTrayCore

final class SystemNotificationDelivery: NotificationDelivery {
    static let shared = SystemNotificationDelivery()
    private init() {}

    /// `UNUserNotificationCenter.current()` requires a real *app* bundle. SPM `swift build`
    /// executables have no bundle at all, and an `xctest` host has a bundle identifier but is
    /// not an app — both raise NSInternalInconsistencyException, so we degrade gracefully.
    private var unavailable: Bool {
        AppEnv.isHermetic || Bundle.main.bundleIdentifier == nil || Bundle.main.bundleURL.pathExtension != "app"
    }

    func authorizationStatus() async -> NotifAuthStatus {
        if unavailable { return .notRequested }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: return .allowed
        case .denied:                                return .denied
        default:                                     return .notRequested
        }
    }

    func requestAuthorization() async -> Bool {
        if unavailable { return false }
        return (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func post(title: String, body: String) async {
        guard !unavailable else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(
            identifier: UUID().uuidString, content: content, trigger: nil)
        do {
            try await UNUserNotificationCenter.current().add(req)
        } catch {
            NSLog("AccountTray notification: \(error)")
        }
    }
}

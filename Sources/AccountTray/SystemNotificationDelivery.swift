import Foundation
import UserNotifications
import AccountTrayCore

final class SystemNotificationDelivery: NotificationDelivery {
    static let shared = SystemNotificationDelivery()
    private init() {}

    /// `UNUserNotificationCenter.current()` requires a bundle context (Info.plist
    /// with CFBundleIdentifier).  SPM `swift build` executables have no bundle,
    /// so we degrade gracefully instead of crashing with NSInternalInconsistencyException.
    private var unbundled: Bool { Bundle.main.bundleIdentifier == nil }

    func authorizationStatus() async -> NotifAuthStatus {
        if unbundled { return .notRequested }
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral: return .allowed
        case .denied:                                return .denied
        default:                                     return .notRequested
        }
    }

    func requestAuthorization() async -> Bool {
        if unbundled { return false }
        return (try? await UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func post(title: String, body: String) async {
        guard !unbundled else { return }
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

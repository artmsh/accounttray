import Foundation

public enum NotifAuthStatus: Sendable, Equatable {
    case notRequested, allowed, denied
}

public protocol NotificationDelivery: AnyObject, Sendable {
    func authorizationStatus() async -> NotifAuthStatus
    func requestAuthorization() async -> Bool
    func post(title: String, body: String) async
}

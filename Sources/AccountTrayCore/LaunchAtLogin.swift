import Foundation

/// Platform-neutral mirror of `SMAppService.Status`, so the decision logic below can be unit
/// tested without touching the real login-item registry.
public enum LoginItemStatus: Equatable, Sendable {
    case notRegistered
    case enabled
    case requiresApproval
    case notFound
}

/// What the "Launch at login" toggle should show / do after a register()/unregister() attempt.
public struct LaunchAtLoginDecision: Equatable, Sendable {
    public let note: String
    /// Deep-link into System Settings → Login Items (`SMAppService.openSystemSettingsLoginItems()`).
    public let shouldOpenLoginItemsSettings: Bool

    public init(note: String, shouldOpenLoginItemsSettings: Bool) {
        self.note = note
        self.shouldOpenLoginItemsSettings = shouldOpenLoginItemsSettings
    }
}

/// Pure decision for the "Launch at login" toggle: registration on ad-hoc-signed builds can
/// silently land in `.requiresApproval` (user must flip it on in System Settings) or throw
/// (`SMAppServiceErrorDomain Code=1`, unstable signature) — both cases deep-link out to
/// System Settings' Login Items pane rather than leaving the user stuck.
public func launchAtLoginDecision(registrationResult: Result<LoginItemStatus, Error>) -> LaunchAtLoginDecision {
    switch registrationResult {
    case .success(let status):
        if status == .requiresApproval {
            return LaunchAtLoginDecision(
                note: "approve in System Settings → Login Items",
                shouldOpenLoginItemsSettings: true
            )
        }
        return LaunchAtLoginDecision(note: "", shouldOpenLoginItemsSettings: false)
    case .failure:
        return LaunchAtLoginDecision(
            note: "needs a stable signature; open Login Items",
            shouldOpenLoginItemsSettings: true
        )
    }
}

/// Whether macOS opens Vision at login.
public enum LaunchAtLogin: Sendable, Equatable {
    case off
    case on
    /// Turned on here, but macOS waits for the user's yes in System Settings › Login Items.
    case needsApproval
}

/// Choices macOS keeps about the app, not Vision (ADR-294): opening at login and the permission to
/// show notifications. They are read when Settings shows them, so a change made in System Settings
/// shows too.
@MainActor public protocol SystemSettingsBridge: AnyObject, Sendable {
    var launchAtLogin: LaunchAtLogin { get }
    func setLaunchAtLogin(_ isOn: Bool)
    /// The user refused notifications, so payment reminders cannot appear.
    func areNotificationsDenied() async -> Bool
    func openLoginItemSettings()
    func openNotificationSettings()
}

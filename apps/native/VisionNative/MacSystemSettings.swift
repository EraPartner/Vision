import AppKit
import ServiceManagement
import UserNotifications
import VisionNativeCore
import os

/// `SystemSettingsBridge` over the login items and the notification permission of macOS.
@MainActor
final class MacSystemSettings: SystemSettingsBridge {
    private let logger: Logger

    init(logger: Logger) {
        self.logger = logger
    }

    var launchAtLogin: LaunchAtLogin {
        switch SMAppService.mainApp.status {
        case .enabled: return .on
        case .requiresApproval: return .needsApproval
        case .notRegistered, .notFound: return .off
        @unknown default: return .off
        }
    }

    func setLaunchAtLogin(_ isOn: Bool) {
        do {
            if isOn { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            logger.warning("[login item] not changed: \(error.localizedDescription, privacy: .public)")
        }
    }

    func areNotificationsDenied() async -> Bool {
        await SystemNotifier.authorizationStatus() == .denied
    }

    func openLoginItemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func openNotificationSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)")
        else { return }
        NSWorkspace.shared.open(url)
    }
}

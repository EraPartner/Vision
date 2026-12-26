import SwiftUI
import VisionNativeCore

/// Settings › Behavior: opening at login and the menu bar icon (ADR-294). macOS keeps the login
/// choice, so the row reads it again whenever Vision comes forward.
struct NativeSettingsMacGroup: View {
    let model: NativeSettingsModel
    let shell: NativeShellModel
    @State private var launchAtLogin = LaunchAtLogin.off
    @Environment(\.scenePhase) private var scenePhase

    private var strings: any Localizing { shell.strings }

    var body: some View {
        NativeSettingsGroup {
            if let system = shell.system {
                NativeSettingsRow(
                    title: strings.t(.settingsLaunchAtLogin), description: strings.t(.settingsLaunchAtLoginHint)
                ) {
                    Toggle(
                        strings.t(.settingsLaunchAtLogin),
                        isOn: Binding(
                            get: { launchAtLogin != .off },
                            set: {
                                system.setLaunchAtLogin($0)
                                launchAtLogin = system.launchAtLogin
                            })
                    )
                    .labelsHidden().toggleStyle(.visionSwitchLabelless)
                }
                if launchAtLogin == .needsApproval {
                    NativeSettingsSystemHint(
                        text: strings.t(.settingsLaunchAtLoginApproval), button: strings.t(.settingsNotificationsOpen)
                    ) { system.openLoginItemSettings() }
                }
                Divider()
            }
            NativeSettingsRow(title: strings.t(.settingsMenuBarItem), description: strings.t(.settingsMenuBarItemHint)) {
                Toggle(
                    strings.t(.settingsMenuBarItem),
                    isOn: Binding(
                        get: { model.appBool("menuBarItem", fallback: false) },
                        set: { model.updateApp(["menuBarItem": .bool($0)]) })
                )
                .labelsHidden().toggleStyle(.visionSwitchLabelless)
            }
        }
        .task(id: scenePhase) { launchAtLogin = shell.system?.launchAtLogin ?? .off }
    }
}

/// Under Payment reminders while macOS blocks Vision's notifications: why none will appear, and the
/// way to turn them on.
struct NativeSettingsNotificationHint: View {
    let shell: NativeShellModel
    @State private var isDenied = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if isDenied, let system = shell.system {
                NativeSettingsSystemHint(
                    text: shell.strings.t(.settingsNotificationsDenied),
                    button: shell.strings.t(.settingsNotificationsOpen)
                ) { system.openNotificationSettings() }
            }
        }
        .task(id: scenePhase) { isDenied = await shell.system?.areNotificationsDenied() ?? false }
    }
}

/// A line about a choice made in System Settings, with a button that opens it.
private struct NativeSettingsSystemHint: View {
    let text: String
    let button: String
    let open: () -> Void
    @Environment(\.visionTheme) private var theme

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Label(text, systemImage: "exclamationmark.triangle")
                .font(.visionFootnote)
                .foregroundStyle(theme.secondaryLabel)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(button, action: open).buttonStyle(.visionOutline).controlSize(.small)
        }
        .padding(.bottom, 12)
        .accessibilityElement(children: .contain)
    }
}

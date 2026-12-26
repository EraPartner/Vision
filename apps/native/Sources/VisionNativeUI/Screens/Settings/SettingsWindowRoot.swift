public import SwiftUI
public import VisionNativeCore

/// The root of the Settings window (ADR-294): the settings in the app's theme, language and visual
/// effects, which the main window's root gives its own pages.
public struct SettingsWindowRoot: View, Sendable {
    let shell: NativeShellModel
    @Environment(\.colorSchemeContrast) private var contrast

    public init(shell: NativeShellModel) {
        self.shell = shell
    }

    /// The size a first opening gets; later ones keep the last frame.
    public static let defaultSize = CGSize(
        width: NativeSettingsWindow.Layout.sidebarWidth + NativeSettingsWindow.Layout.paneWidth,
        height: NativeSettingsWindow.Layout.height)

    public var body: some View {
        let theme = VisionTheme(selection: shell.theme, isHighContrast: contrast == .increased)
        Group {
            if let settings = shell.nativeSettings, let ai = shell.settingsAI,
                let backup = shell.settingsBackup, let about = shell.settingsAbout
            {
                NativeSettingsScreenView(shell: shell, model: settings, ai: ai, backup: backup, about: about)
            }
        }
        .frame(
            minWidth: NativeSettingsWindow.Layout.sidebarWidth + NativeSettingsWindow.Layout.minimumPaneWidth,
            minHeight: NativeSettingsWindow.Layout.minimumHeight)
        .background { WindowAppearanceSync(isDark: theme.isDark) }
        .disabled(shell.isReloadingGraph)
        .tint(theme.primary)
        .environment(\.visionTheme, theme)
        .environment(\.visionStrings, shell.strings)
        .environment(\.visionVisualEffects, shell.nativeSettings?.effectiveVisualEffects ?? .standard)
        .environment(\.visionFullEffects, shell.nativeSettings?.fullEffects ?? false)
        .environment(\.locale, Locale(identifier: shell.strings.language.rawValue))
        .environment(\.nativeNoticeCenter, shell.notices)
        .environment(\.nativeCommandTargets, shell.settingsCommands)
        .environment(\.colorScheme, theme.colorScheme)
        .font(.visionBody)
        .disclosureGroupStyle(.vision)
    }
}

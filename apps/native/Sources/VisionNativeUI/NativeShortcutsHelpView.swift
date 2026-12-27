public import SwiftUI
public import VisionNativeCore

public struct NativeShortcutsHelpView: View, Sendable {
    let shell: NativeShellModel
    let onClose: () -> Void
    @Environment(\.visionTheme) private var theme
    public init(shell: NativeShellModel, onClose: @escaping () -> Void) {
        self.shell = shell
        self.onClose = onClose
    }
    private var general: [(String, [String])] {
        [
            ("commandPalette.openLabel", ["⌘", "K"]), ("shortcuts.newTransaction", ["N"]),
            ("layout.settings", ["⌘", ","]), ("aria.toggleSidebar", ["⌘", "B"]),
            ("shortcuts.cycleSections", ["[", "]"]), ("shortcuts.undoDelete", ["⌘", "Z"]),
            ("shortcuts.tableNav", ["↑", "↓"]), ("shortcuts.tableOpen", ["↵"]),
            ("shortcuts.quickLook", ["Space"]), ("shortcuts.toastFocus", ["Alt", "T"]),
            ("shortcuts.showHelp", ["?"]), ("shortcuts.closeDialog", ["Esc"]),
        ]
    }
    public var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VisionDialogHeader(
                title: shell.strings.t(.shortcutsTitle), closeLabel: shell.strings.t(.commonClose),
                onClose: onClose)
            .keyboardShortcut(.cancelAction)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(general.enumerated()), id: \.offset) { _, row in shortcut(row.0, row.1) }
                    heading("shortcuts.goTo")
                    ForEach(NavigationRegistry.allItems.filter { $0.shortcutKey != nil }) { item in
                        shortcut(item.titleKey, ["G", item.shortcutKey?.uppercased() ?? ""])
                    }
                    heading("shortcuts.desktopSection")
                    shortcut("shortcuts.newTransaction", ["⌘", "N"])
                    shortcut("shortcuts.importCsv", ["⇧", "⌘", "I"])
                    shortcut("aria.toggleSidebar", ["⌃", "⌘", "S"])
                    shortcut("menu.hideBalances", ["⇧", "⌘", "H"])
                    shortcut("shortcuts.goToSection", ["⌘", "1", "–", "9"])
                    Text(shell.strings.t(.shortcutsChartScrub)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                    Text(shell.strings.t(.shortcutsRowMenu)).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                }.padding(.trailing, 8)
            }
        }.visionDialogPadding().visionDialogFrame(width: 448, height: 660).foregroundStyle(theme.foreground)
    }
    private func heading(_ key: String) -> some View {
        Text(shell.strings.t(key)).font(.visionFootnote.weight(.semibold)).foregroundStyle(theme.secondaryLabel)
            .padding(.top, 8).accessibilityAddTraits(.isHeader)
    }
    private func shortcut(_ key: String, _ keys: [String]) -> some View {
        HStack(spacing: 12) {
            Text(shell.strings.t(key)).font(.visionCallout).foregroundStyle(theme.foreground)
            Spacer()
            ShortcutKeycaps(keys: keys)
        }.accessibilityElement(children: .combine)
    }
}

struct ShortcutKeycaps: View {
    let keys: [String]
    @Environment(\.visionTheme) private var theme

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(verbatim: key)
                    .font(.visionCaption.weight(.medium).monospaced())
                    .padding(.horizontal, 5)
                    .frame(minWidth: 24, minHeight: 22)
                    .background(theme.foreground.opacity(0.05), in: shape)
                    .overlay(shape.strokeBorder(theme.border.opacity(0.6)))
            }
        }
        .fixedSize()
        .foregroundStyle(theme.secondaryLabel)
        .accessibilityElement(children: .combine)
    }

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: DesignTokens.Radius.chip, style: .continuous)
    }
}

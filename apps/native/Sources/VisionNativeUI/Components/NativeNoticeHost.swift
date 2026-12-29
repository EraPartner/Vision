import SwiftUI
import VisionNativeCore

private struct NativeNoticeCenterKey: EnvironmentKey {
    static let defaultValue: NativeNoticeCenter? = nil
}

private struct NativeNoticeAnnouncementsKey: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var nativeNoticeCenter: NativeNoticeCenter? {
        get { self[NativeNoticeCenterKey.self] }
        set { self[NativeNoticeCenterKey.self] = newValue }
    }
    var nativeNoticeAnnouncementsEnabled: Bool {
        get { self[NativeNoticeAnnouncementsKey.self] }
        set { self[NativeNoticeAnnouncementsKey.self] = newValue }
    }
}

/// App-lifetime presentation; route changes never restart a notice's deadline.
struct NativeNoticeHost: View {
    let center: NativeNoticeCenter
    let strings: any Localizing
    @Environment(\.visionTheme) private var theme
    @Environment(\.nativeNoticeAnnouncementsEnabled) private var announcementsEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool
    @State private var hovered = false

    var body: some View {
        // One container draws all the glass of the stack; its spacing keeps the notices apart.
        GlassEffectContainer(spacing: 0) {
            VStack(spacing: 8) {
                ForEach(center.visibleEntries) { entry in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Label(
                                title(entry.notice),
                                systemImage: ActionNotice.symbol(entry.notice.kind))
                            if let detail = entry.notice.detail, !detail.isEmpty {
                                Text(detail).font(.visionFootnote).foregroundStyle(theme.secondaryLabel).lineLimit(3)
                            }
                        }
                        if let key = entry.actionTitleKey {
                            Button(strings.t(key.rawValue)) { EventTask.start { await center.performAction(entry.id) } }
                                .buttonStyle(.visionOutline).controlSize(.small)
                        }
                        // Sonner's close button.
                        Button(strings.t(.commonClose), systemImage: "xmark") { center.dismiss(entry.id) }
                            .labelStyle(.iconOnly).buttonStyle(.vision(.ghost, size: .iconSm))
                            .foregroundStyle(theme.secondaryLabel)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .visionFloatingGlass(cornerRadius: DesignTokens.Radius.card)
                    .foregroundStyle(
                        entry.notice.kind == .error
                            ? theme.destructive : entry.notice.kind == .warning ? theme.warning : theme.foreground
                    )
                    .frame(maxWidth: 560)
                    .accessibilityElement(children: .contain)
                    // Sonner's entry and exit: in from below, out with a fade.
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .opacity.combined(with: .move(edge: .bottom)),
                                removal: .opacity.combined(with: .scale(scale: 0.96))))
                    .task(id: entry.revision) {
                        guard announcementsEnabled else { return }
                        let spoken = Self.announcement(
                            title(entry.notice), detail: entry.notice.detail,
                            action: entry.actionTitleKey.map { strings.t($0.rawValue) })
                        AccessibilityNotification.Announcement(spoken).post()
                    }
                }
            }
        }
        // The stack moves as notices arrive and leave (sonner's stack transition).
        .animation(
            reduceMotion ? nil : VisionMotion.outExpo(DesignTokens.Duration.normal),
            value: center.visibleEntries.map(\.id))
        .padding(.bottom, 20)
        .focusable().focused($focused)
        // Pointer or focus on the stack holds every deadline, so Undo and Retry stay reachable.
        .onHover { inside in if hovered != inside { hovered = inside } }
        .onChange(of: hovered || focused) { _, held in center.setHeld(.reached, held) }
        .onDisappear { center.setHeld(.reached, false) }
        .onChange(of: center.focusRevision) { _, _ in
            if announcementsEnabled, !center.visibleEntries.isEmpty { focused = true }
        }
        // ⌘Z is Edit › Undo: an offered Undo is in the window's undo history (`WindowUndoHistory`).
        .background {
            Button("", action: center.requestFocus)
                .keyboardShortcut("t", modifiers: .option)
                .disabled(!announcementsEnabled || center.visibleEntries.isEmpty)
                .opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
        }
    }

    /// Sonner announces the description with the title, so the error's reason is heard too;
    /// an offered action (Undo, Retry) is named last, so it is heard before it expires.
    static func announcement(_ title: String, detail: String?, action: String? = nil) -> String {
        [title, detail, action].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
    }

    /// The localized title, then the title suffix when there is one.
    private func title(_ notice: ScreenNotice) -> String {
        let text = strings.t(notice.key, displayVariables(notice))
        guard let suffix = notice.titleSuffix, !suffix.isEmpty else { return text }
        return text + " " + suffix
    }

    private func displayVariables(_ notice: ScreenNotice) -> [String: String] {
        var variables = notice.variables
        if notice.key == NativeTextKey.addPortTxnToastRecorded.rawValue, let type = variables["type"] {
            variables["type"] = strings.t(.portfolioTxnType, of: type)
        }
        return variables
    }
}

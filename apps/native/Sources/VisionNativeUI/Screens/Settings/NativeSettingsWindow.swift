public import SwiftUI
public import VisionNativeCore

/// The content of the Settings window (ADR-294): the sections in a source list with a search field,
/// and the section's rows beside it. The window's title is the section's name.
public struct NativeSettingsWindow: View, Sendable {
    nonisolated enum Layout {
        static let sidebarWidth: CGFloat = 216
        static let paneWidth: CGFloat = 640
        static let height: CGFloat = 640
        static let minimumPaneWidth: CGFloat = 460
        static let minimumHeight: CGFloat = 420
    }

    let model: NativeSettingsModel
    let shell: NativeShellModel
    let ai: NativeSettingsAIModel
    let backup: NativeSettingsBackupModel
    let about: NativeSettingsAboutModel
    let section: String
    let onSelectSection: (String) -> Void
    let onClose: () -> Void
    let restartOnboarding: @MainActor () async -> Void
    let resetPreferences: @MainActor () async -> Void
    @State private var query = ""
    @FocusState private var isSearching: Bool
    @Environment(\.visionTheme) private var theme

    public init(
        model: NativeSettingsModel, shell: NativeShellModel,
        ai: NativeSettingsAIModel, backup: NativeSettingsBackupModel, about: NativeSettingsAboutModel,
        section: String = "general", onSelectSection: @escaping (String) -> Void, onClose: @escaping () -> Void,
        restartOnboarding: @escaping @MainActor () async -> Void,
        resetPreferences: @escaping @MainActor () async -> Void
    ) {
        self.model = model
        self.shell = shell
        self.ai = ai
        self.backup = backup
        self.about = about
        self.section = section
        self.onSelectSection = onSelectSection
        self.onClose = onClose
        self.restartOnboarding = restartOnboarding
        self.resetPreferences = resetPreferences
    }

    private var strings: any Localizing { shell.strings }
    private var selected: NativeSettingsWindowSection { NativeSettingsWindowSection(rawValue: section) ?? .general }

    private var selection: Binding<NativeSettingsWindowSection?> {
        Binding(get: { selected }, set: { if let next = $0 { onSelectSection(next.rawValue) } })
    }

    public var body: some View {
        NavigationSplitView(columnVisibility: .constant(.all)) {
            sections
                .navigationSplitViewColumnWidth(
                    min: Layout.sidebarWidth, ideal: Layout.sidebarWidth, max: Layout.sidebarWidth * 1.5)
                .toolbar(removing: .sidebarToggle)
        } detail: {
            // Only here: the chosen row of the list turns its own text white.
            detail.navigationTitle(strings.t(selected.titleKey)).foregroundStyle(theme.foreground)
        }
        // Escape closed the dialog this window replaced.
        .onExitCommand(perform: onClose)
    }

    private var sections: some View {
        List(selection: selection) {
            ForEach(NativeSettingsWindowSection.allCases) { item in
                if let found = item.matches(query, strings: strings) {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(strings.t(item.titleKey))
                            if !found.isEmpty {
                                Text(found.formatted(.list(type: .and, width: .narrow)))
                                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    } icon: {
                        Image(systemName: item.symbol)
                    }
                    .tag(item)
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $query, placement: .sidebar, prompt: strings.t(.settingsSearch))
        .searchFocused($isSearching)
        .findTarget($isSearching)
        .onSubmit(of: .search) {
            if let first = NativeSettingsWindowSection.allCases.first(where: {
                $0.matches(query, strings: strings) != nil
            }) {
                onSelectSection(first.rawValue)
            }
        }
        .accessibilityLabel(strings.t(.settingsTitle))
    }

    private var detail: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if model.isLoading && !model.isLoaded {
                    ProgressView().accessibilityLabel(strings.t(.commonLoading))
                }
                if let error = model.loadError {
                    Text(strings.t(error)).font(.visionCallout).foregroundStyle(theme.destructive)
                        .task(id: error) { AccessibilityNotification.Announcement(strings.t(error)).post() }
                }
                pane
                // Supporting text (`type-footnote`, secondary label), not a faint caption.
                Text(strings.t(.settingsAutosaveHint))
                    .visionTextRole(DesignTokens.Typography.footnote, relativeTo: .footnote)
                    .foregroundStyle(theme.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(DesignTokens.Overlay.dialogPadding).frame(maxWidth: .infinity, alignment: .leading)
            // View Zoom (audit 9): the settings zoom with the pages.
            .shellZoom(shell.pageZoom)
        }
        .background(theme.background)
        .accessibilityLabel(strings.t(selected.titleKey))
        // A new section starts at its top.
        .id(selected)
    }

    @ViewBuilder private var pane: some View {
        switch selected {
        case .general: NativeSettingsGeneralView(model: model, shell: shell).disabled(!model.isLoaded)
        case .appearance: NativeSettingsAppearanceView(model: model, shell: shell).disabled(!model.isLoaded)
        case .statistics: NativeSettingsInsightsView(model: model, shell: shell).disabled(!model.isLoaded)
        case .behavior: NativeSettingsBehaviorView(model: model, shell: shell).disabled(!model.isLoaded)
        case .ai: NativeSettingsAIView(model: ai, settings: model, shell: shell)
        case .privacy: NativeSettingsPrivacyView(model: model, shell: shell).disabled(!model.isLoaded)
        case .backup: NativeSettingsBackupView(model: backup, shell: shell)
        case .about:
            NativeSettingsAboutView(
                model: about, shell: shell,
                adminMode: Binding(
                    get: { model.appBool("adminMode", fallback: false) },
                    set: { model.updateApp(["adminMode": .bool($0)]) }),
                preferencesLoaded: model.isLoaded, restartOnboarding: restartOnboarding,
                resetPreferences: resetPreferences)
        }
    }
}

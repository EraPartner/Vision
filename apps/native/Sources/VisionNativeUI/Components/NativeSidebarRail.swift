import SwiftUI
import VisionNativeCore

/// The Vision logo chip of `AppSidebar`'s header: the mark on a primary-to-accent gradient
/// square (`h-7 w-7`, 28 pt), shared by the expanded sidebar and the collapsed rail.
struct SidebarBrandChip: View {
    @Environment(\.visionTheme) private var theme

    var body: some View {
        VisionBrandMark()
            .fill(theme.primaryForeground)
            .frame(width: 14, height: 14)
            .frame(width: 28, height: 28)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.chip, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [theme.primary, theme.primary.opacity(0.85), theme.accent.opacity(0.7)],
                            startPoint: .topLeading, endPoint: .bottomTrailing))
            )
            .shadow(color: theme.primary.opacity(0.35), radius: 9, y: 6)
            .asOnePicture(margin: 36)
            .accessibilityHidden(true)
    }
}

extension NativeShellModel {
    /// The screen-reader value of a sidebar row's count ("3 need a category"); empty at zero.
    func sidebarBadgeLabel(_ item: NavItem) -> String {
        guard let badge = item.badge else { return "" }
        let count = badgeCount(badge)
        guard count > 0 else { return "" }
        let key =
            switch badge {
            case .needsCategory: "nav.needsCategoryCount"
            case .plannedDue: "nav.plannedDueCount"
            case .insights: "nav.insightsCount"
            case .monitors: "monitors.unreadCount"
            }
        return strings.t(key, ["count": String(count)])
    }
}

/// `AppSidebar` collapsed to its icon rail (`collapsible="icon"`, `--sidebar-width-icon` 3rem):
/// the logo button that expands the sidebar, the search button, one 32 pt icon button per
/// page with a "<title> · G X" tooltip and the active page's pill, a divider between
/// sections, and the footer pages and Settings. The count becomes a small pill on the icon.
struct NativeSidebarRail: View {
    /// `SIDEBAR_WIDTH_ICON` (3rem).
    private static let panelWidth: CGFloat = 48
    /// The gap between the glass and the window's edge, as the open sidebar has.
    private static let margin: CGFloat = 8
    /// The room the rail takes beside the page.
    static let width = panelWidth + margin
    /// `size-8` icon buttons.
    private static let buttonSize: CGFloat = 32

    let model: NativeShellModel
    /// Clearance below the traffic lights that the window's own safe area does not reserve.
    let topInset: CGFloat
    /// The expanded sidebar's Skip to content, kept while the sidebar is collapsed.
    var skipToContent: (() -> Void)? = nil
    @FocusState private var skipFocused: Bool
    @State private var brandHovered = false
    @Environment(\.visionTheme) private var theme

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 2) {
                    ForEach(Array(model.sections.enumerated()), id: \.element.id) { index, section in
                        if index > 0 { Divider().padding(.horizontal, 4).padding(.vertical, 4) }
                        // The rail has no section disclosure controls.
                        ForEach(section.items) { item in navButton(item) }
                    }
                }
                .padding(.vertical, 2)
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(model.strings.t(.navPrimary))
            footer
        }
        .frame(width: Self.panelWidth)
        .frame(maxHeight: .infinity)
        // A narrow sidebar: Liquid Glass over the page canvas (ADR-308), below the traffic lights,
        // which are wider than it.
        .visionFloatingGlass()
        .padding(.top, topInset)
        .padding([.leading, .bottom], Self.margin)
        .overlay(alignment: .top) {
            // The titlebar strip over the rail drags the window, as over the sidebar.
            WindowDragArea().frame(height: 28).ignoresSafeArea(.container, edges: .top)
        }
        .overlay(alignment: .topLeading) { skipLink }
    }

    /// `layout.skipToContent`, first in keyboard order and shown only while focused; wider than
    /// the rail, it draws over the page while it shows.
    @ViewBuilder private var skipLink: some View {
        if let skipToContent {
            Button(model.strings.t(.layoutSkipToContent), action: skipToContent)
                .buttonStyle(.visionPrimary)
                .fixedSize()
                .focused($skipFocused)
                .opacity(skipFocused ? 1 : 0)
                .allowsHitTesting(skipFocused)
                .padding(.top, topInset + 6)
                .padding(.leading, 6)
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(spacing: 8) {
            Button {
                model.toggleSidebar()
            } label: {
                Group {
                    if brandHovered {
                        Image(systemName: "sidebar.left").font(.title3).foregroundStyle(theme.primary)
                    } else {
                        SidebarBrandChip()
                    }
                }
                    .frame(width: Self.buttonSize, height: Self.buttonSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { brandHovered = $0 }
            .help(model.strings.t(.ariaToggleSidebar))
            .accessibilityLabel(model.strings.t(.ariaToggleSidebar))
            if model.commandPalette != nil {
                railButton(
                    symbol: "magnifyingglass", label: model.strings.t(.commandPaletteOpenLabel),
                    tooltip: model.strings.t(.commandPaletteOpenLabel) + " · ⌘K", isActive: false
                ) {
                    model.openPalette()
                }
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 8)
    }

    // MARK: Pages

    private func navButton(_ item: NavItem) -> some View {
        let title = model.strings.t(item.titleKey)
        let tooltip = item.shortcutKey.map { title + " · G " + $0.uppercased() } ?? title
        return railButton(
            symbol: item.symbol, label: title, tooltip: tooltip, isActive: model.selectedItemURL == item.url,
            kind: item.badge, badgeLabel: model.sidebarBadgeLabel(item)
        ) {
            if item.url != model.path { model.navigate(to: item.url) }
        }
    }

    private var footer: some View {
        VStack(spacing: 2) {
            Divider().padding(.horizontal, 4).padding(.bottom, 4)
            ForEach(NavigationRegistry.footerItems) { item in
                let title = model.strings.t(item.titleKey)
                railButton(
                    symbol: item.symbol, label: title,
                    tooltip: item.shortcutKey.map { title + " · G " + $0.uppercased() } ?? title,
                    isActive: model.selectedItemURL == item.url
                ) {
                    model.navigate(to: item.url)
                }
            }
            let settings = model.strings.t(NavigationRegistry.settingsTitleKey)
            let updateReady = model.updates?.isUpdateReady ?? false
            railButton(
                symbol: NavigationRegistry.settingsSymbol, label: settings, tooltip: settings + " · ⌘,",
                isActive: false, badgeLabel: updateReady ? model.strings.t(.layoutUpdateReady) : "",
                dot: updateReady
            ) {
                model.openSettings()
            }
        }
        .padding(.bottom, 8)
    }

    /// Counted destinations reserve their own line for the badge.
    private func railButton(
        symbol: String, label: String, tooltip: String, isActive: Bool, kind: NavBadge? = nil, badgeLabel: String = "",
        dot: Bool = false, action: @escaping () -> Void
    ) -> some View {
        let badge = kind.map { model.badgeCount($0) } ?? 0
        return Button(action: action) {
            VStack(spacing: 2) {
                VisionSymbol(symbol, size: 15, weight: isActive ? .semibold : .regular)
                    .foregroundStyle(isActive ? theme.primary : theme.secondaryLabel)
                if badge > 0, let kind { SidebarCountPill(count: badge, kind: kind, compact: true) }
            }
                .padding(.vertical, badge > 0 ? 4 : 0)
                .frame(width: Self.buttonSize)
                .frame(minHeight: Self.buttonSize)
                // The update-ready dot, collapsed: `h-[7px] w-[7px]` primary at `right-1 top-1`.
                .overlay(alignment: .topTrailing) {
                    if dot {
                        Circle().fill(theme.primary).frame(width: 7, height: 7).padding(4).accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(SidebarRowButtonStyle(isActive: isActive))
        .help(badgeLabel.isEmpty ? tooltip : tooltip + " · " + badgeLabel)
        .accessibilityLabel(label)
        .accessibilityValue(badgeLabel)
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

}

struct SidebarCountPill: View {
    let count: Int
    let kind: NavBadge
    private var needsAction: Bool { kind == .needsCategory || kind == .plannedDue }
    var compact = false
    @Environment(\.visionTheme) private var theme

    var body: some View {
        Text(count > 99 ? "99+" : String(count))
            .font(compact ? .system(size: 10, weight: .medium) : .visionCaption.weight(.medium))
            .monospacedDigit()
            .foregroundStyle(needsAction ? theme.primaryForeground : theme.secondaryLabel)
            .padding(.horizontal, compact ? 4 : 6)
            .frame(minWidth: compact ? 16 : 18, minHeight: compact ? 16 : 18)
            .fixedSize()
            .background(Capsule().fill(needsAction ? theme.primary : theme.secondaryLabel.opacity(0.10)))
            .accessibilityHidden(true)
    }
}

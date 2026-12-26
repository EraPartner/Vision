import AppKit
public import SwiftUI
public import VisionNativeCore

/// The window content of Vision Native: a native sidebar built from `NavigationRegistry`, and
/// a detail column that shows the native screen of the current route.
public struct ShellRootView: View {
    private let model: NativeShellModel
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var connectivity = PortfolioConnectivity()
    @State private var overlayFocusReturn = NativeOverlayFocusReturnCoordinator()
    /// The overlay shown last, so the dialog keeps its geometry while it animates out.
    @State private var lastOverlayKind: NativeShellOverlayKind?
    /// The landing point at the top of a native screen (`<main>` for the skip link).
    @FocusState private var contentFocused: Bool
    /// Whether the current native screen has scrolled past the topbar title threshold. Only
    /// the crossing is stored: a per-pixel offset here would re-run the whole shell body (and
    /// re-diff the sidebar) on every scroll tick and every resize frame of the sidebar animation.
    @State private var pageScrolled = false
    @State private var pageVeiled = false
    @State private var pageTitle: String?
    /// The titlebar safe area the detail column really receives (zero when the window has no
    /// toolbar), so the topbar clearance only adds what the system does not already reserve.
    @State private var titlebarSafeInset: CGFloat = 0
    /// The shell banners' height on a native page, the rest of its top inset.
    @State private var bannersHeight: CGFloat = 0
    /// The native page's width while the sidebar animates in or out (see `FrozenWidthLayout`).
    @State private var frozenDetailWidth: CGFloat?
    /// The last settled column widths, the frozen width's sources. A plain reference, so the
    /// per-frame writes of a window resize never invalidate the shell body.
    @State private var columnWidths = ShellColumnWidths()
    /// The expanded sidebar's View Zoom factor (`SidebarZoom`), stored only when it changes.
    @State private var sidebarZoom: CGFloat = 1
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: NativeShellModel) {
        self.model = model
        _columnVisibility = State(initialValue: model.isSidebarVisible ? .all : .detailOnly)
    }

    private var isNativeDetail: Bool {
        if case .native = model.detail { return true }
        return false
    }

    /// Focus lands here from Skip to content, so the next Tab moves into the screen.
    private var contentLanding: some View {
        Color.clear
            .frame(width: 1, height: 1)
            .focusable()
            .focused($contentFocused)
            .focusEffectDisabled()
            .accessibilityHidden(true)
    }

    /// The detail column: while the sidebar is collapsed, the icon rail (`AppSidebar`
    /// `collapsible="icon"`) beside the screen; the screen itself is `pageColumn`.
    @ViewBuilder
    private func detailColumn(_ theme: VisionTheme) -> some View {
        HStack(spacing: 0) {
            if !model.isSidebarVisible {
                // The rail's first button starts below the lowered traffic lights (bottom edge 34 pt).
                NativeSidebarRail(
                    model: model, topInset: max(0, 48 - titlebarSafeInset) / ShellZoomLayout.clamped(model.pageZoom),
                    skipToContent: isNativeDetail ? { contentFocused = true } : nil
                )
                // View Zoom (audit 9): the rail grows with the zoom, as the web rail does.
                .shellZoom(model.pageZoom)
                .modifier(NativeShellKeyHandler(model: model))
                .modifier(PageModalSidebarScrim(active: pageModalOpen))
                    .environment(\.colorScheme, theme.colorScheme)
            }
            pageColumn(theme)
        }
    }

    /// The screen's clearance for the topbar drawn over the titlebar strip.
    private var pageTopInset: CGFloat { max(0, NativeTopbar.barHeight - titlebarSafeInset) }

    /// The banners, the native screen and the topbar.
    @ViewBuilder
    private func pageColumn(_ theme: VisionTheme) -> some View {
        VStack(spacing: 0) {
            // Native pages take the banners as a top inset so the page canvas runs behind them
            // and under the titlebar strip; the other states stack them above.
            if !isNativeDetail { shellBanners }
            ZStack {
                // `.liquid-canvas` is one fixed layer under every route, never part of a page: the
                // canvas sits beside the screen here, so a page switch (a new `.id`, new page sizes)
                // never rebuilds it, resizes its Metal drawable or restarts its drift.
                //
                // It is neither frozen nor clipped to the column: the sidebar floats over the detail
                // column, which reaches under it through a leading safe-area inset. Clipped to the
                // page's frame, the strip under the sidebar was empty window background, which
                // showed as a grey box while the sidebar slid in over it.
                if isNativeDetail {
                    DetailGlassBackground()
                }
                if case .native(let screen) = model.detail {
                    FrozenWidthLayout(width: frozenDetailWidth) {
                        NativePageZoomView(factor: model.pageZoom) {
                            // The top inset is padding plus an overlay rather than `safeAreaInset`:
                            // that inset measures the screen's minimum size on every layout pass, which
                            // sizes the whole scroll view's content (a profile put it at about a third
                            // of the main thread while switching pages and scrolling).
                            NativeDetailStack(model: model)
                                .safeAreaPadding(.top, pageTopInset + bannersHeight)
                                .overlay(alignment: .top) {
                                    VStack(spacing: 0) {
                                        // The web topbar (`h-14`) is in flow above `<main>`: the screen starts
                                        // below it, so titles and banners clear the traffic lights and the
                                        // sidebar and search buttons drawn in the titlebar strip.
                                        Color.clear.frame(height: pageTopInset)
                                        // The frame keeps a node to measure when no banner shows.
                                        shellBanners
                                            .frame(maxWidth: .infinity)
                                            // The banners sit above the page, so a page's drawer or
                                            // dialog would show them over its own top. They step
                                            // aside while one is open, as the topbar does; the
                                            // opacity keeps their height so the page does not move.
                                            .opacity(pageModalOpen ? 0 : 1)
                                            .allowsHitTesting(!pageModalOpen)
                                            .accessibilityHidden(pageModalOpen)
                                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                                                bannersHeight = height
                                            }
                                    }
                                    .fixedSize(horizontal: false, vertical: true)
                                }
                                .overlay(alignment: .topLeading) { contentLanding }
                                .background { PageScrollObserver { pageScrollDidChange($0) } }
                                .onPreferenceChange(VisionPageTitleKey.self) { title in pageTitle = title }
                                .environment(\.colorScheme, theme.colorScheme)
                                // The mounted destination receives cold CSV/new-transaction intents.
                                .task(id: screen) { model.nativeIntentConsumerDidBecomeReady(for: screen) }
                        }
                    }
                    // Clip the screen to its column sideways only: the canvas still runs up under
                    // the titlebar strip. A rectangular clip, not a mask: a mask view makes the
                    // whole page an offscreen pass composited through the mask's alpha.
                    .clipShape(ColumnSidewaysClip())
                } else if case .notFound = model.detail {
                    NativePageZoomView(factor: model.pageZoom) {
                        NativeNotFoundView(shell: model)
                            .environment(\.colorScheme, theme.colorScheme)
                    }
                } else if model.detail == .loading || model.detail == .unavailable {
                    unavailableView(theme)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                // Only settled widths: mid-slide widths would make the next freeze wrong.
                if frozenDetailWidth == nil { columnWidths.detail = width }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.top } action: { inset in
            titlebarSafeInset = inset
        }
        .overlay(alignment: .top) {
            if isNativeDetail {
                NativeTopbar(
                    // AppLayout's `h-14` topbar: its centre line carries the traffic lights
                    // (`trafficLightPosition` y 20) and the sidebar trigger.
                    model: model, height: NativeTopbar.barHeight, veiled: pageVeiled, scrolled: pageScrolled,
                    pageTitle: pageTitle)
                    .ignoresSafeArea(.container, edges: .top)
                    // A page's dialog or sheet runs up to the window's top edge, as the web overlay
                    // covers the topbar; the bar sits above the screen, so it steps aside meanwhile.
                    .modifier(PageModalTopbarHiding(active: pageModalOpen))
            }
        }
        .onChange(of: model.path) {
            pageScrolled = false
            pageVeiled = false
        }
    }

    /// Holds the native page at one width while the sidebar column slides: AppKit resizes the
    /// detail column every frame, and every chart, table and geometry reader on the screen
    /// re-laid out with it. Closing lays the screen out at its final width at once (revealed as
    /// the sidebar leaves); opening keeps the current width until the slide ends, then reflows once.
    private func freezeDetailForSidebarAnimation(opening: Bool) {
        let widths = columnWidths
        guard !reduceMotion, isNativeDetail, widths.detail > 0 else { return }
        // The rail takes its width from the screen when the sidebar closes.
        frozenDetailWidth = opening ? widths.detail : widths.detail + widths.sidebar
            - NativeSidebarRail.width * ShellZoomLayout.clamped(model.pageZoom)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(DesignTokens.Duration.normal + 0.12))
            frozenDetailWidth = nil
        }
    }

    private func pageScrollDidChange(_ offset: CGFloat) {
        let scrolled = offset > NativeTopbar.titleThreshold
        if scrolled != pageScrolled { pageScrolled = scrolled }
        // AppLayout's `scrolled` (`window.scrollY > 8`) shows the bar veil before the title.
        let veiled = offset > NativeTopbar.veilThreshold
        if veiled != pageVeiled { pageVeiled = veiled }
    }

    private func unavailableView(_ theme: VisionTheme) -> some View {
        let retry: (() -> Void)? = model.canRetryInitialSettings ? { model.reloadSettings() } : nil
        let reload: (@MainActor () -> Void)? = model.detail == .unavailable ? model.reloadPage : nil
        return NativeShellUnavailableView(detail: model.detail, strings: model.strings, retry: retry, reload: reload)
            .environment(\.colorScheme, theme.colorScheme)
    }

    /// A page presented an in-window dialog, alert or sheet (shell overlays excluded).
    private var pageModalOpen: Bool {
        VisionModalRegistry.shared.isOpen && !model.isPresentingNativeOverlay
    }

    public var body: some View {
        let theme = VisionTheme(selection: model.theme)
        NavigationSplitView(columnVisibility: $columnVisibility) {
            NativeSidebar(model: model, skipToContent: isNativeDetail ? { contentFocused = true } : nil)
                // View Zoom (audit 9), capped so the column keeps a usable logical width.
                .shellZoom(Double(sidebarZoom))
                // ⌘K and the other shell shortcuts also answer while focus is in the sidebar.
                .modifier(NativeShellKeyHandler(model: model))
                // A page's dialog or sheet dims and blurs the sidebar too, as the web overlay
                // covers the whole window; shell overlays already cover it themselves.
                .modifier(PageModalSidebarScrim(active: pageModalOpen))
                .navigationSplitViewColumnWidth(
                    min: SidebarWidthGuard.minimumWidth, ideal: SidebarWidthGuard.idealWidth,
                    max: SidebarWidthGuard.maximumWidth)
                .environment(\.colorScheme, theme.colorScheme)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
                    if frozenDetailWidth == nil, width > 0 { columnWidths.sidebar = width }
                    let zoom = SidebarZoom.factor(zoom: model.pageZoom, columnWidth: width)
                    if zoom != sidebarZoom { sidebarZoom = zoom }
                }
                // The window has no toolbar (the screen draws its topbar under the traffic
                // lights); NativeTopbar, View › Toggle Sidebar and ⌃⌘S toggle the sidebar instead.
                .toolbar(removing: .sidebarToggle)
        } detail: {
            detailColumn(theme)
        }
        .environment(\.visionTheme, theme)
        .environment(\.visionStrings, model.strings)
        // No system scroll-edge band under the transparent titlebar: the screen canvas runs up
        // to the window's top edge as the web canvas does; the topbar veil appears on scroll.
        .scrollEdgeEffectHidden(true, for: .top)
        .background { WindowAppearanceSync(isDark: theme.isDark) }
        // Prominent buttons, toggles and pickers take the web's emerald `--primary` (or the
        // chosen accent) instead of the system blue.
        .tint(theme.primary)
        .environment(\.visionVisualEffects, model.nativeSettings?.effectiveVisualEffects ?? .standard)
        .environment(\.visionFullEffects, model.nativeSettings?.fullEffects ?? false)
        .environment(\.visionWealthCanvasTint, model.path.hasPrefix("/portfolio"))
        .environment(\.visionStaticAtmosphere, model.nativeSettings?.isLargeDisplay ?? false)
        .environment(\.locale, Locale(identifier: model.strings.language.rawValue))
        .environment(\.nativeNoticeCenter, model.notices)
        .overlay(alignment: .bottomTrailing) {
            // Hidden under a page dialog or sheet: the pill would sit over its footer buttons.
            if model.settings.adminMode, !pageModalOpen, let calls = model.serviceCalls {
                ServiceCallLogOverlay(model: calls).environment(\.visionTheme, theme)
            }
        }
        .overlay(alignment: .bottom) {
            if !model.isPresentingNativeOverlay {
                NativeNoticeHost(center: model.notices, strings: model.strings)
                .environment(\.visionTheme, theme)
            }
        }
        .symbolEffectsRemoved(reduceMotion)
        .background {
            NativeOverlayFocusReturnBridge(
                owner: overlayFocusReturn, context: NativeOverlayFocusContext(shell: model),
                isPresented: model.isPresentingNativeOverlay
            ).frame(width: 0, height: 0)
        }
        .visionDialog(
            isPresented: Binding(
                get: { model.isPresentingNativeOverlay },
                set: { if !$0 { Task { await model.closeNativeOverlay() } } }
            ),
            metrics: NativeShellOverlayHost.metrics(
                for: model.nativeOverlayKind ?? lastOverlayKind, zoom: model.pageZoom),
            accessibilityTitle: NativeShellOverlayHost.accessibilityTitle(
                for: model.nativeOverlayKind ?? lastOverlayKind, strings: model.strings),
            onDismiss: {
                overlayFocusReturn.didDismiss(
                    context: NativeOverlayFocusContext(shell: model), isPresented: model.isPresentingNativeOverlay)
            }
        ) {
            NativeShellOverlayHost(shell: model)
                // View Zoom (audit 9): Settings, the Command Palette, shortcut help and the
                // other shell dialogs zoom with the page.
                .shellZoom(model.pageZoom)
                .environment(\.visionTheme, theme)
                .environment(\.colorScheme, theme.colorScheme)
                .environment(\.locale, Locale(identifier: model.strings.language.rawValue))
        }
        .onChange(of: model.nativeOverlayKind) { _, kind in if let kind { lastOverlayKind = kind } }
        .onChange(of: model.pageZoom) { _, zoom in
            let factor = SidebarZoom.factor(zoom: zoom, columnWidth: columnWidths.sidebar)
            if factor != sidebarZoom { sidebarZoom = factor }
        }
        .overlay(alignment: .bottom) {
            if let review = model.portfolioImports?.review {
                PortfolioImportSuccessNotice(model: review, shell: model)
                    .environment(\.visionTheme, theme)
            }
        }
        // `UnsavedChangesProvider`'s Leave this page? alert. The buttons decide; the binding
        // only reads, so a dismissal never drops the held navigation by itself.
        .visionAlert(
            title: model.strings.t(.unsavedChangesTitle),
            message: model.strings.t(.unsavedChangesDescription),
            isPresented: Binding(get: { model.leaveConfirmation != nil }, set: { _ in })
        ) {
            VisionDialogAction(model.strings.t(.unsavedChangesStay), role: .cancel) { model.stayOnPage() }
            VisionDialogAction(model.strings.t(.unsavedChangesLeave), role: .destructive) { model.leavePage() }
        }
        .onChange(of: model.isSidebarVisible) { _, visible in
            let target: NavigationSplitViewVisibility = visible ? .all : .detailOnly
            if columnVisibility != target {
                freezeDetailForSidebarAnimation(opening: visible)
                withAnimation(reduceMotion ? nil : .easeInOut(duration: DesignTokens.Duration.normal)) {
                    columnVisibility = target
                }
            }
        }
        .onChange(of: columnVisibility) { _, visibility in
            let visible = visibility != .detailOnly
            model.setSidebarVisible(visible)
        }
        .onAppear {
            model.settingsAI?.isForeground = scenePhase == .active
            connectivity.start { online in
                let reconnecting = online && model.shellNotifications?.isOnline == false
                model.nativeSettings?.isOnline = online
                model.settingsAI?.isOnline = online
                model.onboarding?.isOnline = online
                model.shellNotifications?.isOnline = online
                if reconnecting, model.nativeDocumentState == .ready, !model.isReloadingGraph,
                    model.nativeSettings?.isSuspendedForRestore != true
                {
                    Task {
                        await model.shellNotifications?.refreshIfStale()
                        if model.onboarding?.isPresented == true { await model.onboarding?.loadAdapters() }
                    }
                }
            }
        }
        .task(id: startupIdentity) {
            guard model.nativeDocumentState == .ready, !model.isReloadingGraph,
                model.nativeSettings?.isSuspendedForRestore != true
            else { return }
            async let notifications: Void = loadNotifications()
            async let onboarding: Void = loadOnboarding()
            _ = await (notifications, onboarding)
        }
        .onChange(of: model.settings.language) { _, _ in model.onboarding?.strings = model.strings }
        .onChange(of: scenePhase) { _, phase in model.settingsAI?.isForeground = phase == .active }
        .onDisappear { connectivity.stop() }
        // Interval polls pause while the user is away (ADR-256 F5).
        .task { await UserPresenceMonitor.run() }
        .disabled(model.isReloadingGraph)
        .allowsHitTesting(!model.isReloadingGraph)
        // Outermost, so the chrome the dialog and alert modifiers add (scrim, glass panel and
        // their materials) resolves in the app theme and effects rather than the defaults and
        // the system appearance: those modifiers sit outside the environment set above.
        .environment(\.visionTheme, theme)
        .environment(\.visionVisualEffects, model.nativeSettings?.effectiveVisualEffects ?? .standard)
        .environment(\.visionFullEffects, model.nativeSettings?.fullEffects ?? false)
        .environment(\.colorScheme, theme.colorScheme)
        // Text without its own font uses `type-body` (14 pt), not the 13 pt macOS body.
        .font(.visionBody)
        // `<details>`: a click anywhere on a disclosure's title row toggles it, not only the chevron.
        .disclosureGroupStyle(.vision)
    }
    private var shellBanners: some View {
        VStack(spacing: 0) { shellBannerStack }
    }
    @ViewBuilder private var shellBannerStack: some View {
        if let notifications = model.shellNotifications {
            if notifications.fx.shouldShow {
                ShellFXStatusBanner(model: notifications.fx, shell: model)
                    .padding(.horizontal, VisionPageLayout.padding).padding(.top, 12)
            }
            // The Home reminder banner lives inside HomeView's scroll content so it scrolls away
            // with the screen, as `UpcomingPaymentsNotification` does in the web `<main>`.
        }
    }
    private var startupIdentity: String {
        "\(ObjectIdentifier(model))|\(model.nativeDocumentState == .ready)|\(model.isReloadingGraph)|\(model.nativeSettings?.isSuspendedForRestore == true)"
    }
    private func loadNotifications() async { await model.shellNotifications?.load() }
    private func loadOnboarding() async {
        model.onboarding?.strings = model.strings
        await model.onboarding?.load()
    }
}

/// `AppSidebar`: the sections (admin in admin mode), collapsible section headers, and the
/// footer entries with Settings, as a source list on the web sidebar's glass chrome with its
/// emerald pill for the active page instead of the system selection highlight.
struct NativeSidebar: View {
    let model: NativeShellModel
    /// AppLayout's skip link; `nil` while no native screen is shown.
    var skipToContent: (() -> Void)?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.visionTheme) private var theme
    @FocusState private var skipFocused: Bool

    var body: some View {
        // The header and footer sit outside the list, as on the web, so scrolled rows clip at
        // the list's edges instead of showing through the translucent chrome.
        VStack(spacing: 0) {
            // AppSidebar's header: the logo, name and collapse button in one row, then the
            // full-width search field.
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    brandButton
                    collapseButton
                }
                .frame(height: 32)
                if model.commandPalette != nil { searchField }
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)
            .padding(.bottom, 8)
            // The web sidebar's own rows instead of a system source list: the list drew the
            // macOS accent colour on hover and press, where the web row has a neutral hover
            // (`hover:bg-foreground/[0.06]`) and the emerald pill for the active page.
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(model.sections) { section in
                        sectionView(section)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)
            }
            .scrollIndicators(.automatic)
            // Arrow keys move through the pages, as the list's selection did.
            .focusable()
            .focusEffectDisabled()
            .onMoveCommand { direction in
                switch direction {
                case .up: step(-1)
                case .down: step(1)
                default: break
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(model.strings.t(.navPrimary))
            footer
        }
        .overlay(alignment: .top) { skipLink }
        .overlay(alignment: .top) {
            // The titlebar strip over the sidebar drags the window; the traffic lights sit
            // above it in the window's own titlebar view.
            WindowDragArea().frame(height: 28).ignoresSafeArea(.container, edges: .top)
        }
        .background(SidebarGlassBackground())
        // The counts' own refetch policies run for the sidebar's lifetime; a route change
        // re-reads any count that is no longer fresh.
        // It idles while the app is inactive or hidden (the web pauses refetch intervals while
        // the document is hidden) and re-reads whatever went stale when the app returns.
        // It also idles while the user is away (ADR-256 F5).
        .task(id: scenePhase == .active && !UserPresence.shared.isAway) {
            guard scenePhase == .active, !UserPresence.shared.isAway else { return }
            await model.sidebarBadges?.run()
        }
        .task(id: model.path) { await model.sidebarBadges?.refresh() }
        // The automatic update check: at launch and then daily, on the same activity gate, and
        // only while Settings › Privacy leaves it on and offline mode is off (ADR-271). It waits
        // for the stored settings: the defaults before the first load would check even when the
        // saved choice is offline or manual.
        .task(
            id: scenePhase == .active && !UserPresence.shared.isAway
                && model.settingsLoaded && model.settings.checksForUpdatesAutomatically
        ) {
            guard scenePhase == .active, !UserPresence.shared.isAway,
                model.settingsLoaded, model.settings.checksForUpdatesAutomatically
            else { return }
            await model.updates?.run()
        }
    }

    /// The pages in the order shown, without those of collapsed sections.
    private var visibleItems: [NavItem] {
        model.sections.flatMap { section in
            section.collapsible && section.labelKey != nil && !model.isSectionExpanded(section) ? [] : section.items
        }
    }

    /// Arrow keys: the screen before or after the active one.
    private func step(_ offset: Int) {
        let items = visibleItems
        guard !items.isEmpty else { return }
        let current = items.firstIndex { $0.url == model.selectedItemURL }
        let next = current.map { $0 + offset } ?? (offset > 0 ? 0 : items.count - 1)
        guard items.indices.contains(next), items[next].url != model.path else { return }
        model.navigate(to: items[next].url)
    }

    /// `SidebarGroup`: the label (`SidebarGroupLabel`, a caption in the muted foreground) with
    /// the collapse chevron of a collapsible group, then its rows.
    @ViewBuilder
    private func sectionView(_ section: NavSection) -> some View {
        let collapsible = section.collapsible && section.labelKey != nil
        let open = !collapsible || model.isSectionExpanded(section)
        VStack(alignment: .leading, spacing: 1) {
            if let labelKey = section.labelKey {
                SidebarSectionHeader(
                    title: model.strings.t(labelKey), collapsible: collapsible, isExpanded: open,
                    toggleLabel: model.strings.t(open ? "nav.hideSection" : "nav.showSection") + " "
                        + model.strings.t(labelKey)
                ) {
                    model.setSection(section.id, expanded: !open)
                }
            }
            if open { rows(section.items) }
        }
        .padding(.top, section.labelKey == nil ? 0 : 10)
    }

    /// `SidebarMenuButton`: 32 pt rows on a chip radius; the pill follows the route the screen reports.
    private func rows(_ items: [NavItem]) -> some View {
        ForEach(items) { item in
            let isActive = model.selectedItemURL == item.url
            let title = model.strings.t(item.titleKey)
            Button {
                if item.url != model.path { model.navigate(to: item.url) }
            } label: {
                HStack(spacing: 10) {
                    // VisionSymbol: a nav item may name one of Vision's own glyphs (the metals gold bar).
                    VisionSymbol(item.symbol, size: 14, weight: isActive ? .semibold : .regular)
                        .foregroundStyle(isActive ? theme.primary : theme.secondaryLabel)
                        .frame(width: 17, height: 17)
                    Text(title)
                        .font(.visionCallout)
                        .fontWeight(isActive ? .semibold : .regular)
                        .foregroundStyle(Color(token: theme.glass.foreground, opacity: isActive ? 1 : 0.88))
                        // Long titles (Dutch Portefeuillegeschiedenis importeren) wrap to a
                        // second line instead of truncating; single-line rows keep 32 pt.
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 4)
                    badgeView(item)
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(minHeight: 32)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(SidebarRowButtonStyle(isActive: isActive))
            // No hover tooltip here: the web shows "<title> · G X" only on the collapsed rail
            // (`TooltipContent hidden={state !== "collapsed"}`), see `NativeSidebarRail`.
            .accessibilityLabel(title)
            .accessibilityValue(badgeLabel(item))
            .accessibilityAddTraits(isActive ? .isSelected : [])
        }
    }

    /// Count pills share their shape with the compact rail.
    @ViewBuilder
    private func badgeView(_ item: NavItem) -> some View {
        let count = item.badge.map { model.badgeCount($0) } ?? 0
        if count > 0, let kind = item.badge { SidebarCountPill(count: count, kind: kind) }
    }

    private func badgeLabel(_ item: NavItem) -> String { model.sidebarBadgeLabel(item) }

    /// `layout.skipToContent`: first in keyboard order and shown only while focused, as the
    /// web's `sr-only focus:not-sr-only` link; it moves focus to the screen content.
    @ViewBuilder
    private var skipLink: some View {
        if let skipToContent {
            Button(model.strings.t(.layoutSkipToContent), action: skipToContent)
                .buttonStyle(.visionPrimary)
                .focused($skipFocused)
                .opacity(skipFocused ? 1 : 0)
                // Invisible, it must not take clicks meant for the search field below.
                .allowsHitTesting(skipFocused)
                .padding(.top, 6)
        }
    }

    /// AppSidebar's search field: opens the command palette (⌘K).
    private var searchField: some View {
        Button {
            model.openPalette()
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").frame(width: 17)
                // One line at any sidebar width: the hint truncates and the shortcut hides
                // before the text would wrap.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        Text(model.strings.t(.commandPaletteHint)).fixedSize()
                        Spacer(minLength: 4)
                        Text("⌘K").font(.visionCaption).foregroundStyle(theme.secondaryLabel).fixedSize()
                    }
                    Text(model.strings.t(.commandPaletteHint)).lineLimit(1).truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.visionCallout)
            .foregroundStyle(theme.secondaryLabel)
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.chip).fill(theme.foreground.opacity(0.06)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(model.strings.t(.commandPaletteOpenLabel))
    }

    /// AppSidebar's Vision logo button (`aria.toggleSidebar`): the app's icon and name; a
    /// click toggles the sidebar like the web logo does.
    private var brandButton: some View {
        Button {
            model.toggleSidebar()
        } label: {
            HStack(spacing: 10) {
                // The web logo: the Vision mark on a 28 pt primary-to-accent gradient chip.
                SidebarBrandChip().frame(width: 33)
                Text(verbatim: "Vision").font(.visionDisplayHeadline)
                    .foregroundStyle(Color(token: theme.glass.foreground))
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(model.strings.t(.ariaToggleSidebar))
        .accessibilityLabel(model.strings.t(.ariaToggleSidebar))
    }

    /// AppSidebar's header collapse button; ⌃⌘S and View › Toggle Sidebar bring it back.
    private var collapseButton: some View {
        Button {
            model.setSidebarVisible(false)
        } label: {
            Image(systemName: "sidebar.left")
                .foregroundStyle(theme.tertiaryLabel)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // No tooltip: the web button carries only its aria-label.
        .accessibilityLabel(model.strings.t(.ariaCollapseSidebar))
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 2) {
            Divider().padding(.bottom, 4)
            ForEach(NavigationRegistry.footerItems) { item in
                footerButton(
                    title: model.strings.t(item.titleKey), symbol: item.symbol,
                    isActive: model.selectedItemURL == item.url
                ) {
                    model.navigate(to: item.url)
                }
            }
            footerButton(
                title: model.strings.t(NavigationRegistry.settingsTitleKey), symbol: NavigationRegistry.settingsSymbol,
                isActive: false, updateReady: model.updates?.isUpdateReady ?? false
            ) {
                model.openSettings()
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 10)
    }

    private func footerButton(
        title: String, symbol: String, isActive: Bool, updateReady: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                VisionSymbol(symbol, size: 14, weight: isActive ? .semibold : .regular)
                    .frame(width: 17, height: 17)
                    .foregroundStyle(isActive ? theme.primary : theme.secondaryLabel)
                    .accessibilityHidden(true)
                Text(title).font(.visionCallout.weight(isActive ? .semibold : .regular))
                Spacer(minLength: 0)
                // The update-ready dot: `h-[7px] w-[7px] rounded-full bg-primary ml-auto`.
                if updateReady {
                    Circle().fill(theme.primary).frame(width: 7, height: 7).accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: 32)
            .padding(.horizontal, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(SidebarRowButtonStyle(isActive: isActive))
        .accessibilityValue(updateReady ? model.strings.t(.layoutUpdateReady) : "")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}

/// The modal overlay's share over the sidebar column while a page shows a dialog or sheet: the
/// same scrim and blur `VisionModalPresenter` puts over the screen (`.modal-overlay`, frosted with
/// Full effects or the enhanced tier), and the sidebar takes no clicks meanwhile.
private struct PageModalSidebarScrim: ViewModifier {
    let active: Bool
    @Environment(\.visionFullEffects) private var fullEffects
    @Environment(\.visionVisualEffects) private var visualEffects
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let frosted = fullEffects || visualEffects == .enhanced
        content
            .blur(radius: frosted && active ? CGFloat(DesignTokens.Overlay.blur) : 0)
            .overlay {
                Color(
                    token: theme.palette.background,
                    opacity: frosted ? DesignTokens.Overlay.scrimFrosted : DesignTokens.Overlay.scrim
                )
                .opacity(active ? 1 : 0)
                .allowsHitTesting(active)
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
            .disabled(active)
            .accessibilityHidden(active)
            .animation(
                reduceMotion ? nil : .visionCurve(DesignTokens.Ease.glide, duration: DesignTokens.Duration.normal),
                value: active)
    }
}

/// Hides the topbar while a page shows a dialog or sheet: the panel and its scrim run up to the
/// window's top edge underneath it.
private struct PageModalTopbarHiding: ViewModifier {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(active ? 0 : 1)
            .allowsHitTesting(!active)
            .accessibilityHidden(active)
            .animation(
                reduceMotion ? nil : .visionCurve(DesignTokens.Ease.glide, duration: DesignTokens.Duration.normal),
                value: active)
    }
}

/// A sidebar row's surface (`sidebarMenuButtonVariants`, sidebar.tsx): the emerald pill when
/// active (`data-[active=true]:bg-primary/[0.12]`, dark 0.16), otherwise `--foreground` at 0.06
/// under the pointer and 0.08 while pressed, eased over `Duration.fast` on `--ease-glide`.
struct SidebarRowButtonStyle: ButtonStyle {
    let isActive: Bool
    var cornerRadius: CGFloat = DesignTokens.Radius.chip

    func makeBody(configuration: Configuration) -> some View {
        SidebarRowSurface(
            isActive: isActive, isPressed: configuration.isPressed, cornerRadius: cornerRadius,
            label: configuration.label)
    }
}

private struct SidebarRowSurface<Label: View>: View {
    let isActive: Bool
    let isPressed: Bool
    let cornerRadius: CGFloat
    let label: Label
    @State private var hovering = false
    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let glass = theme.glass
        let fill: Color =
            isActive
            ? Color(token: glass.selection, opacity: glass.selectionOpacity)
            : Color(token: glass.foreground, opacity: isPressed ? 0.08 : hovering ? 0.06 : 0)
        label
            .background(RoundedRectangle(cornerRadius: cornerRadius).fill(fill))
            .onHover { hovering = $0 }
            .animation(
                reduceMotion ? nil : .visionCurve(DesignTokens.Ease.glide, duration: DesignTokens.Duration.fast),
                value: hovering)
    }
}

/// Keep the disclosure affordance visible for keyboard and pointer users.
private struct SidebarSectionHeader: View {
    let title: String
    let collapsible: Bool
    let isExpanded: Bool
    let toggleLabel: String
    let toggle: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false
    @Environment(\.visionTheme) private var theme

    var body: some View {
        let label = HStack(spacing: 4) {
            Text(title)
                .font(.visionCaption.weight(.medium))
                .foregroundStyle(theme.secondaryLabel)
                .lineLimit(1)
            Spacer(minLength: 4)
            if collapsible {
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(hovering ? theme.foreground : theme.secondaryLabel)
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .animation(VisionControlMetrics.fastTransition(reduceMotion: reduceMotion), value: isExpanded)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 24)
        .contentShape(Rectangle())
        if collapsible {
            Button(action: toggle) { label }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .accessibilityLabel(toggleLabel)
                .accessibilityAddTraits(.isHeader)
        } else {
            label.accessibilityAddTraits(.isHeader)
        }
    }
}

/// Hosts the native screen for a route and gives it the screen's keyboard shortcuts.
/// The detail column's `NavigationStack` (ADR-278): the sidebar section is the root, and a
/// drill-down (account detail, an import review, the table editor) is pushed onto it. The shell's
/// section history owns the path; the stack's own back asks the shell to pop.
struct NativeDetailStack: View {
    let model: NativeShellModel

    var body: some View {
        NavigationStack(path: path) {
            NativeScreenContainer(screen: model.destination.sectionRoot.screen, model: model)
                .navigationDestination(for: Destination.Drilldown.self) { drilldown in
                    NativeScreenContainer(screen: drilldown.destination.screen, model: model)
                }
        }
    }

    private var path: Binding<[Destination.Drilldown]> {
        Binding(
            get: { model.drilldownPath },
            set: { next in if next.isEmpty, !model.drilldownPath.isEmpty { model.popDrilldown() } })
    }
}

/// The shell's keyboard shortcuts (⌘K, ⌘/, G-sequences, history keys) for the views focus can
/// be in: the screen, the sidebar and the collapsed rail.
struct NativeShellKeyHandler: ViewModifier {
    let model: NativeShellModel

    func body(content: Content) -> some View {
        content.onKeyPress(phases: .down) { press in
            let modifiers = press.modifiers
            let handled = model.handleKey(
                press.characters, command: modifiers.contains(.command), control: modifiers.contains(.control),
                option: modifiers.contains(.option), shift: modifiers.contains(.shift),
                // A focused TextField or TextEditor edits through an NSText field editor.
                typing: NSApp.keyWindow?.firstResponder is NSText)
            return handled ? .handled : .ignored
        }
    }
}

struct NativeScreenContainer: View {
    let screen: NativeScreen
    let model: NativeShellModel
    @FocusState private var focused: Bool
    @Environment(\.visionTheme) private var theme

    var body: some View {
        content
            .environment(\.visionContainerOwnsFocus, focused)
            // PageTransition keys on the screen.
            .modifier(PageEntrance())
            .id(screen.path)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // The canvas behind the screen is `pageColumn`'s, so it outlives the screen.
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .modifier(NativeShellKeyHandler(model: model))
            .onAppear { focused = true }
            // `ElectronBridge`'s window-level drop: a CSV dropped anywhere on a native screen
            // (outside the import dropzones, which take their own drops) goes to the import
            // page, pre-filled. Other files are ignored.
            .dropDestination(for: URL.self) { urls, _ in
                guard let url = urls.first, url.isFileURL, url.pathExtension.lowercased() == "csv" else { return false }
                Task {
                    switch await ImportFile.read(url) {
                    case .success(let file): _ = model.openImportFile(file)
                    case .failure(let failure): model.imports.fileUnreadable(failure)
                    }
                }
                return true
            }
    }

    @ViewBuilder
    private var content: some View {
        switch screen {
        case .home:
            if let home = model.home { HomeView(model: home, shell: model) }
        case .statistics:
            if let statistics = model.statistics { StatisticsView(screens: statistics, shell: model) }
        case .tax:
            if let tax = model.tax { TaxOverviewView(screens: tax, shell: model) }
        case .portfolioTax:
            if let portfolio = model.portfolio, let tax = model.tax {
                PortfolioTaxView(model: portfolio.tax, tax: tax, shell: model, dataRevision: portfolio.dataRevision)
            }
        case .portfolioImport:
            if let imports = model.portfolioImports { PortfolioImportView(screens: imports, shell: model) }
        case .portfolioImportReview:
            if let imports = model.portfolioImports {
                PortfolioImportReviewView(model: imports.review, shell: model)
            }
        case .analysis:
            if let analysis = model.analysis {
                AnalysisWorkspaceView(model: analysis.workspace, workbench: analysis.workbench, shell: model)
            }
        case .analysisMonitors:
            if let monitors = model.analysisMonitors { AnalysisMonitorsView(model: monitors, shell: model) }
        case .researchHome, .researchMarkets, .researchMarketLookup, .researchWatchlist, .researchCompare:
            if let research = model.research {
                ResearchScreenView(screens: research, shell: model, screen: screen).id(screen.path)
            }
        case .researchForecast:
            if let forecast = model.researchForecast { ResearchForecastScreenView(screens: forecast, shell: model) }
        case .researchChartBuilder:
            if let charts = model.researchChartBuilder { ResearchChartBuilderScreenView(model: charts, shell: model) }
        case .researchDossiers:
            if let dossiers = model.researchDossiers { ResearchDossiersScreenView(model: dossiers, shell: model) }
        case .aiChat:
            if let aiChat = model.aiChat { AIChatScreenView(screens: aiChat, shell: model) }
        case .portfolio:
            if let portfolio = model.portfolio { PortfolioScreenView(screens: portfolio, shell: model) }
        case .portfolioHoldings(let page):
            if let portfolio = model.portfolio {
                PortfolioScreenView(screens: portfolio, shell: model, page: page)
            }
        case .rebalance:
            if let portfolio = model.portfolio {
                RebalanceView(model: portfolio.rebalance, shell: model)
                    .task(id: portfolio.dataRevision) {
                        guard case .rebalance(let draft) = model.destination else { return }
                        await portfolio.rebalance.load(draft: draft, settings: model.settings)
                    }
            }
        case .netWorth:
            if let portfolio = model.portfolio {
                NetWorthView(model: portfolio.netWorth, shell: model)
                    .task(id: portfolio.dataRevision) {
                        guard case .netWorth(let period) = model.destination else { return }
                        await portfolio.netWorth.load(
                            currency: model.settings.defaultCurrency, pageSize: model.settings.defaultPageSize,
                            period: period)
                    }
            }
        case .adminOverview:
            AdminOverviewView(model: model.admin.overview, shell: model)
        case .databaseMaintenance:
            DatabaseMaintenanceView(model: model.admin.database.maintenance, shell: model)
        case .tableEditor(let table):
            // The shell opens the table's editor when the route reports it.
            if let editor = model.admin.database.editor, editor.table == table {
                TableDataEditorView(model: editor, shell: model)
                    .id(table)
            }
        case .providerHealth:
            ProviderHealthView(model: model.admin.providers, shell: model)
        case .endpointLiveness:
            EndpointLivenessView(model: model.admin.endpoints, shell: model)
        case .exchangeRates:
            ExchangeRatesView(model: model.exchangeRates, shell: model)
        case .plannedPayments:
            PlannedPaymentsView(model: model.planned, shell: model)
        case .importExport:
            ImportExportView(model: model.imports, shell: model)
        case .importReview(let batchId):
            ImportReviewView(model: model.imports.review, importNotices: model.imports.importNotices, batchId: batchId, shell: model)
        case .transactions:
            TransactionsView(model: model.transactions, shell: model)
        case .owes:
            OwesView(model: model.owes, shell: model)
        case .accounts:
            AccountsView(model: model.accounts, shell: model)
        case .accountDetail(let id):
            AccountDetailView(model: model.accounts, shell: model, accountId: id)
                .id(id)
        case .categories:
            CategoriesView(model: model.categories, shell: model)
        case .recipients:
            RecipientsView(model: model.recipients, shell: model)
        }
    }
}

/// Lays its one subview out at `width` when set, pinned to the trailing edge, and otherwise
/// at the offered size. The same view type either way, so freezing never resets page state.
struct FrozenWidthLayout: Layout {
    var width: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let fitted = subview.sizeThatFits(
            width.map { ProposedViewSize(width: $0, height: proposal.height) } ?? proposal)
        return CGSize(width: proposal.width ?? fitted.width, height: proposal.height ?? fitted.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let subview = subviews.first else { return }
        let laidOut = width ?? bounds.width
        subview.place(
            at: CGPoint(x: bounds.maxX - laidOut, y: bounds.minY), anchor: .topLeading,
            proposal: ProposedViewSize(width: laidOut, height: bounds.height))
    }
}

/// The column's rectangle, 400 pt taller at each end: it clips sideways and lets the canvas and
/// page run up under the titlebar strip.
nonisolated struct ColumnSidewaysClip: Shape {
    func path(in rect: CGRect) -> Path {
        Path(rect.insetBy(dx: 0, dy: -400))
    }
}

/// Column widths read by the sidebar freeze; deliberately not observable.
final class ShellColumnWidths {
    var detail: CGFloat = 0
    var sidebar: CGFloat = 0
}

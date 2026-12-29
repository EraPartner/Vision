import SwiftUI
import VisionNativeCore

/// `PageHeader` of the admin pages: title and subtitle.
struct AdminPageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.visionTheme) var theme

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.visionLargeTitle)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.visionBody)
                    .foregroundStyle(theme.secondaryLabel)
            }
            Spacer(minLength: 0)
            trailing()
        }
    }
}

extension AdminPageHeader where Trailing == EmptyView {
    init(title: String, subtitle: String) {
        self.init(title: title, subtitle: subtitle) { EmptyView() }
    }
}

/// `Card`: the card background and border, with an optional status ring.
struct AdminCard<Content: View>: View {
    var padding: CGFloat = VisionPageLayout.compactInset
    var ring: Color?
    @ViewBuilder var content: () -> Content
    @Environment(\.visionTheme) var theme
    @Environment(\.adminCardIsSection) private var isSection

    var body: some View {
        // One card for all of the content: modifiers on a multi-view builder apply to each
        // view, which drew a separate card per child (Net worth's error showed three).
        let stack = VStack(alignment: .leading, spacing: 12) {
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        if isSection {
            // Inside an `AdminSectionedCard` the shared card draws the surface.
            stack
        } else {
            stack.visionCardBackground(stroke: ring)
        }
    }
}

extension EnvironmentValues {
    /// Set by `AdminSectionedCard`: an `AdminCard` inside draws no surface of its own.
    @Entry var adminCardIsSection = false
}

/// Several related cards as the sections of one card, divided by hairlines (#151): the
/// sections that render nothing leave no divider, and nothing at all leaves no card.
struct AdminSectionedCard<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        Group(subviews: content.environment(\.adminCardIsSection, true)) { sections in
            if !sections.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                        if index > 0 { VisionListDivider() }
                        section
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .visionCardBackground()
            }
        }
    }
}

/// The rounded icon square of the admin cards (`bg-primary/12 text-primary`).
struct AdminIconBadge: View {
    let symbol: String
    @Environment(\.visionTheme) var theme

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 17, weight: .medium))
            .foregroundStyle(theme.primary)
            .frame(width: 40, height: 40)
            .background(
                RoundedRectangle(cornerRadius: DesignTokens.Radius.control)
                    .fill(theme.primary.opacity(0.12))
            )
            .accessibilityHidden(true)
    }
}

/// A `Skeleton` bar.
struct SkeletonBar: View {
    let width: CGFloat?
    let height: CGFloat
    @Environment(\.visionTheme) var theme

    var body: some View {
        RoundedRectangle(cornerRadius: DesignTokens.Radius.chip)
            .fill(theme.muted)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .leading)
    }
}

/// A cold page load's placeholder in the shape of the first cards (the web pages' skeleton
/// cards): a hero card over a two-column grid, so the screen does not jump from a short spinner to
/// its full height. One accessible "loading" element, like Transactions' skeleton.
struct PageCardsSkeleton: View {
    let loadingLabel: String
    var heroHeight: CGFloat = 180
    var cardHeight: CGFloat = 240

    var body: some View {
        VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
            card(height: heroHeight)
            HStack(alignment: .top, spacing: VisionPageLayout.spacing) {
                card(height: cardHeight)
                card(height: cardHeight)
            }
            HStack(alignment: .top, spacing: VisionPageLayout.spacing) {
                card(height: cardHeight)
                card(height: cardHeight)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(loadingLabel)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private func card(height: CGFloat) -> some View {
        AdminCard {
            VStack(alignment: .leading, spacing: 10) {
                SkeletonBar(width: 140, height: 18)
                SkeletonBar(width: 96, height: 12)
                SkeletonBar(width: nil, height: max(0, height - 80))
            }
        }
    }
}

/// `AdminErrorState`: the screen's fallback title over the humanized error.
struct AdminErrorBanner: View {
    let state: AdminErrorState
    let strings: any Localizing
    @Environment(\.visionTheme) var theme

    var body: some View {
        let spoken = announcement
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "exclamationmark.triangle")
                .foregroundStyle(theme.destructive)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text(state.title).font(.headline)
                Text(state.body)
            }
            .foregroundStyle(theme.destructive)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                .fill(theme.destructive.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Radius.card)
                .strokeBorder(theme.destructive.opacity(0.4), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isStaticText)
        // `role="alert"`: the failure is announced when it appears or changes.
        .task(id: state) { AccessibilityNotification.Announcement(spoken).post() }
    }

    private var announcement: String { "\(state.title). \(state.body)" }
}

/// `toast.success` / `toast.error` at the bottom of a screen, with its description line.
struct NoticeBanner: View {
    let notice: ScreenNotice?
    let strings: any Localizing
    let clear: (Int) -> Void
    @Environment(\.visionTheme) var theme
    @Environment(\.nativeNoticeCenter) private var globalNotices

    var body: some View {
        if let notice, globalNotices?.contains(notice) != true {
            let title = strings.t(notice.key, notice.variables)
            VStack(alignment: .leading, spacing: 2) {
                Label(
                    title,
                    systemImage: notice.kind == .success ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                if let detail = notice.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                        .lineLimit(3)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .visionFloatingGlass(cornerRadius: DesignTokens.Radius.card)
            .foregroundStyle(notice.kind == .success ? theme.foreground : theme.destructive)
            .frame(maxWidth: 520)
            .padding(.bottom, 20)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .combine)
            .task(id: notice.id) {
                AccessibilityNotification.Announcement(title).post()
                try? await Task.sleep(for: .seconds(4))
                clear(notice.id)
            }
        }
    }
}

/// The scrolling page frame of the admin screens.
/// A page's history scroll restoration: the offset to restore (only on Back/Forward),
/// where to record it, and how to load more rows until the content can reach it.
struct NativeScrollRestoration {
    let target: @MainActor () -> Double?
    let record: @MainActor (Double) -> Void
    var isLoading: @MainActor () -> Bool = { false }
    var canGrow: @MainActor () -> Bool = { false }
    var grow: @MainActor () async -> Void = {}
}

/// Holds the scroll position outside the view's state. SwiftUI writes the position back on
/// every scrolled frame; with `@State` each write re-evaluated the screen and its content.
@MainActor
final class AdminScrollPositionBox {
    var value = ScrollPosition(edge: .top)
}

struct AdminPage<Content: View>: View {
    private let restoration: NativeScrollRestoration?
    /// A centred width cap, for the few web pages that set one (`max-w-7xl` on Import).
    private let maxWidth: CGFloat?
    private let content: () -> Content
    @Environment(\.visionTheme) var theme
    @State private var positionBox = AdminScrollPositionBox()
    /// Bumped after a programmatic scroll so the screen reads the box once.
    @State private var restoreTick = 0
    @State private var maximumOffset: CGFloat = 0
    @State private var isRestoring = true

    init(
        restoration: NativeScrollRestoration? = nil, maxWidth: CGFloat? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.restoration = restoration
        self.maxWidth = maxWidth
        self.content = content
    }

    var body: some View {
        // Read so the restore's `restoreTick` bump re-evaluates the screen once and applies the scroll.
        let _ = restoreTick
        ScrollView {
            VStack(alignment: .leading, spacing: VisionPageLayout.spacing) {
                content()
            }
            .visionPageContent(maxWidth: maxWidth ?? .infinity)
        }
        .scrollPosition(
            Binding(get: { positionBox.value }, set: { positionBox.value = $0 })
        )
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y
        } action: { _, offset in
            if let restoration, !isRestoring { restoration.record(Double(offset)) }
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            max(0, geometry.contentSize.height - geometry.containerSize.height)
        } action: { _, maximum in
            // Only the restore reads it; a lazy list re-estimating its height must not rebuild the screen.
            if isRestoring { maximumOffset = maximum }
        }
        .task { await restore() }
        .foregroundStyle(theme.foreground)
    }

    /// VirtualDataTable: Back/Forward returns to the entry's offset, loading further pages
    /// until the content is tall enough (bounded), then hands recording back to scrolling.
    private func restore() async {
        defer { isRestoring = false }
        guard let restoration, let target = restoration.target(), target > 0 else { return }
        for _ in 0..<80 {
            if maximumOffset >= CGFloat(target) { break }
            if !restoration.isLoading(), restoration.canGrow() {
                await restoration.grow()
            } else if !restoration.isLoading() {
                break
            }
            try? await Task.sleep(for: .milliseconds(50))
            if Task.isCancelled { return }
        }
        positionBox.value.scrollTo(y: min(CGFloat(target), maximumOffset))
        restoreTick += 1
    }
}

import SwiftUI
import VisionNativeCore

/// The marks and axes of a chart, built again only when `key` changes.
///
/// A hovered point, a dragged range and the focus ring run the body of the chart's view again, and
/// a `Chart` built there lays out every mark once more although none of them moved: its content is
/// a closure, which SwiftUI cannot compare. `key` names everything that `content` takes from the
/// view around it, so what the pointer changes must not be read in `content`. What `content` reads
/// from an observable model is followed as in any body.
///
/// `chartOverlay` goes on the steady chart, not in it: the overlay follows the pointer.
struct SteadyChart<Key: Equatable & Sendable, Content: View>: View, Equatable {
    let key: Key
    @ViewBuilder let content: () -> Content

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.key == rhs.key }

    var body: some View { content() }
}

/// What the look of every chart depends on besides its data.
nonisolated struct ChartLook: Equatable, Sendable {
    let theme: ThemeSelection
    let isPrintReport: Bool
    let settings: NativeAppSettings
    let hidesBalances: Bool

    /// Read in a body, so a change of the theme or of "Hide balances" draws the chart again.
    @MainActor init(_ theme: VisionTheme, _ settings: NativeAppSettings) {
        self.theme = theme.selection
        isPrintReport = theme.isPrintReport
        self.settings = settings
        hidesBalances = BalancePrivacy.isHidden
    }
}

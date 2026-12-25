public import CoreGraphics

/// Folds the sidebar to its icons while the window is too narrow to hold it beside a page, as when
/// it is tiled to half of a MacBook's screen, and brings it back once there is room again.
public struct NarrowWindowSidebar: Sendable {
    /// The narrowest window that shows the whole sidebar.
    public static let openWidth: CGFloat = 800
    private var isNarrow = false
    private var isFolded = false

    public init() {}

    /// Whether the sidebar has to show or hide at this window width; nil when it stays as it is.
    /// A sidebar opened or closed by hand is left alone until the window crosses the width again.
    public mutating func change(width: CGFloat, isVisible: Bool) -> Bool? {
        let narrow = width < Self.openWidth
        guard narrow != isNarrow else { return nil }
        isNarrow = narrow
        guard narrow else {
            defer { isFolded = false }
            return isFolded && !isVisible ? true : nil
        }
        isFolded = isVisible
        return isVisible ? false : nil
    }
}

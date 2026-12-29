import Foundation

/// The colours of the native shell, from the design tokens of the active theme: the sidebar's rows
/// (components/ui/sidebar.tsx) and what lies under the page.
public struct ShellGlass: Equatable, Sendable {
    /// `--sidebar-background`: the sidebar's fill on the Reduced tier, elsewhere it is Liquid Glass.
    public let sidebarTop: HSLColor
    /// `data-[active=true]:bg-primary/[0.12]`, dark `/[0.16]`: the active row's pill.
    public let selection: HSLColor
    public let selectionOpacity: Double
    public let foreground: HSLColor
    /// `--background` under the page.
    public let detailTint: HSLColor

    public init(selection theme: ThemeSelection) {
        let palette = theme.palette
        sidebarTop = palette.sidebarBackground
        selection = theme.primary
        selectionOpacity = theme.appearance == .dark ? 0.16 : 0.12
        foreground = palette.sidebarForeground
        detailTint = palette.background
    }
}

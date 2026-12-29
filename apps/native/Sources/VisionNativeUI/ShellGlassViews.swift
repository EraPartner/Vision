import AppKit
import SwiftUI
import VisionNativeCore

private struct VisionVisualEffectsKey: EnvironmentKey {
    static let defaultValue = VisualEffects.standard
}

extension EnvironmentValues {
    /// The effective tier after the settings model applies the display-size cap.
    var visionVisualEffects: VisualEffects {
        get { self[VisionVisualEffectsKey.self] }
        set { self[VisionVisualEffectsKey.self] = newValue }
    }
}

/// The open sidebar is the system's own Liquid Glass, which `NavigationSplitView` floats over the
/// page, so nothing is painted over it (ADR-308). The Reduced tier wants no translucency and fills it;
/// Reduce Transparency and Increase Contrast are the system's to answer.
struct SidebarFill: View {
    @Environment(\.visionTheme) private var theme
    @Environment(\.visionVisualEffects) private var visualEffects

    var body: some View {
        if visualEffects == .reduced {
            Color(token: theme.glass.sidebarTop).ignoresSafeArea().accessibilityHidden(true)
        }
    }
}

/// The detail column: the opaque page background under the aurora on every tier. The web's
/// Enhanced tier lets the desktop show through (`html.electron-mac.vibrancy body` at 0.72); the
/// Swift app keeps one background colour across performance profiles (Tor, 2026-11-14), so
/// the tiers differ only in their effects.
struct DetailGlassBackground: View {
    @Environment(\.visionTheme) var theme

    var body: some View {
        ZStack {
            Color(token: theme.glass.detailTint)
            AuroraCanvas()
        }
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}

/// Gives the hosting window the theme's appearance (the web follows its own theme, not macOS),
/// so system materials, scrollers and menus in the window match the app theme. Without it a
/// dialog's `Material` follows the macOS appearance: light glass over a dark theme.
struct WindowAppearanceSync: NSViewRepresentable {
    let isDark: Bool

    func makeNSView(context: Context) -> NSView {
        let view = WindowAppearanceView()
        view.isDark = isDark
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        (view as? WindowAppearanceView)?.isDark = isDark
    }
}

private final class WindowAppearanceView: NSView {
    var isDark = false {
        didSet { apply() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        apply()
    }

    private func apply() {
        guard let window else { return }
        let name: NSAppearance.Name = isDark ? .darkAqua : .aqua
        if window.appearance?.name != name { window.appearance = NSAppearance(named: name) }
    }
}

public import SwiftUI
import VisionNativeCore

extension EnvironmentValues {
    /// `AppSettings.fullEffects` (`:root.fx-full`, components/layout/VisualEffectsController.tsx;
    /// `useFullEffects`, hooks/useVisualEffectsTier.ts): restores the effects ADR-244 removed
    /// to save GPU work. Off by default; the shell sets it.
    @Entry public var visionFullEffects: Bool = false
}

/// Which web rule a text halo follows.
public enum CanvasTextHaloScope: Sendable {
    /// `PageHeader`'s title and subtitle: the single halo in dark mode always
    /// (`.dark .page-header-title`, index.css), the double halo under Full effects.
    case pageHeader
    /// `PageHeader`'s subtitle and other body text on the canvas: the single 8 pt halo in dark
    /// mode (`.dark .page-header-subtitle`, and `.dark.fx-full .canvas-text :is(p, span, div)`
    /// under Full effects, where the wide pass is kept for headings only; ADR-255).
    case pageSubtitle
    /// Other headings and `.canvas-text`: the double halo, only under Full effects
    /// (`.dark.fx-full h1, h2, h3, .font-display, .canvas-text`, index.css).
    case canvasText
}

/// The dark-mode `text-shadow` in `--background` that keeps text legible over the aurora
/// (index.css "Canvas-text legibility guarantee" and `.dark.fx-full h1`). Light mode needs none.
public struct VisionCanvasTextHalo: ViewModifier, Sendable {
    public let scope: CanvasTextHaloScope
    @Environment(\.visionTheme) private var theme
    @Environment(\.visionFullEffects) private var fullEffects

    public init(scope: CanvasTextHaloScope) {
        self.scope = scope
    }

    @ViewBuilder
    public func body(content: Content) -> some View {
        if theme.isDark { halo(around: content).asOnePicture(margin: 24) } else { content }
    }

    @ViewBuilder
    private func halo(around content: Content) -> some View {
        let inner = DesignTokens.Halo.fullInner
        let outer = DesignTokens.Halo.fullOuter
        let single = DesignTokens.Halo.single
        if scope == .pageSubtitle {
            let body = fullEffects ? DesignTokens.Halo.fullBody : single
            content.shadow(color: color(body), radius: body.blur / 2, x: body.x, y: body.y)
        } else if fullEffects {
            content
                .shadow(color: color(inner), radius: inner.blur / 2, x: inner.x, y: inner.y)
                .shadow(color: color(outer), radius: outer.blur / 2, x: outer.x, y: outer.y)
        } else if scope == .pageHeader {
            content.shadow(color: color(single), radius: single.blur / 2, x: single.x, y: single.y)
        } else {
            content
        }
    }

    private func color(_ layer: ShadowLayer) -> Color {
        Color(token: theme.selection.color(layer.color), opacity: layer.alpha)
    }
}

extension View {
    /// The canvas-text halo of `scope` (see `VisionCanvasTextHalo`).
    public func visionCanvasTextHalo(_ scope: CanvasTextHaloScope = .pageHeader) -> some View {
        modifier(VisionCanvasTextHalo(scope: scope))
    }
}

public import SwiftUI
public import VisionNativeCore

/// Apple's Liquid Glass behind what floats over the page: dialogs, side sheets, notices, dropdown lists
/// and the icon rail (ADR-308). It has no tint, because Apple keeps colour on glass for emphasis, and
/// it is not for content such as cards. The system answers Reduce Transparency and Increase
/// Contrast; the Reduced tier wants no translucency and gets a solid card.
private struct VisionFloatingGlass<S: InsettableShape>: ViewModifier {
    let shape: S

    @Environment(\.visionTheme) private var theme
    @Environment(\.visionVisualEffects) private var visualEffects

    func body(content: Content) -> some View {
        let isSolid = visualEffects == .reduced
        // One structure for both, so a changed setting does not rebuild the content.
        content
            .background {
                if isSolid {
                    shape.fill(theme.fill(theme.card, elevation: DesignTokens.Elevation.level3))
                        .overlay(shape.strokeBorder(theme.border, lineWidth: 1))
                }
            }
            .glassEffect(isSolid ? .identity : .regular, in: shape)
    }
}

extension View {
    /// Puts the view on Liquid Glass in `shape`. It comes after every modifier that changes how the
    /// view looks.
    func visionFloatingGlass(in shape: some InsettableShape) -> some View {
        modifier(VisionFloatingGlass(shape: shape))
    }

    func visionFloatingGlass(cornerRadius: CGFloat = DesignTokens.Radius.card) -> some View {
        visionFloatingGlass(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension Animation {
    /// A web spring (`DesignTokens.Spring`) with the physics of `lib/motion.ts`. Views skip it
    /// under Reduce Motion.
    nonisolated public static func visionSpring(_ spring: SpringToken) -> Animation {
        .interpolatingSpring(mass: spring.mass, stiffness: spring.stiffness, damping: spring.damping)
    }

    /// A web easing (`DesignTokens.Ease`) over `duration` seconds.
    nonisolated public static func visionCurve(_ curve: BezierCurve, duration: Double) -> Animation {
        .timingCurve(curve.x1, curve.y1, curve.x2, curve.y2, duration: duration)
    }
}

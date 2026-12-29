public import SwiftUI
public import VisionNativeCore

/// A web glass material (`glass-thin`, `-regular`, `-thick`, `-chrome`, `-elevated`, index.css)
/// drawn as a view: a system `Material` backdrop under the recipe's gradient fill, the elevation's
/// inset highlight, the 1 pt border and the drop shadows, all from `GlassMaterialSpec` and the
/// active theme. Use it as a `background`:
///
///     content.background(VisionGlassSurface(material: .thick, cornerRadius: DesignTokens.Overlay.dialogRadius))
///
/// - Reduce Transparency replaces the material and gradient with `--card` at
///   `DesignTokens.Glass.reducedTransparencyOpacity` and keeps border and shadows, like the
///   `prefers-reduced-transparency: reduce` block of index.css.
/// - Increase Contrast swaps the border for `--foreground` at
///   `DesignTokens.Glass.highContrastBorderAlpha` (`prefers-contrast: more`).
/// - Print reports keep a flat white card with a hairline, as `VisionCardBackground` does.
///
/// Approximations, because SwiftUI has no CSS backdrop filter or shadow spread: the backdrop is the
/// system material nearest the recipe's blur (thin, regular, thick) and does not apply the
/// recipe's saturation; CSS shadow blur maps to a SwiftUI radius of half the blur; the negative
/// spread of the ambient layers is not applied; and each drop shadow is cast by the surface drawn
/// so far, so stacked layers add a little to each other.
public struct VisionGlassSurface: View, Sendable {
    public let material: GlassMaterialSpec
    public let cornerRadius: CGFloat

    @Environment(\.visionTheme) private var theme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.visionVisualEffects) private var visualEffects
    /// `prefers-reduced-transparency` or the reduced tier (`:root.fx-reduced .glass-*`): `--card`.
    private var opaque: Bool { reduceTransparency || visualEffects == .reduced }
    @Environment(\.colorSchemeContrast) private var contrast

    public init(material: GlassMaterialSpec, cornerRadius: CGFloat = DesignTokens.Radius.card) {
        self.material = material
        self.cornerRadius = cornerRadius
    }

    public var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if theme.isPrintReport {
            shape.fill(theme.card).overlay(shape.strokeBorder(theme.border, lineWidth: 1))
        } else {
            glass(shape)
        }
    }

    private func glass(_ shape: RoundedRectangle) -> some View {
        let recipe = material.appearance(isDark: theme.isDark)
        let insets = recipe.shadows.filter { $0.inset }
        let drops = recipe.shadows.filter { !$0.inset }
        return base(shape, recipe: recipe)
            .overlay {
                ForEach(0..<insets.count, id: \.self) { index in
                    insetEdge(shape, layer: insets[index])
                }
            }
            .overlay(shape.strokeBorder(borderColor(recipe), lineWidth: 1))
            .modifier(DropShadows(layers: drops.map(dropShadow)))
    }

    @ViewBuilder
    private func base(_ shape: RoundedRectangle, recipe: GlassAppearance) -> some View {
        if opaque {
            shape.fill(Color(token: theme.palette.card, opacity: DesignTokens.Glass.reducedTransparencyOpacity))
        } else {
            shape
                .fill(backdrop)
                .overlay(
                    shape.fill(
                        LinearGradient(
                            stops: recipe.fill.stops.map {
                                Gradient.Stop(color: color($0.color, $0.alpha), location: $0.location)
                            },
                            startPoint: recipe.fill.startPoint, endPoint: recipe.fill.endPoint)))
        }
    }

    /// An inset `0 Ypx 0` highlight or hairline: a 1 pt edge on the side the offset points from,
    /// fading out over the first eighth of the surface (as `VisionCardBackground`'s embossed edge).
    private func insetEdge(_ shape: RoundedRectangle, layer: ShadowLayer) -> some View {
        let edge = color(layer.color, layer.alpha)
        let fromTop = layer.y >= 0
        return shape.strokeBorder(
            LinearGradient(
                stops: [
                    Gradient.Stop(color: edge, location: 0),
                    Gradient.Stop(color: edge.opacity(0), location: 0.12),
                ],
                startPoint: fromTop ? .top : .bottom, endPoint: fromTop ? .bottom : .top),
            lineWidth: max(abs(layer.y), 1))
    }

    private func dropShadow(_ layer: ShadowLayer) -> DropShadows.Layer {
        DropShadows.Layer(
            color: color(layer.color, layer.alpha), radius: layer.blur / 2, x: layer.x, y: layer.y)
    }

    private func borderColor(_ recipe: GlassAppearance) -> Color {
        contrast == .increased
            ? color(.foreground, DesignTokens.Glass.highContrastBorderAlpha)
            : color(recipe.border.color, recipe.border.alpha)
    }

    private func color(_ role: ThemeColorRole, _ alpha: Double) -> Color {
        Color(token: theme.selection.color(role), opacity: alpha)
    }

    /// The system material nearest the recipe's blur: thin up to `Glass.thinBlur`, regular up to
    /// the chrome blur, thick above.
    private var backdrop: Material {
        if material.blur <= DesignTokens.Glass.thinBlur { return .thinMaterial }
        if material.blur <= DesignTokens.Glass.chromeBlur { return .regularMaterial }
        return .thickMaterial
    }
}

/// Liquid Glass behind a control or message that floats over the page: notices and the Command
/// Palette (ADR-308). It has no tint, because Apple keeps colour on glass for emphasis, and it is not
/// for content such as cards and chart readouts, which keep `VisionGlassSurface`. Reduce
/// Transparency, Increase Contrast, the Reduced tier and print reports get that surface too.
private struct VisionFloatingGlass: ViewModifier {
    let cornerRadius: CGFloat
    let isLiquid: Bool

    @Environment(\.visionTheme) private var theme
    @Environment(\.visionVisualEffects) private var visualEffects
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let drawsGlass =
            isLiquid && !theme.isPrintReport && !reduceTransparency && visualEffects != .reduced
            && contrast != .increased
        // One structure for both, so a changed setting does not rebuild the content.
        content
            .background { if !drawsGlass { VisionGlassSurface(material: .thick, cornerRadius: cornerRadius) } }
            .glassEffect(
                drawsGlass ? .regular : .identity, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension View {
    /// Puts the view on Liquid Glass, or on Vision's own thick surface where glass is not wanted.
    /// It comes after every modifier that changes how the view looks.
    func visionFloatingGlass(cornerRadius: CGFloat, isLiquid: Bool = true) -> some View {
        modifier(VisionFloatingGlass(cornerRadius: cornerRadius, isLiquid: isLiquid))
    }
}

/// Casts the drop shadows of an elevation or a glass recipe, one `.shadow` per layer. Every token
/// has one or two; `DesignTokensShadowTests` fails when one gets more than this draws.
struct DropShadows: ViewModifier {
    struct Layer {
        let color: Color
        let radius: Double
        let x: Double
        let y: Double
    }

    let layers: [Layer]

    func body(content: Content) -> some View {
        switch layers.count {
        case 0: content
        case 1: cast(layers[0], by: content)
        default: cast(layers[1], by: cast(layers[0], by: content))
        }
    }

    private func cast(_ layer: Layer, by view: some View) -> some View {
        view.shadow(color: layer.color, radius: layer.radius, x: layer.x, y: layer.y)
    }
}

extension GlassGradient {
    /// The CSS gradient line of `angle` for a box: from the corner or edge midpoint the angle
    /// points away from to the one it points to.
    fileprivate var unitVector: (x: Double, y: Double) {
        let radians = angle * Double.pi / 180
        let dx = sin(radians)
        let dy = -cos(radians)
        let scale = max(abs(dx), abs(dy))
        return (dx / scale, dy / scale)
    }

    fileprivate var startPoint: UnitPoint {
        UnitPoint(x: 0.5 - unitVector.x / 2, y: 0.5 - unitVector.y / 2)
    }

    fileprivate var endPoint: UnitPoint {
        UnitPoint(x: 0.5 + unitVector.x / 2, y: 0.5 + unitVector.y / 2)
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

import Foundation

/// A gradient stop of a glass recipe: a theme colour at an alpha, `hsl(var(--glass-x) / alpha) location`.
public struct GlassStop: Equatable, Sendable {
    public let color: ThemeColorRole
    public let alpha: Double
    /// Position along the gradient line, 0 to 1.
    public let location: Double

    public init(_ color: ThemeColorRole, _ alpha: Double, at location: Double) {
        self.color = color
        self.alpha = alpha
        self.location = location
    }
}

/// A CSS `linear-gradient(angle, stops...)`.
public struct GlassGradient: Equatable, Sendable {
    /// CSS degrees: 0 points up, 90 right, 180 down (`to bottom`), 135 towards the bottom right.
    public let angle: Double
    public let stops: [GlassStop]

    public init(angle: Double, stops: [GlassStop]) {
        self.angle = angle
        self.stops = stops
    }
}

/// One appearance (light or dark) of a glass material: its fill, border and shadows.
public struct GlassAppearance: Equatable, Sendable {
    public let fill: GlassGradient
    /// The 1px border: `border: 1px solid hsl(role / alpha)`.
    public let border: GlassStop
    /// The material's box-shadow layers, an inset highlight first (see `DesignTokens.Elevation`).
    public let shadows: [ShadowLayer]

    public init(fill: GlassGradient, border: GlassStop, shadows: [ShadowLayer]) {
        self.fill = fill
        self.border = border
        self.shadows = shadows
    }
}

/// The paint of a card as data (apps/frontend/src/index.css, `.glass-regular`): the gradient fill,
/// border and elevation per appearance. Colours are theme roles, so every theme variant keeps its
/// own hue. It is paint and not glass: what floats over the page is Liquid Glass (ADR-308).
public struct GlassMaterialSpec: Equatable, Sendable {
    public let light: GlassAppearance
    public let dark: GlassAppearance

    public init(light: GlassAppearance, dark: GlassAppearance) {
        self.light = light
        self.dark = dark
    }

    public func appearance(isDark: Bool) -> GlassAppearance { isDark ? dark : light }
}

extension GlassMaterialSpec {
    /// `.glass-regular` (index.css): the Card.
    public static let regular = GlassMaterialSpec(
        light: GlassAppearance(
            fill: GlassGradient(
                angle: 135,
                stops: [
                    GlassStop(.highlight, 0.38, at: 0), GlassStop(.surface, 0.7, at: 0.42),
                    GlassStop(.surface, 0.52, at: 1),
                ]),
            border: GlassStop(.border, 0.1, at: 0),
            shadows: DesignTokens.Elevation.level2.light),
        dark: GlassAppearance(
            fill: GlassGradient(
                angle: 135,
                stops: [
                    GlassStop(.highlight, 0.04, at: 0), GlassStop(.surface, 0.78, at: 0.42),
                    GlassStop(.surfaceDeep, 0.9, at: 1),
                ]),
            border: GlassStop(.border, 0.08, at: 0),
            shadows: DesignTokens.Elevation.level2.dark))
}

extension ThemePalette {
    /// The palette colour a shadow or gradient stop names.
    public func color(_ role: ThemeColorRole) -> HSLColor {
        switch role {
        case .highlight: return glassHighlight
        case .shadow: return glassShadow
        case .surface: return glassSurface
        case .surfaceSoft: return glassSurfaceSoft
        case .surfaceDeep: return glassSurfaceDeep
        case .tint: return glassTint
        case .border: return glassBorder
        case .sidebarBackground: return sidebarBackground
        case .sidebarBorder: return sidebarBorder
        case .background: return background
        case .foreground: return foreground
        case .primary: return primary
        }
    }
}

extension ThemeSelection {
    /// The colour a shadow or gradient stop names; `primary` follows the system accent override.
    public func color(_ role: ThemeColorRole) -> HSLColor {
        role == .primary ? primary : palette.color(role)
    }
}

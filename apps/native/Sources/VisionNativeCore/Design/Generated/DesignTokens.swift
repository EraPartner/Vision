// Hand-maintained Swift source (ADR-280). It was once generated from styles/tokens.css, styles/skin-v2.css and styles/themes.ts;
// that generator is gone and this file is now the source of truth: edit it directly.

import Foundation

/// `ThemeVariant` in apps/frontend/src/styles/themes.ts.
public enum ThemeVariant: String, CaseIterable, Sendable {
    case `default` = "default"
    case dracula = "dracula"
    case solarized = "solarized"
    case nord = "nord"
    case highContrast = "high-contrast"
}

/// The resolved light or dark theme (`Theme` in the web app).
public enum ThemeAppearance: String, CaseIterable, Sendable {
    case light
    case dark
}

/// One theme variant in one appearance: the CSS custom properties of the web app.
public struct ThemePalette: Equatable, Sendable {
    /// `--background`
    public let background: HSLColor
    /// `--foreground`
    public let foreground: HSLColor
    /// `--card`
    public let card: HSLColor
    /// `--card-foreground`
    public let cardForeground: HSLColor
    /// `--popover`
    public let popover: HSLColor
    /// `--popover-foreground`
    public let popoverForeground: HSLColor
    /// `--muted`
    public let muted: HSLColor
    /// `--muted-foreground`
    public let mutedForeground: HSLColor
    /// `--secondary`
    public let secondary: HSLColor
    /// `--secondary-foreground`
    public let secondaryForeground: HSLColor
    /// `--border`
    public let border: HSLColor
    /// `--input`
    public let input: HSLColor
    /// `--primary`
    public let primary: HSLColor
    /// `--primary-foreground`
    public let primaryForeground: HSLColor
    /// `--accent`
    public let accent: HSLColor
    /// `--accent-foreground`
    public let accentForeground: HSLColor
    /// `--ring`
    public let ring: HSLColor
    /// `--destructive`
    public let destructive: HSLColor
    /// `--destructive-foreground`
    public let destructiveForeground: HSLColor
    /// `--success`
    public let success: HSLColor
    /// `--info`
    public let info: HSLColor
    /// `--warning`
    public let warning: HSLColor
    /// `--expense`
    public let expense: HSLColor
    /// `--chart-1`
    public let chart1: HSLColor
    /// `--chart-2`
    public let chart2: HSLColor
    /// `--chart-3`
    public let chart3: HSLColor
    /// `--chart-4`
    public let chart4: HSLColor
    /// `--chart-5`
    public let chart5: HSLColor
    /// `--chart-6`
    public let chart6: HSLColor
    /// `--chart-7`
    public let chart7: HSLColor
    /// `--chart-8`
    public let chart8: HSLColor
    /// `--sidebar-background`
    public let sidebarBackground: HSLColor
    /// `--sidebar-foreground`
    public let sidebarForeground: HSLColor
    /// `--sidebar-primary`
    public let sidebarPrimary: HSLColor
    /// `--sidebar-primary-foreground`
    public let sidebarPrimaryForeground: HSLColor
    /// `--sidebar-accent`
    public let sidebarAccent: HSLColor
    /// `--sidebar-accent-foreground`
    public let sidebarAccentForeground: HSLColor
    /// `--sidebar-border`
    public let sidebarBorder: HSLColor
    /// `--sidebar-ring`
    public let sidebarRing: HSLColor
    /// `--glass-surface`
    public let glassSurface: HSLColor
    /// `--glass-surface-soft`
    public let glassSurfaceSoft: HSLColor
    /// `--glass-surface-deep`
    public let glassSurfaceDeep: HSLColor
    /// `--glass-border`
    public let glassBorder: HSLColor
    /// `--glass-highlight`
    public let glassHighlight: HSLColor
    /// `--glass-shadow`
    public let glassShadow: HSLColor
    /// `--glass-tint`
    public let glassTint: HSLColor
    /// `--label-secondary-alpha`
    public let labelSecondaryAlpha: Double
    /// `--label-tertiary-alpha`
    public let labelTertiaryAlpha: Double
    /// `--label-quaternary-alpha`
    public let labelQuaternaryAlpha: Double
    /// `--focus-ring-alpha`
    public let focusRingAlpha: Double
    /// `--gain` without the colorblind skin (gold).
    public let gain: HSLColor
    /// `--loss` without the colorblind skin (red).
    public let loss: HSLColor
    /// `--gain` with the colorblind-safe skin (`.skin-v2`).
    public let colorblindGain: HSLColor
    /// `--loss` with the colorblind-safe skin (`.skin-v2`).
    public let colorblindLoss: HSLColor
}

/// A value that differs between the light and dark appearance (`:root` and `.dark` in tokens.css).
public struct AppearanceValue<Value: Equatable & Sendable>: Equatable, Sendable {
    public let light: Value
    public let dark: Value

    public init(light: Value, dark: Value) {
        self.light = light
        self.dark = dark
    }

    public func value(isDark: Bool) -> Value { isDark ? dark : light }
}

/// A CSS `cubic-bezier(x1, y1, x2, y2)` easing curve.
public struct BezierCurve: Equatable, Sendable {
    public let x1: Double
    public let y1: Double
    public let x2: Double
    public let y2: Double

    public init(x1: Double, y1: Double, x2: Double, y2: Double) {
        self.x1 = x1
        self.y1 = y1
        self.x2 = x2
        self.y2 = y2
    }
}

/// A damped spring: the physical parameters of `lib/motion.ts` (`springs`), the CSS `linear()`
/// samples that tokens.css derives from them and the settle time that goes with the samples.
public struct SpringToken: Equatable, Sendable {
    public let mass: Double
    public let stiffness: Double
    public let damping: Double
    /// Seconds until the spring has settled (`--spring-<name>-duration`).
    public let settleDuration: Double
    /// The 41 samples of the spring's step response over `settleDuration`, from 0 to 1.
    public let samples: [Double]

    public init(mass: Double, stiffness: Double, damping: Double, settleDuration: Double, samples: [Double]) {
        self.mass = mass
        self.stiffness = stiffness
        self.damping = damping
        self.settleDuration = settleDuration
        self.samples = samples
    }
}

/// The theme colour a shadow or gradient stop is drawn in. The hue comes from the active
/// `ThemePalette` (see `ThemePalette.color(_:)`), so theme variants keep their own shadow hue.
public enum ThemeColorRole: String, CaseIterable, Sendable {
    case highlight
    case shadow
    case surface
    case surfaceSoft
    case surfaceDeep
    case tint
    case border
    case sidebarBackground
    case sidebarBorder
    case background
    case foreground
    case primary
}

/// One layer of a CSS `box-shadow` or `text-shadow`: `[inset] x y blur spread hsl(role / alpha)`,
/// in points (CSS blur is about twice SwiftUI's shadow radius).
public struct ShadowLayer: Equatable, Sendable {
    public let color: ThemeColorRole
    public let alpha: Double
    public let x: Double
    public let y: Double
    public let blur: Double
    public let spread: Double
    public let inset: Bool

    public init(color: ThemeColorRole, alpha: Double, x: Double, y: Double, blur: Double, spread: Double, inset: Bool) {
        self.color = color
        self.alpha = alpha
        self.x = x
        self.y = y
        self.blur = blur
        self.spread = spread
        self.inset = inset
    }
}

/// The face of a type role: `--font-display` (Fraunces) or `--font-body` (Inter).
public enum TypeFace: String, Sendable {
    case display
    case body
}

/// A `type-*` role of the web's type ramp: size and line height in points, tracking in em.
public struct TypeStyle: Equatable, Sendable {
    public let face: TypeFace
    public let size: Double
    public let lineHeight: Double
    public let weight: Int
    /// `letter-spacing` in em; multiply by `size` for points.
    public let tracking: Double

    public init(face: TypeFace, size: Double, lineHeight: Double, weight: Int, tracking: Double) {
        self.face = face
        self.size = size
        self.lineHeight = lineHeight
        self.weight = weight
        self.tracking = tracking
    }
}

public enum DesignTokens {
    public static func palette(_ variant: ThemeVariant, _ appearance: ThemeAppearance) -> ThemePalette {
        switch (variant, appearance) {
        case (.default, .light): return defaultLight
        case (.default, .dark): return defaultDark
        case (.dracula, .light): return draculaLight
        case (.dracula, .dark): return draculaDark
        case (.solarized, .light): return solarizedLight
        case (.solarized, .dark): return solarizedDark
        case (.nord, .light): return nordLight
        case (.nord, .dark): return nordDark
        case (.highContrast, .light): return highContrastLight
        case (.highContrast, .dark): return highContrastDark
        }
    }

    /// `--label-primary-alpha`
    public static let labelPrimaryAlpha: Double = 1

    /// Corner radii in points (1rem = 16pt).
    public enum Radius {
        /// `--radius`
        public static let base: Double = 10
        /// `--radius-chip`
        public static let chip: Double = 6
        /// `--radius-control`
        public static let control: Double = 10
        /// `--radius-card`
        public static let card: Double = 14
        /// `--radius-sheet`
        public static let sheet: Double = 22
        /// `rounded-lg`: `--radius` (tailwind.config.ts borderRadius.lg).
        public static let lg: Double = 10
        /// `rounded-md`: `--radius` - 2px (tailwind.config.ts borderRadius.md).
        public static let md: Double = 8
        /// `rounded-sm`: `--radius` - 4px (tailwind.config.ts borderRadius.sm).
        public static let sm: Double = 6
        /// `rounded-xl`: `--radius` + 4px (tailwind.config.ts borderRadius.xl).
        public static let xl: Double = 14
        /// `rounded-2xl`: `--radius` + 10px (tailwind.config.ts borderRadius.2xl).
        public static let x2l: Double = 20
    }

    /// Motion durations in seconds.
    public enum Duration {
        /// `--duration-fast`
        public static let fast: Double = 0.15
        /// `--duration-normal`
        public static let normal: Double = 0.26
        /// `--duration-slow`
        public static let slow: Double = 0.42
        /// `--duration-press`
        public static let press: Double = 0.09
        /// `--duration-dismiss`
        public static let dismiss: Double = 0.2
        /// `--duration-reveal`
        public static let reveal: Double = 0.6
    }

    /// Font families, most preferred first.
    public enum FontFamily {
        /// `--font-display`
        public static let display = ["Fraunces", "Iowan Old Style", "Palatino", "Georgia", "serif"]
        /// `--font-body`
        public static let body = ["Inter", "-apple-system", "BlinkMacSystemFont", "SF Pro Text", "Segoe UI", "system-ui", "sans-serif"]
        /// `--font-mono`
        public static let mono = ["SF Mono", "JetBrains Mono", "Menlo", "Consolas", "monospace"]
    }

    /// Easing curves (cubic-bezier control points).
    public enum Ease {
        /// `--ease-glide`
        public static let glide = BezierCurve(x1: 0.32, y1: 0.72, x2: 0, y2: 1)
        /// `--ease-out-expo`
        public static let outExpo = BezierCurve(x1: 0.16, y1: 1, x2: 0.3, y2: 1)
        /// `--ease-in-out-quart`
        public static let inOutQuart = BezierCurve(x1: 0.77, y1: 0, x2: 0.175, y2: 1)
    }

    /// Damped springs, with the CSS samples of tokens.css and the physics of lib/motion.ts.
    public enum Spring {
        /// `--spring-snappy` sampled at 41 points, settling in `--spring-snappy-duration`; physics from `springs.snappy` (motion.ts springs.snappy).
        public static let snappy = SpringToken(
            mass: 0.7, stiffness: 420, damping: 32,
            settleDuration: 0.287,
            samples: [0, 0.0139, 0.0497, 0.1005, 0.1608, 0.2262, 0.2936, 0.3608, 0.426, 0.488, 0.5461, 0.5999, 0.6491, 0.6938, 0.7341, 0.7701, 0.802, 0.8302, 0.855, 0.8767, 0.8955, 0.9118, 0.9259, 0.938, 0.9483, 0.9571, 0.9646, 0.9709, 0.9762, 0.9807, 0.9844, 0.9875, 0.99, 0.9921, 0.9938, 0.9952, 0.9964, 0.9973, 0.998, 0.9986, 1])
        /// `--spring-smooth` sampled at 41 points, settling in `--spring-smooth-duration`; physics from `springs.smooth` (motion.ts springs.smooth).
        public static let smooth = SpringToken(
            mass: 1, stiffness: 300, damping: 30,
            settleDuration: 0.506,
            samples: [0, 0.0212, 0.0746, 0.1479, 0.232, 0.3201, 0.4075, 0.4908, 0.5681, 0.6381, 0.7005, 0.755, 0.8021, 0.8422, 0.8759, 0.9039, 0.9269, 0.9455, 0.9604, 0.9722, 0.9814, 0.9884, 0.9937, 0.9975, 1.0002, 1.0021, 1.0033, 1.004, 1.0043, 1.0043, 1.0042, 1.0039, 1.0036, 1.0032, 1.0028, 1.0024, 1.0021, 1.0018, 1.0015, 1.0012, 1])
        /// `--spring-bouncy` sampled at 41 points, settling in `--spring-bouncy-duration`; physics from `springs.bouncy` (motion.ts springs.bouncy).
        public static let bouncy = SpringToken(
            mass: 1, stiffness: 260, damping: 20,
            settleDuration: 0.637,
            samples: [0, 0.0296, 0.1056, 0.2111, 0.3321, 0.4576, 0.5794, 0.6915, 0.7904, 0.8741, 0.942, 0.9947, 1.0333, 1.0595, 1.0752, 1.0824, 1.083, 1.0788, 1.0713, 1.0618, 1.0515, 1.0411, 1.0312, 1.0223, 1.0145, 1.0081, 1.0029, 0.999, 0.9962, 0.9944, 0.9934, 0.993, 0.9932, 0.9937, 0.9944, 0.9952, 0.9961, 0.9969, 0.9977, 0.9984, 1])
    }

    /// Contact plus ambient shadow per level (inset highlight first); hues come from the glass tokens.
    public enum Elevation {
        /// `--elevation-1`
        public static let level1: AppearanceValue<[ShadowLayer]> = AppearanceValue(
            light: [
                ShadowLayer(color: .highlight, alpha: 0.3, x: 0, y: 1, blur: 0, spread: 0, inset: true),
                ShadowLayer(color: .shadow, alpha: 0.06, x: 0, y: 1, blur: 2, spread: 0, inset: false),
                ShadowLayer(color: .shadow, alpha: 0.05, x: 0, y: 1, blur: 18, spread: 0, inset: false),
            ],
            dark: [
                ShadowLayer(color: .highlight, alpha: 0.06, x: 0, y: 1, blur: 0, spread: 0, inset: true),
                ShadowLayer(color: .shadow, alpha: 0.3, x: 0, y: 1, blur: 2, spread: 0, inset: false),
                ShadowLayer(color: .shadow, alpha: 0.3, x: 0, y: 1, blur: 24, spread: 0, inset: false),
            ])
        /// `--elevation-2` = `--elevation-2-inset`, `--elevation-2-outer`
        public static let level2: AppearanceValue<[ShadowLayer]> = AppearanceValue(
            light: [
                ShadowLayer(color: .highlight, alpha: 0.5, x: 0, y: 1, blur: 0, spread: 0, inset: true),
                ShadowLayer(color: .shadow, alpha: 0.05, x: 0, y: 2, blur: 4, spread: 0, inset: false),
                ShadowLayer(color: .shadow, alpha: 0.16, x: 0, y: 8, blur: 24, spread: -8, inset: false),
            ],
            dark: [
                ShadowLayer(color: .highlight, alpha: 0.1, x: 0, y: 1, blur: 0, spread: 0, inset: true),
                ShadowLayer(color: .shadow, alpha: 0.3, x: 0, y: 2, blur: 4, spread: 0, inset: false),
                ShadowLayer(color: .shadow, alpha: 0.5, x: 0, y: 8, blur: 24, spread: -8, inset: false),
            ])
        /// `--elevation-3`
        public static let level3: AppearanceValue<[ShadowLayer]> = AppearanceValue(
            light: [
                ShadowLayer(color: .highlight, alpha: 0.6, x: 0, y: 1, blur: 0, spread: 0, inset: true),
                ShadowLayer(color: .shadow, alpha: 0.06, x: 0, y: 4, blur: 8, spread: 0, inset: false),
                ShadowLayer(color: .shadow, alpha: 0.3, x: 0, y: 18, blur: 46, spread: -16, inset: false),
            ],
            dark: [
                ShadowLayer(color: .highlight, alpha: 0.16, x: 0, y: 1, blur: 0, spread: 0, inset: true),
                ShadowLayer(color: .shadow, alpha: 0.35, x: 0, y: 4, blur: 8, spread: 0, inset: false),
                ShadowLayer(color: .shadow, alpha: 0.7, x: 0, y: 22, blur: 56, spread: -18, inset: false),
            ])
        /// `--elevation-4` = `--elevation-4-inset`, `--elevation-4-outer`
        public static let level4: AppearanceValue<[ShadowLayer]> = AppearanceValue(
            light: [
                ShadowLayer(color: .highlight, alpha: 0.5, x: 0, y: 1, blur: 0, spread: 0, inset: true),
                ShadowLayer(color: .shadow, alpha: 0.1, x: 0, y: 8, blur: 16, spread: 0, inset: false),
                ShadowLayer(color: .shadow, alpha: 0.4, x: 0, y: 32, blur: 80, spread: -24, inset: false),
            ],
            dark: [
                ShadowLayer(color: .highlight, alpha: 0.1, x: 0, y: 1, blur: 0, spread: 0, inset: true),
                ShadowLayer(color: .shadow, alpha: 0.42, x: 0, y: 8, blur: 16, spread: 0, inset: false),
                ShadowLayer(color: .shadow, alpha: 0.55, x: 0, y: 32, blur: 80, spread: -28, inset: false),
            ])
        /// `shadow-glass-soft` (tailwind.config.ts boxShadow.glass-soft); the same in both appearances.
        public static let glassSoft: AppearanceValue<[ShadowLayer]> = AppearanceValue(
            light: [
                ShadowLayer(color: .highlight, alpha: 0.35, x: 0, y: 1, blur: 0, spread: 0, inset: true),
                ShadowLayer(color: .shadow, alpha: 0.35, x: 0, y: 10, blur: 30, spread: -12, inset: false),
            ],
            dark: [
                ShadowLayer(color: .highlight, alpha: 0.35, x: 0, y: 1, blur: 0, spread: 0, inset: true),
                ShadowLayer(color: .shadow, alpha: 0.35, x: 0, y: 10, blur: 30, spread: -12, inset: false),
            ])
        /// `shadow-glass-elevated` (tailwind.config.ts boxShadow.glass-elevated); the same in both appearances.
        public static let glassElevated: AppearanceValue<[ShadowLayer]> = AppearanceValue(
            light: [
                ShadowLayer(color: .highlight, alpha: 0.5, x: 0, y: 1, blur: 0, spread: 0, inset: true),
                ShadowLayer(color: .shadow, alpha: 0.55, x: 0, y: 22, blur: 48, spread: -18, inset: false),
            ],
            dark: [
                ShadowLayer(color: .highlight, alpha: 0.5, x: 0, y: 1, blur: 0, spread: 0, inset: true),
                ShadowLayer(color: .shadow, alpha: 0.55, x: 0, y: 22, blur: 48, spread: -18, inset: false),
            ])
    }

    /// Backdrop blur (points) and saturation per glass material.
    public enum Glass {
        /// `--glass-thin-blur`
        public static let thinBlur: Double = 12
        /// `--glass-regular-blur`
        public static let regularBlur: Double = 20
        /// `--glass-thick-blur`
        public static let thickBlur: Double = 28
        /// `--glass-chrome-blur`
        public static let chromeBlur: Double = 24
        /// `--glass-elevated-blur`
        public static let elevatedBlur: Double = 32
        /// `--glass-saturate`, as a multiplier (180% is 1.8).
        public static let saturate: AppearanceValue<Double> = AppearanceValue(light: 1.8, dark: 1.5)
        /// Opacity of `--card` that replaces every glass material under Reduce Transparency (`prefers-reduced-transparency: reduce`, index.css @media (prefers-reduced-transparency: reduce)).
        public static let reducedTransparencyOpacity: Double = 1
        /// Alpha of the `--foreground` border of glass materials and cards under Increase Contrast (`prefers-contrast: more`, index.css @media (prefers-contrast: more)).
        public static let highContrastBorderAlpha: Double = 0.45
    }

    /// The liquid canvas: aurora blob and grain alphas.
    public enum Atmosphere {
        /// `--aurora-primary-alpha`
        public static let primaryAlpha: AppearanceValue<Double> = AppearanceValue(light: 0.1, dark: 0.13)
        /// `--aurora-accent-alpha`
        public static let accentAlpha: AppearanceValue<Double> = AppearanceValue(light: 0.08, dark: 0.1)
        /// `--aurora-wash-alpha`
        public static let washAlpha: AppearanceValue<Double> = AppearanceValue(light: 0.06, dark: 0.08)
        /// `--grain-alpha`
        public static let grainAlpha: AppearanceValue<Double> = AppearanceValue(light: 0.018, dark: 0.028)
    }

    /// The keyboard focus ring: a translucent outline in `ring` (alpha `ThemePalette.focusRingAlpha`).
    public enum FocusRing {
        /// Outline width (`outline: 3px solid`, index.css :focus-visible).
        public static let width: Double = 3
        /// `outline-offset` (index.css :focus-visible).
        public static let offset: Double = 1
        /// Alpha of the ring under Increase Contrast, where the outline is the opaque `--ring` (`prefers-contrast: more`).
        public static let highContrastAlpha: Double = 1
    }

    /// Modal overlay (scrim) and dialog geometry; sheets and alert dialogs share the scrim.
    public enum Overlay {
        /// Flat scrim: `--background` at this alpha (`.modal-overlay`, index.css .modal-overlay).
        public static let scrim: Double = 0.6
        /// Frosted scrim (Full effects or the enhanced tier): `--background` at this alpha with `blur` behind (`:root.fx-full .modal-overlay`, index.css :root.fx-full .modal-overlay).
        public static let scrimFrosted: Double = 0.4
        /// Frosted scrim of alert dialogs (`modal-overlay-strong`, index.css :root.fx-full .modal-overlay-strong); the flat scrim keeps `scrim`.
        public static let scrimFrostedStrong: Double = 0.5
        /// Backdrop blur radius of the frosted scrim, in points (index.css :root.fx-full .modal-overlay).
        public static let blur: Double = 12
        /// Corner radius of dialogs and sheets: `rounded-sheet` (`--radius-sheet`, dialog.tsx DialogContent rounded-sheet).
        public static let dialogRadius: Double = 22
        /// Widest a dialog grows: `max-w-lg` (dialog.tsx DialogContent max-w).
        public static let dialogMaxWidth: Double = 512
        /// Tallest a dialog grows, as a fraction of the window: `max-h-[90vh]` (dialog.tsx DialogContent max-h).
        public static let dialogMaxHeightFraction: Double = 0.9
        /// Dialog padding: `p-6` (dialog.tsx DialogContent p).
        public static let dialogPadding: Double = 24
        /// Gap between dialog sections: `gap-5` (dialog.tsx DialogContent gap).
        public static let dialogGap: Double = 20
        /// Scale a dialog enters from (`dialog-in` keyframes, tailwind.config.ts keyframes dialog-in); it settles on `Spring.smooth`.
        public static let enterScale: Double = 0.95
        /// Points a dialog enters below its resting place (`dialog-in` keyframes, same rule).
        public static let enterOffsetY: Double = 12
        /// Scale a dialog leaves to when it has no trigger to shrink toward (`dialog-out` fallback, tailwind.config.ts keyframes dialog-out); it exits over `Duration.dismiss` on `Ease.glide`.
        public static let exitScale: Double = 0.97
        /// Points a dialog leaves below its resting place (`dialog-out` fallback, same rule).
        public static let exitOffsetY: Double = 6
    }

    /// Hover states.
    public enum Hover {
        /// `hover:bg-primary/92`: default, destructive and accent buttons (button.tsx variant default hover).
        public static let fillAlpha: Double = 0.92
        /// `hover:bg-foreground/[0.06]`: ghost buttons (button.tsx variant ghost hover).
        public static let ghostFillAlpha: Double = 0.06
        /// Alpha of the `--primary` border of an interactive card on hover (`.premium-frame-interactive:hover`, index.css .premium-frame-interactive:hover; dark index.css .dark .premium-frame-interactive:hover).
        public static let cardBorderAlpha: AppearanceValue<Double> = AppearanceValue(light: 0.4, dark: 0.5)
        /// The lift shadow an interactive card shows on hover (`.premium-frame-interactive::after`, index.css .premium-frame-interactive::after).
        public static let cardShadow: AppearanceValue<[ShadowLayer]> = AppearanceValue(
            light: [
                ShadowLayer(color: .shadow, alpha: 0.1, x: 0, y: 12, blur: 30, spread: 0, inset: false),
            ],
            dark: [
                ShadowLayer(color: .shadow, alpha: 0.48, x: 0, y: 18, blur: 40, spread: 0, inset: false),
            ])
    }

    /// Press feedback; it animates over `Duration.press` with ease-out.
    public enum Press {
        /// `.press-feedback:active` scale (index.css .press-feedback:active).
        public static let scale: Double = 0.97
    }

    /// Text selection.
    public enum Selection {
        /// `::selection` background: `--primary` at this alpha (index.css ::selection).
        public static let alpha: Double = 0.25
    }

    /// Dark-mode text halos (`text-shadow` in `--background`) that keep text legible over the aurora.
    public enum Halo {
        /// The single halo of page header titles and subtitles (`.dark .page-header-title`, index.css .dark .page-header-subtitle).
        public static let single = ShadowLayer(color: .background, alpha: 0.55, x: 0, y: 2, blur: 8, spread: 0, inset: false)
        /// The inner layer of the double halo on headings under Full effects (`.dark.fx-full h1`, index.css .dark.fx-full .canvas-text :is(h1, h2, h3)).
        public static let fullInner = ShadowLayer(color: .background, alpha: 0.6, x: 0, y: 1, blur: 2, spread: 0, inset: false)
        /// The outer layer of the double halo under Full effects (same rule).
        public static let fullOuter = ShadowLayer(color: .background, alpha: 0.45, x: 0, y: 2, blur: 14, spread: 0, inset: false)
        /// The single halo of body and secondary canvas text under Full effects (`.dark.fx-full .canvas-text`, index.css .dark.fx-full .canvas-text :is(p, span, div)).
        public static let fullBody = ShadowLayer(color: .background, alpha: 0.55, x: 0, y: 2, blur: 8, spread: 0, inset: false)
    }

    /// The type ramp of `@utility type-*`: sizes and line heights in points, tracking in em.
    public enum Typography {
        /// `type-large-title` (index.css @utility type-large-title).
        public static let largeTitle = TypeStyle(face: .display, size: 32, lineHeight: 38, weight: 600, tracking: -0.025)
        /// `type-title-1` (index.css @utility type-title-1).
        public static let title1 = TypeStyle(face: .display, size: 24, lineHeight: 30, weight: 600, tracking: -0.02)
        /// `type-title-2` (index.css @utility type-title-2).
        public static let title2 = TypeStyle(face: .display, size: 20, lineHeight: 26, weight: 600, tracking: -0.018)
        /// `type-title-3` (index.css @utility type-title-3).
        public static let title3 = TypeStyle(face: .display, size: 17, lineHeight: 22, weight: 600, tracking: -0.014)
        /// `type-headline` (index.css @utility type-headline).
        public static let headline = TypeStyle(face: .body, size: 14, lineHeight: 20, weight: 600, tracking: -0.011)
        /// `type-body` (index.css @utility type-body).
        public static let body = TypeStyle(face: .body, size: 14, lineHeight: 20, weight: 400, tracking: -0.006)
        /// `type-callout` (index.css @utility type-callout).
        public static let callout = TypeStyle(face: .body, size: 13, lineHeight: 18, weight: 400, tracking: -0.004)
        /// `type-footnote` (index.css @utility type-footnote).
        public static let footnote = TypeStyle(face: .body, size: 12, lineHeight: 16, weight: 400, tracking: 0)
        /// `type-caption` (index.css @utility type-caption).
        public static let caption = TypeStyle(face: .body, size: 11, lineHeight: 14, weight: 500, tracking: 0.01)
        /// `text-2xs`, 11px over 14px in the body face at regular weight (fontSize `2xs`, tailwind.config.ts fontSize 2xs).
        public static let twoXS = TypeStyle(face: .body, size: 11, lineHeight: 14, weight: 400, tracking: 0)
        /// `body { letter-spacing }`: tracking of text outside a `type-*` role, in em (index.css body).
        public static let bodyTracking: Double = -0.005
        /// `h1, h2, h3, .font-display { letter-spacing }`: tracking of headings outside a `type-*` role, in em (index.css .font-display).
        public static let headingTracking: Double = -0.02
    }

    /// Control heights in points (Tailwind `h-*` classes; there are no CSS variables for them).
    public enum Control {
        /// Button `size` `default`: `h-9` (button.tsx size default); inputs and selects use the same `h-9` (input.tsx Input classes).
        public static let height: Double = 36
        /// Button `size` `sm`: `h-8` (button.tsx size sm).
        public static let heightSm: Double = 32
        /// Button `size` `xs`: `h-7` (button.tsx size xs).
        public static let heightXs: Double = 28
        /// Button `size` `lg`: `h-10` (button.tsx size lg).
        public static let heightLg: Double = 40
    }

    static let defaultLight = ThemePalette(
        background: HSLColor(hue: 40, saturation: 36, lightness: 96),
        foreground: HSLColor(hue: 200, saturation: 20, lightness: 9),
        card: HSLColor(hue: 0, saturation: 0, lightness: 100),
        cardForeground: HSLColor(hue: 200, saturation: 18, lightness: 10),
        popover: HSLColor(hue: 0, saturation: 0, lightness: 100),
        popoverForeground: HSLColor(hue: 200, saturation: 18, lightness: 10),
        muted: HSLColor(hue: 40, saturation: 22, lightness: 92),
        mutedForeground: HSLColor(hue: 200, saturation: 12, lightness: 34),
        secondary: HSLColor(hue: 42, saturation: 18, lightness: 93),
        secondaryForeground: HSLColor(hue: 200, saturation: 18, lightness: 10),
        border: HSLColor(hue: 40, saturation: 18, lightness: 85),
        input: HSLColor(hue: 40, saturation: 18, lightness: 85),
        primary: HSLColor(hue: 164, saturation: 78, lightness: 26),
        primaryForeground: HSLColor(hue: 42, saturation: 30, lightness: 97),
        accent: HSLColor(hue: 38, saturation: 58, lightness: 52),
        accentForeground: HSLColor(hue: 200, saturation: 18, lightness: 10),
        ring: HSLColor(hue: 164, saturation: 78, lightness: 26),
        destructive: HSLColor(hue: 358, saturation: 74, lightness: 48),
        destructiveForeground: HSLColor(hue: 0, saturation: 0, lightness: 100),
        success: HSLColor(hue: 152, saturation: 58, lightness: 38),
        info: HSLColor(hue: 204, saturation: 68, lightness: 41),
        warning: HSLColor(hue: 26, saturation: 88, lightness: 36),
        expense: HSLColor(hue: 358, saturation: 74, lightness: 44),
        chart1: HSLColor(hue: 158, saturation: 62, lightness: 38),
        chart2: HSLColor(hue: 38, saturation: 62, lightness: 54),
        chart3: HSLColor(hue: 204, saturation: 68, lightness: 48),
        chart4: HSLColor(hue: 268, saturation: 52, lightness: 58),
        chart5: HSLColor(hue: 14, saturation: 76, lightness: 54),
        chart6: HSLColor(hue: 182, saturation: 48, lightness: 40),
        chart7: HSLColor(hue: 340, saturation: 58, lightness: 54),
        chart8: HSLColor(hue: 48, saturation: 72, lightness: 48),
        sidebarBackground: HSLColor(hue: 42, saturation: 24, lightness: 96),
        sidebarForeground: HSLColor(hue: 200, saturation: 14, lightness: 22),
        sidebarPrimary: HSLColor(hue: 164, saturation: 78, lightness: 26),
        sidebarPrimaryForeground: HSLColor(hue: 42, saturation: 30, lightness: 97),
        sidebarAccent: HSLColor(hue: 42, saturation: 18, lightness: 90),
        sidebarAccentForeground: HSLColor(hue: 200, saturation: 18, lightness: 10),
        sidebarBorder: HSLColor(hue: 42, saturation: 15, lightness: 85),
        sidebarRing: HSLColor(hue: 164, saturation: 78, lightness: 26),
        glassSurface: HSLColor(hue: 42, saturation: 30, lightness: 99),
        glassSurfaceSoft: HSLColor(hue: 42, saturation: 26, lightness: 98),
        glassSurfaceDeep: HSLColor(hue: 0, saturation: 0, lightness: 100),
        glassBorder: HSLColor(hue: 200, saturation: 18, lightness: 22),
        glassHighlight: HSLColor(hue: 42, saturation: 60, lightness: 98),
        glassShadow: HSLColor(hue: 200, saturation: 40, lightness: 10),
        glassTint: HSLColor(hue: 158, saturation: 40, lightness: 40),
        labelSecondaryAlpha: 0.72,
        labelTertiaryAlpha: 0.5,
        labelQuaternaryAlpha: 0.3,
        focusRingAlpha: 0.76,
        gain: HSLColor(hue: 36, saturation: 74, lightness: 33),
        loss: HSLColor(hue: 358, saturation: 74, lightness: 48),
        colorblindGain: HSLColor(hue: 162, saturation: 84, lightness: 27),
        colorblindLoss: HSLColor(hue: 24, saturation: 85, lightness: 39))

    static let defaultDark = ThemePalette(
        background: HSLColor(hue: 200, saturation: 20, lightness: 7),
        foreground: HSLColor(hue: 42, saturation: 25, lightness: 96),
        card: HSLColor(hue: 200, saturation: 18, lightness: 11),
        cardForeground: HSLColor(hue: 42, saturation: 25, lightness: 96),
        popover: HSLColor(hue: 200, saturation: 20, lightness: 9),
        popoverForeground: HSLColor(hue: 42, saturation: 25, lightness: 96),
        muted: HSLColor(hue: 200, saturation: 14, lightness: 14),
        mutedForeground: HSLColor(hue: 42, saturation: 12, lightness: 68),
        secondary: HSLColor(hue: 200, saturation: 14, lightness: 14),
        secondaryForeground: HSLColor(hue: 42, saturation: 25, lightness: 96),
        border: HSLColor(hue: 200, saturation: 14, lightness: 20),
        input: HSLColor(hue: 200, saturation: 14, lightness: 18),
        primary: HSLColor(hue: 160, saturation: 74, lightness: 52),
        primaryForeground: HSLColor(hue: 200, saturation: 20, lightness: 6),
        accent: HSLColor(hue: 42, saturation: 72, lightness: 66),
        accentForeground: HSLColor(hue: 200, saturation: 20, lightness: 6),
        ring: HSLColor(hue: 160, saturation: 74, lightness: 52),
        destructive: HSLColor(hue: 358, saturation: 82, lightness: 62),
        destructiveForeground: HSLColor(hue: 200, saturation: 20, lightness: 6),
        success: HSLColor(hue: 152, saturation: 62, lightness: 54),
        info: HSLColor(hue: 204, saturation: 78, lightness: 62),
        warning: HSLColor(hue: 26, saturation: 90, lightness: 62),
        expense: HSLColor(hue: 358, saturation: 92, lightness: 68),
        chart1: HSLColor(hue: 158, saturation: 64, lightness: 58),
        chart2: HSLColor(hue: 42, saturation: 78, lightness: 68),
        chart3: HSLColor(hue: 204, saturation: 78, lightness: 62),
        chart4: HSLColor(hue: 268, saturation: 68, lightness: 72),
        chart5: HSLColor(hue: 14, saturation: 82, lightness: 64),
        chart6: HSLColor(hue: 182, saturation: 58, lightness: 54),
        chart7: HSLColor(hue: 340, saturation: 68, lightness: 66),
        chart8: HSLColor(hue: 48, saturation: 82, lightness: 60),
        sidebarBackground: HSLColor(hue: 200, saturation: 22, lightness: 6),
        sidebarForeground: HSLColor(hue: 42, saturation: 18, lightness: 82),
        sidebarPrimary: HSLColor(hue: 160, saturation: 74, lightness: 52),
        sidebarPrimaryForeground: HSLColor(hue: 200, saturation: 20, lightness: 6),
        sidebarAccent: HSLColor(hue: 200, saturation: 18, lightness: 12),
        sidebarAccentForeground: HSLColor(hue: 42, saturation: 25, lightness: 96),
        sidebarBorder: HSLColor(hue: 200, saturation: 14, lightness: 16),
        sidebarRing: HSLColor(hue: 160, saturation: 74, lightness: 52),
        glassSurface: HSLColor(hue: 200, saturation: 22, lightness: 12),
        glassSurfaceSoft: HSLColor(hue: 200, saturation: 20, lightness: 14),
        glassSurfaceDeep: HSLColor(hue: 200, saturation: 24, lightness: 9),
        glassBorder: HSLColor(hue: 42, saturation: 30, lightness: 88),
        glassHighlight: HSLColor(hue: 42, saturation: 40, lightness: 94),
        glassShadow: HSLColor(hue: 0, saturation: 0, lightness: 0),
        glassTint: HSLColor(hue: 158, saturation: 50, lightness: 45),
        labelSecondaryAlpha: 0.68,
        labelTertiaryAlpha: 0.42,
        labelQuaternaryAlpha: 0.26,
        focusRingAlpha: 0.5,
        gain: HSLColor(hue: 42, saturation: 72, lightness: 66),
        loss: HSLColor(hue: 358, saturation: 82, lightness: 62),
        colorblindGain: HSLColor(hue: 160, saturation: 65, lightness: 52),
        colorblindLoss: HSLColor(hue: 24, saturation: 90, lightness: 62))

    static let draculaLight = ThemePalette(
        background: HSLColor(hue: 60, saturation: 30, lightness: 98),
        foreground: HSLColor(hue: 231, saturation: 15, lightness: 18),
        card: HSLColor(hue: 0, saturation: 0, lightness: 100),
        cardForeground: HSLColor(hue: 231, saturation: 15, lightness: 18),
        popover: HSLColor(hue: 0, saturation: 0, lightness: 100),
        popoverForeground: HSLColor(hue: 231, saturation: 15, lightness: 18),
        muted: HSLColor(hue: 250, saturation: 20, lightness: 94),
        mutedForeground: HSLColor(hue: 231, saturation: 15, lightness: 38),
        secondary: HSLColor(hue: 250, saturation: 20, lightness: 94),
        secondaryForeground: HSLColor(hue: 231, saturation: 15, lightness: 18),
        border: HSLColor(hue: 250, saturation: 18, lightness: 86),
        input: HSLColor(hue: 250, saturation: 18, lightness: 86),
        primary: HSLColor(hue: 265, saturation: 70, lightness: 50),
        primaryForeground: HSLColor(hue: 60, saturation: 30, lightness: 98),
        accent: HSLColor(hue: 326, saturation: 80, lightness: 48),
        accentForeground: HSLColor(hue: 60, saturation: 30, lightness: 98),
        ring: HSLColor(hue: 265, saturation: 70, lightness: 50),
        destructive: HSLColor(hue: 0, saturation: 74, lightness: 48),
        destructiveForeground: HSLColor(hue: 0, saturation: 0, lightness: 100),
        success: HSLColor(hue: 135, saturation: 60, lightness: 36),
        info: HSLColor(hue: 191, saturation: 80, lightness: 32),
        warning: HSLColor(hue: 31, saturation: 90, lightness: 36),
        expense: HSLColor(hue: 0, saturation: 74, lightness: 48),
        chart1: HSLColor(hue: 265, saturation: 70, lightness: 50),
        chart2: HSLColor(hue: 326, saturation: 80, lightness: 48),
        chart3: HSLColor(hue: 191, saturation: 80, lightness: 42),
        chart4: HSLColor(hue: 135, saturation: 60, lightness: 36),
        chart5: HSLColor(hue: 31, saturation: 90, lightness: 46),
        chart6: HSLColor(hue: 48, saturation: 84, lightness: 42),
        chart7: HSLColor(hue: 210, saturation: 70, lightness: 48),
        chart8: HSLColor(hue: 0, saturation: 74, lightness: 48),
        sidebarBackground: HSLColor(hue: 250, saturation: 28, lightness: 96),
        sidebarForeground: HSLColor(hue: 231, saturation: 15, lightness: 26),
        sidebarPrimary: HSLColor(hue: 265, saturation: 70, lightness: 50),
        sidebarPrimaryForeground: HSLColor(hue: 60, saturation: 30, lightness: 98),
        sidebarAccent: HSLColor(hue: 250, saturation: 20, lightness: 91),
        sidebarAccentForeground: HSLColor(hue: 231, saturation: 15, lightness: 18),
        sidebarBorder: HSLColor(hue: 250, saturation: 18, lightness: 84),
        sidebarRing: HSLColor(hue: 265, saturation: 70, lightness: 50),
        glassSurface: HSLColor(hue: 60, saturation: 30, lightness: 99),
        glassSurfaceSoft: HSLColor(hue: 250, saturation: 26, lightness: 97),
        glassSurfaceDeep: HSLColor(hue: 0, saturation: 0, lightness: 100),
        glassBorder: HSLColor(hue: 231, saturation: 15, lightness: 22),
        glassHighlight: HSLColor(hue: 265, saturation: 80, lightness: 96),
        glassShadow: HSLColor(hue: 231, saturation: 30, lightness: 10),
        glassTint: HSLColor(hue: 265, saturation: 60, lightness: 55),
        labelSecondaryAlpha: 0.72,
        labelTertiaryAlpha: 0.54,
        labelQuaternaryAlpha: 0.32,
        focusRingAlpha: 0.66,
        gain: HSLColor(hue: 326, saturation: 80, lightness: 47),
        loss: HSLColor(hue: 0, saturation: 74, lightness: 48),
        colorblindGain: HSLColor(hue: 162, saturation: 84, lightness: 28),
        colorblindLoss: HSLColor(hue: 24, saturation: 85, lightness: 40))

    static let draculaDark = ThemePalette(
        background: HSLColor(hue: 231, saturation: 15, lightness: 18),
        foreground: HSLColor(hue: 60, saturation: 30, lightness: 96),
        card: HSLColor(hue: 232, saturation: 14, lightness: 22),
        cardForeground: HSLColor(hue: 60, saturation: 30, lightness: 96),
        popover: HSLColor(hue: 231, saturation: 15, lightness: 20),
        popoverForeground: HSLColor(hue: 60, saturation: 30, lightness: 96),
        muted: HSLColor(hue: 232, saturation: 14, lightness: 26),
        mutedForeground: HSLColor(hue: 230, saturation: 14, lightness: 70),
        secondary: HSLColor(hue: 232, saturation: 14, lightness: 26),
        secondaryForeground: HSLColor(hue: 60, saturation: 30, lightness: 96),
        border: HSLColor(hue: 232, saturation: 14, lightness: 30),
        input: HSLColor(hue: 232, saturation: 14, lightness: 28),
        primary: HSLColor(hue: 265, saturation: 89, lightness: 78),
        primaryForeground: HSLColor(hue: 231, saturation: 15, lightness: 14),
        accent: HSLColor(hue: 326, saturation: 100, lightness: 74),
        accentForeground: HSLColor(hue: 231, saturation: 15, lightness: 14),
        ring: HSLColor(hue: 265, saturation: 89, lightness: 78),
        destructive: HSLColor(hue: 0, saturation: 100, lightness: 67),
        destructiveForeground: HSLColor(hue: 231, saturation: 15, lightness: 14),
        success: HSLColor(hue: 135, saturation: 94, lightness: 65),
        info: HSLColor(hue: 191, saturation: 97, lightness: 77),
        warning: HSLColor(hue: 65, saturation: 92, lightness: 76),
        expense: HSLColor(hue: 0, saturation: 100, lightness: 67),
        chart1: HSLColor(hue: 265, saturation: 89, lightness: 78),
        chart2: HSLColor(hue: 326, saturation: 100, lightness: 74),
        chart3: HSLColor(hue: 191, saturation: 97, lightness: 77),
        chart4: HSLColor(hue: 135, saturation: 94, lightness: 65),
        chart5: HSLColor(hue: 31, saturation: 100, lightness: 71),
        chart6: HSLColor(hue: 65, saturation: 92, lightness: 76),
        chart7: HSLColor(hue: 210, saturation: 70, lightness: 70),
        chart8: HSLColor(hue: 0, saturation: 100, lightness: 67),
        sidebarBackground: HSLColor(hue: 231, saturation: 15, lightness: 14),
        sidebarForeground: HSLColor(hue: 60, saturation: 30, lightness: 90),
        sidebarPrimary: HSLColor(hue: 265, saturation: 89, lightness: 78),
        sidebarPrimaryForeground: HSLColor(hue: 231, saturation: 15, lightness: 14),
        sidebarAccent: HSLColor(hue: 232, saturation: 14, lightness: 22),
        sidebarAccentForeground: HSLColor(hue: 60, saturation: 30, lightness: 96),
        sidebarBorder: HSLColor(hue: 232, saturation: 14, lightness: 24),
        sidebarRing: HSLColor(hue: 265, saturation: 89, lightness: 78),
        glassSurface: HSLColor(hue: 232, saturation: 14, lightness: 24),
        glassSurfaceSoft: HSLColor(hue: 232, saturation: 14, lightness: 26),
        glassSurfaceDeep: HSLColor(hue: 231, saturation: 15, lightness: 16),
        glassBorder: HSLColor(hue: 60, saturation: 30, lightness: 90),
        glassHighlight: HSLColor(hue: 265, saturation: 89, lightness: 90),
        glassShadow: HSLColor(hue: 231, saturation: 30, lightness: 4),
        glassTint: HSLColor(hue: 265, saturation: 70, lightness: 55),
        labelSecondaryAlpha: 0.68,
        labelTertiaryAlpha: 0.44,
        labelQuaternaryAlpha: 0.28,
        focusRingAlpha: 0.72,
        gain: HSLColor(hue: 326, saturation: 100, lightness: 74),
        loss: HSLColor(hue: 0, saturation: 100, lightness: 71),
        colorblindGain: HSLColor(hue: 160, saturation: 65, lightness: 52),
        colorblindLoss: HSLColor(hue: 24, saturation: 90, lightness: 62))

    static let solarizedLight = ThemePalette(
        background: HSLColor(hue: 44, saturation: 87, lightness: 94),
        foreground: HSLColor(hue: 194, saturation: 14, lightness: 40),
        card: HSLColor(hue: 46, saturation: 42, lightness: 88),
        cardForeground: HSLColor(hue: 194, saturation: 14, lightness: 40),
        popover: HSLColor(hue: 46, saturation: 42, lightness: 88),
        popoverForeground: HSLColor(hue: 194, saturation: 14, lightness: 40),
        muted: HSLColor(hue: 44, saturation: 60, lightness: 90),
        mutedForeground: HSLColor(hue: 180, saturation: 7, lightness: 60),
        secondary: HSLColor(hue: 44, saturation: 60, lightness: 90),
        secondaryForeground: HSLColor(hue: 194, saturation: 14, lightness: 40),
        border: HSLColor(hue: 44, saturation: 40, lightness: 82),
        input: HSLColor(hue: 44, saturation: 40, lightness: 82),
        primary: HSLColor(hue: 205, saturation: 82, lightness: 41),
        primaryForeground: HSLColor(hue: 44, saturation: 87, lightness: 94),
        accent: HSLColor(hue: 175, saturation: 59, lightness: 40),
        accentForeground: HSLColor(hue: 44, saturation: 87, lightness: 94),
        ring: HSLColor(hue: 205, saturation: 82, lightness: 41),
        destructive: HSLColor(hue: 1, saturation: 79, lightness: 52),
        destructiveForeground: HSLColor(hue: 44, saturation: 87, lightness: 94),
        success: HSLColor(hue: 68, saturation: 100, lightness: 30),
        info: HSLColor(hue: 205, saturation: 82, lightness: 36),
        warning: HSLColor(hue: 45, saturation: 100, lightness: 24),
        expense: HSLColor(hue: 1, saturation: 79, lightness: 52),
        chart1: HSLColor(hue: 205, saturation: 82, lightness: 41),
        chart2: HSLColor(hue: 175, saturation: 59, lightness: 40),
        chart3: HSLColor(hue: 68, saturation: 100, lightness: 30),
        chart4: HSLColor(hue: 237, saturation: 45, lightness: 57),
        chart5: HSLColor(hue: 331, saturation: 64, lightness: 52),
        chart6: HSLColor(hue: 18, saturation: 89, lightness: 44),
        chart7: HSLColor(hue: 45, saturation: 100, lightness: 35),
        chart8: HSLColor(hue: 1, saturation: 79, lightness: 52),
        sidebarBackground: HSLColor(hue: 46, saturation: 42, lightness: 88),
        sidebarForeground: HSLColor(hue: 194, saturation: 14, lightness: 40),
        sidebarPrimary: HSLColor(hue: 205, saturation: 82, lightness: 41),
        sidebarPrimaryForeground: HSLColor(hue: 44, saturation: 87, lightness: 94),
        sidebarAccent: HSLColor(hue: 44, saturation: 60, lightness: 90),
        sidebarAccentForeground: HSLColor(hue: 194, saturation: 14, lightness: 40),
        sidebarBorder: HSLColor(hue: 44, saturation: 40, lightness: 80),
        sidebarRing: HSLColor(hue: 205, saturation: 82, lightness: 41),
        glassSurface: HSLColor(hue: 44, saturation: 87, lightness: 96),
        glassSurfaceSoft: HSLColor(hue: 46, saturation: 60, lightness: 92),
        glassSurfaceDeep: HSLColor(hue: 46, saturation: 42, lightness: 88),
        glassBorder: HSLColor(hue: 194, saturation: 25, lightness: 20),
        glassHighlight: HSLColor(hue: 44, saturation: 90, lightness: 97),
        glassShadow: HSLColor(hue: 194, saturation: 40, lightness: 15),
        glassTint: HSLColor(hue: 205, saturation: 60, lightness: 45),
        labelSecondaryAlpha: 0.95,
        labelTertiaryAlpha: 0.8,
        labelQuaternaryAlpha: 0.5,
        focusRingAlpha: 0.85,
        gain: HSLColor(hue: 175, saturation: 59, lightness: 28),
        loss: HSLColor(hue: 1, saturation: 79, lightness: 45),
        colorblindGain: HSLColor(hue: 162, saturation: 84, lightness: 25),
        colorblindLoss: HSLColor(hue: 24, saturation: 85, lightness: 36))

    static let solarizedDark = ThemePalette(
        background: HSLColor(hue: 192, saturation: 100, lightness: 11),
        foreground: HSLColor(hue: 44, saturation: 26, lightness: 74),
        card: HSLColor(hue: 192, saturation: 87, lightness: 9),
        cardForeground: HSLColor(hue: 44, saturation: 26, lightness: 74),
        popover: HSLColor(hue: 192, saturation: 87, lightness: 9),
        popoverForeground: HSLColor(hue: 44, saturation: 26, lightness: 74),
        muted: HSLColor(hue: 192, saturation: 81, lightness: 14),
        mutedForeground: HSLColor(hue: 186, saturation: 8, lightness: 55),
        secondary: HSLColor(hue: 192, saturation: 81, lightness: 14),
        secondaryForeground: HSLColor(hue: 44, saturation: 26, lightness: 74),
        border: HSLColor(hue: 192, saturation: 70, lightness: 18),
        input: HSLColor(hue: 192, saturation: 70, lightness: 18),
        primary: HSLColor(hue: 205, saturation: 82, lightness: 55),
        primaryForeground: HSLColor(hue: 192, saturation: 100, lightness: 11),
        accent: HSLColor(hue: 175, saturation: 59, lightness: 50),
        accentForeground: HSLColor(hue: 192, saturation: 100, lightness: 11),
        ring: HSLColor(hue: 205, saturation: 82, lightness: 55),
        destructive: HSLColor(hue: 1, saturation: 71, lightness: 62),
        destructiveForeground: HSLColor(hue: 192, saturation: 100, lightness: 11),
        success: HSLColor(hue: 68, saturation: 100, lightness: 45),
        info: HSLColor(hue: 205, saturation: 82, lightness: 55),
        warning: HSLColor(hue: 45, saturation: 100, lightness: 50),
        expense: HSLColor(hue: 1, saturation: 71, lightness: 62),
        chart1: HSLColor(hue: 205, saturation: 82, lightness: 55),
        chart2: HSLColor(hue: 175, saturation: 59, lightness: 50),
        chart3: HSLColor(hue: 68, saturation: 100, lightness: 45),
        chart4: HSLColor(hue: 237, saturation: 45, lightness: 67),
        chart5: HSLColor(hue: 331, saturation: 64, lightness: 62),
        chart6: HSLColor(hue: 18, saturation: 89, lightness: 54),
        chart7: HSLColor(hue: 45, saturation: 100, lightness: 50),
        chart8: HSLColor(hue: 1, saturation: 71, lightness: 62),
        sidebarBackground: HSLColor(hue: 192, saturation: 100, lightness: 9),
        sidebarForeground: HSLColor(hue: 44, saturation: 26, lightness: 70),
        sidebarPrimary: HSLColor(hue: 205, saturation: 82, lightness: 55),
        sidebarPrimaryForeground: HSLColor(hue: 192, saturation: 100, lightness: 11),
        sidebarAccent: HSLColor(hue: 192, saturation: 81, lightness: 14),
        sidebarAccentForeground: HSLColor(hue: 44, saturation: 26, lightness: 74),
        sidebarBorder: HSLColor(hue: 192, saturation: 70, lightness: 16),
        sidebarRing: HSLColor(hue: 205, saturation: 82, lightness: 55),
        glassSurface: HSLColor(hue: 192, saturation: 81, lightness: 14),
        glassSurfaceSoft: HSLColor(hue: 192, saturation: 70, lightness: 16),
        glassSurfaceDeep: HSLColor(hue: 192, saturation: 100, lightness: 9),
        glassBorder: HSLColor(hue: 44, saturation: 30, lightness: 80),
        glassHighlight: HSLColor(hue: 44, saturation: 40, lightness: 90),
        glassShadow: HSLColor(hue: 192, saturation: 100, lightness: 4),
        glassTint: HSLColor(hue: 205, saturation: 60, lightness: 45),
        labelSecondaryAlpha: 0.74,
        labelTertiaryAlpha: 0.52,
        labelQuaternaryAlpha: 0.32,
        focusRingAlpha: 0.76,
        gain: HSLColor(hue: 175, saturation: 59, lightness: 50),
        loss: HSLColor(hue: 1, saturation: 71, lightness: 65),
        colorblindGain: HSLColor(hue: 160, saturation: 65, lightness: 52),
        colorblindLoss: HSLColor(hue: 24, saturation: 90, lightness: 62))

    static let nordLight = ThemePalette(
        background: HSLColor(hue: 218, saturation: 27, lightness: 94),
        foreground: HSLColor(hue: 220, saturation: 16, lightness: 22),
        card: HSLColor(hue: 218, saturation: 27, lightness: 98),
        cardForeground: HSLColor(hue: 220, saturation: 16, lightness: 22),
        popover: HSLColor(hue: 218, saturation: 27, lightness: 98),
        popoverForeground: HSLColor(hue: 220, saturation: 16, lightness: 22),
        muted: HSLColor(hue: 218, saturation: 27, lightness: 90),
        mutedForeground: HSLColor(hue: 220, saturation: 16, lightness: 36),
        secondary: HSLColor(hue: 218, saturation: 27, lightness: 90),
        secondaryForeground: HSLColor(hue: 220, saturation: 16, lightness: 22),
        border: HSLColor(hue: 218, saturation: 22, lightness: 82),
        input: HSLColor(hue: 218, saturation: 22, lightness: 82),
        primary: HSLColor(hue: 213, saturation: 32, lightness: 42),
        primaryForeground: HSLColor(hue: 218, saturation: 27, lightness: 94),
        accent: HSLColor(hue: 179, saturation: 30, lightness: 36),
        accentForeground: HSLColor(hue: 218, saturation: 27, lightness: 94),
        ring: HSLColor(hue: 213, saturation: 32, lightness: 42),
        destructive: HSLColor(hue: 354, saturation: 42, lightness: 46),
        destructiveForeground: HSLColor(hue: 218, saturation: 27, lightness: 94),
        success: HSLColor(hue: 92, saturation: 38, lightness: 36),
        info: HSLColor(hue: 213, saturation: 32, lightness: 42),
        warning: HSLColor(hue: 40, saturation: 71, lightness: 32),
        expense: HSLColor(hue: 354, saturation: 42, lightness: 46),
        chart1: HSLColor(hue: 213, saturation: 32, lightness: 42),
        chart2: HSLColor(hue: 179, saturation: 30, lightness: 36),
        chart3: HSLColor(hue: 92, saturation: 38, lightness: 36),
        chart4: HSLColor(hue: 311, saturation: 30, lightness: 45),
        chart5: HSLColor(hue: 14, saturation: 61, lightness: 46),
        chart6: HSLColor(hue: 193, saturation: 53, lightness: 42),
        chart7: HSLColor(hue: 40, saturation: 71, lightness: 42),
        chart8: HSLColor(hue: 354, saturation: 42, lightness: 46),
        sidebarBackground: HSLColor(hue: 218, saturation: 27, lightness: 92),
        sidebarForeground: HSLColor(hue: 220, saturation: 16, lightness: 26),
        sidebarPrimary: HSLColor(hue: 213, saturation: 32, lightness: 42),
        sidebarPrimaryForeground: HSLColor(hue: 218, saturation: 27, lightness: 94),
        sidebarAccent: HSLColor(hue: 218, saturation: 27, lightness: 88),
        sidebarAccentForeground: HSLColor(hue: 220, saturation: 16, lightness: 22),
        sidebarBorder: HSLColor(hue: 218, saturation: 22, lightness: 80),
        sidebarRing: HSLColor(hue: 213, saturation: 32, lightness: 42),
        glassSurface: HSLColor(hue: 218, saturation: 27, lightness: 96),
        glassSurfaceSoft: HSLColor(hue: 218, saturation: 27, lightness: 92),
        glassSurfaceDeep: HSLColor(hue: 218, saturation: 27, lightness: 98),
        glassBorder: HSLColor(hue: 220, saturation: 16, lightness: 22),
        glassHighlight: HSLColor(hue: 218, saturation: 27, lightness: 98),
        glassShadow: HSLColor(hue: 220, saturation: 30, lightness: 14),
        glassTint: HSLColor(hue: 213, saturation: 32, lightness: 50),
        labelSecondaryAlpha: 0.76,
        labelTertiaryAlpha: 0.58,
        labelQuaternaryAlpha: 0.34,
        focusRingAlpha: 0.82,
        gain: HSLColor(hue: 179, saturation: 30, lightness: 35),
        loss: HSLColor(hue: 354, saturation: 42, lightness: 46),
        colorblindGain: HSLColor(hue: 162, saturation: 84, lightness: 26),
        colorblindLoss: HSLColor(hue: 24, saturation: 85, lightness: 37))

    static let nordDark = ThemePalette(
        background: HSLColor(hue: 220, saturation: 16, lightness: 22),
        foreground: HSLColor(hue: 218, saturation: 27, lightness: 94),
        card: HSLColor(hue: 222, saturation: 16, lightness: 26),
        cardForeground: HSLColor(hue: 218, saturation: 27, lightness: 94),
        popover: HSLColor(hue: 222, saturation: 16, lightness: 24),
        popoverForeground: HSLColor(hue: 218, saturation: 27, lightness: 94),
        muted: HSLColor(hue: 220, saturation: 17, lightness: 30),
        mutedForeground: HSLColor(hue: 218, saturation: 20, lightness: 76),
        secondary: HSLColor(hue: 220, saturation: 17, lightness: 30),
        secondaryForeground: HSLColor(hue: 218, saturation: 27, lightness: 94),
        border: HSLColor(hue: 220, saturation: 16, lightness: 36),
        input: HSLColor(hue: 220, saturation: 16, lightness: 32),
        primary: HSLColor(hue: 210, saturation: 34, lightness: 63),
        primaryForeground: HSLColor(hue: 220, saturation: 16, lightness: 22),
        accent: HSLColor(hue: 179, saturation: 25, lightness: 65),
        accentForeground: HSLColor(hue: 220, saturation: 16, lightness: 22),
        ring: HSLColor(hue: 210, saturation: 34, lightness: 63),
        destructive: HSLColor(hue: 354, saturation: 42, lightness: 56),
        destructiveForeground: HSLColor(hue: 218, saturation: 27, lightness: 94),
        success: HSLColor(hue: 92, saturation: 28, lightness: 65),
        info: HSLColor(hue: 210, saturation: 34, lightness: 69),
        warning: HSLColor(hue: 40, saturation: 71, lightness: 73),
        expense: HSLColor(hue: 354, saturation: 42, lightness: 56),
        chart1: HSLColor(hue: 210, saturation: 34, lightness: 63),
        chart2: HSLColor(hue: 179, saturation: 25, lightness: 65),
        chart3: HSLColor(hue: 92, saturation: 28, lightness: 65),
        chart4: HSLColor(hue: 311, saturation: 20, lightness: 63),
        chart5: HSLColor(hue: 14, saturation: 51, lightness: 63),
        chart6: HSLColor(hue: 193, saturation: 43, lightness: 67),
        chart7: HSLColor(hue: 40, saturation: 71, lightness: 73),
        chart8: HSLColor(hue: 354, saturation: 42, lightness: 56),
        sidebarBackground: HSLColor(hue: 220, saturation: 16, lightness: 18),
        sidebarForeground: HSLColor(hue: 218, saturation: 27, lightness: 88),
        sidebarPrimary: HSLColor(hue: 210, saturation: 34, lightness: 63),
        sidebarPrimaryForeground: HSLColor(hue: 220, saturation: 16, lightness: 22),
        sidebarAccent: HSLColor(hue: 222, saturation: 16, lightness: 26),
        sidebarAccentForeground: HSLColor(hue: 218, saturation: 27, lightness: 94),
        sidebarBorder: HSLColor(hue: 220, saturation: 16, lightness: 30),
        sidebarRing: HSLColor(hue: 210, saturation: 34, lightness: 63),
        glassSurface: HSLColor(hue: 222, saturation: 16, lightness: 28),
        glassSurfaceSoft: HSLColor(hue: 220, saturation: 17, lightness: 32),
        glassSurfaceDeep: HSLColor(hue: 220, saturation: 16, lightness: 20),
        glassBorder: HSLColor(hue: 218, saturation: 27, lightness: 90),
        glassHighlight: HSLColor(hue: 218, saturation: 27, lightness: 94),
        glassShadow: HSLColor(hue: 220, saturation: 30, lightness: 6),
        glassTint: HSLColor(hue: 210, saturation: 34, lightness: 50),
        labelSecondaryAlpha: 0.7,
        labelTertiaryAlpha: 0.48,
        labelQuaternaryAlpha: 0.3,
        focusRingAlpha: 0.92,
        gain: HSLColor(hue: 179, saturation: 25, lightness: 65),
        loss: HSLColor(hue: 354, saturation: 42, lightness: 72),
        colorblindGain: HSLColor(hue: 160, saturation: 65, lightness: 52),
        colorblindLoss: HSLColor(hue: 24, saturation: 90, lightness: 63))

    static let highContrastLight = ThemePalette(
        background: HSLColor(hue: 0, saturation: 0, lightness: 100),
        foreground: HSLColor(hue: 0, saturation: 0, lightness: 0),
        card: HSLColor(hue: 0, saturation: 0, lightness: 100),
        cardForeground: HSLColor(hue: 0, saturation: 0, lightness: 0),
        popover: HSLColor(hue: 0, saturation: 0, lightness: 100),
        popoverForeground: HSLColor(hue: 0, saturation: 0, lightness: 0),
        muted: HSLColor(hue: 0, saturation: 0, lightness: 94),
        mutedForeground: HSLColor(hue: 0, saturation: 0, lightness: 20),
        secondary: HSLColor(hue: 0, saturation: 0, lightness: 94),
        secondaryForeground: HSLColor(hue: 0, saturation: 0, lightness: 0),
        border: HSLColor(hue: 0, saturation: 0, lightness: 0),
        input: HSLColor(hue: 0, saturation: 0, lightness: 0),
        primary: HSLColor(hue: 220, saturation: 100, lightness: 30),
        primaryForeground: HSLColor(hue: 0, saturation: 0, lightness: 100),
        accent: HSLColor(hue: 280, saturation: 100, lightness: 30),
        accentForeground: HSLColor(hue: 0, saturation: 0, lightness: 100),
        ring: HSLColor(hue: 220, saturation: 100, lightness: 30),
        destructive: HSLColor(hue: 0, saturation: 100, lightness: 30),
        destructiveForeground: HSLColor(hue: 0, saturation: 0, lightness: 100),
        success: HSLColor(hue: 140, saturation: 100, lightness: 22),
        info: HSLColor(hue: 220, saturation: 100, lightness: 30),
        warning: HSLColor(hue: 30, saturation: 100, lightness: 30),
        expense: HSLColor(hue: 0, saturation: 100, lightness: 30),
        chart1: HSLColor(hue: 220, saturation: 100, lightness: 30),
        chart2: HSLColor(hue: 280, saturation: 100, lightness: 30),
        chart3: HSLColor(hue: 140, saturation: 100, lightness: 22),
        chart4: HSLColor(hue: 30, saturation: 100, lightness: 30),
        chart5: HSLColor(hue: 0, saturation: 100, lightness: 30),
        chart6: HSLColor(hue: 180, saturation: 100, lightness: 24),
        chart7: HSLColor(hue: 330, saturation: 100, lightness: 30),
        chart8: HSLColor(hue: 50, saturation: 100, lightness: 24),
        sidebarBackground: HSLColor(hue: 0, saturation: 0, lightness: 98),
        sidebarForeground: HSLColor(hue: 0, saturation: 0, lightness: 0),
        sidebarPrimary: HSLColor(hue: 220, saturation: 100, lightness: 30),
        sidebarPrimaryForeground: HSLColor(hue: 0, saturation: 0, lightness: 100),
        sidebarAccent: HSLColor(hue: 0, saturation: 0, lightness: 90),
        sidebarAccentForeground: HSLColor(hue: 0, saturation: 0, lightness: 0),
        sidebarBorder: HSLColor(hue: 0, saturation: 0, lightness: 0),
        sidebarRing: HSLColor(hue: 220, saturation: 100, lightness: 30),
        glassSurface: HSLColor(hue: 0, saturation: 0, lightness: 100),
        glassSurfaceSoft: HSLColor(hue: 0, saturation: 0, lightness: 98),
        glassSurfaceDeep: HSLColor(hue: 0, saturation: 0, lightness: 100),
        glassBorder: HSLColor(hue: 0, saturation: 0, lightness: 0),
        glassHighlight: HSLColor(hue: 0, saturation: 0, lightness: 100),
        glassShadow: HSLColor(hue: 0, saturation: 0, lightness: 0),
        glassTint: HSLColor(hue: 220, saturation: 100, lightness: 40),
        labelSecondaryAlpha: 0.85,
        labelTertiaryAlpha: 0.7,
        labelQuaternaryAlpha: 0.5,
        focusRingAlpha: 1,
        gain: HSLColor(hue: 280, saturation: 100, lightness: 30),
        loss: HSLColor(hue: 0, saturation: 100, lightness: 30),
        colorblindGain: HSLColor(hue: 162, saturation: 84, lightness: 28),
        colorblindLoss: HSLColor(hue: 24, saturation: 85, lightness: 41))

    static let highContrastDark = ThemePalette(
        background: HSLColor(hue: 0, saturation: 0, lightness: 0),
        foreground: HSLColor(hue: 0, saturation: 0, lightness: 100),
        card: HSLColor(hue: 0, saturation: 0, lightness: 4),
        cardForeground: HSLColor(hue: 0, saturation: 0, lightness: 100),
        popover: HSLColor(hue: 0, saturation: 0, lightness: 4),
        popoverForeground: HSLColor(hue: 0, saturation: 0, lightness: 100),
        muted: HSLColor(hue: 0, saturation: 0, lightness: 10),
        mutedForeground: HSLColor(hue: 0, saturation: 0, lightness: 90),
        secondary: HSLColor(hue: 0, saturation: 0, lightness: 10),
        secondaryForeground: HSLColor(hue: 0, saturation: 0, lightness: 100),
        border: HSLColor(hue: 0, saturation: 0, lightness: 100),
        input: HSLColor(hue: 0, saturation: 0, lightness: 100),
        primary: HSLColor(hue: 60, saturation: 100, lightness: 70),
        primaryForeground: HSLColor(hue: 0, saturation: 0, lightness: 0),
        accent: HSLColor(hue: 180, saturation: 100, lightness: 70),
        accentForeground: HSLColor(hue: 0, saturation: 0, lightness: 0),
        ring: HSLColor(hue: 60, saturation: 100, lightness: 70),
        destructive: HSLColor(hue: 0, saturation: 100, lightness: 70),
        destructiveForeground: HSLColor(hue: 0, saturation: 0, lightness: 0),
        success: HSLColor(hue: 120, saturation: 100, lightness: 70),
        info: HSLColor(hue: 180, saturation: 100, lightness: 70),
        warning: HSLColor(hue: 40, saturation: 100, lightness: 70),
        expense: HSLColor(hue: 0, saturation: 100, lightness: 70),
        chart1: HSLColor(hue: 60, saturation: 100, lightness: 70),
        chart2: HSLColor(hue: 180, saturation: 100, lightness: 70),
        chart3: HSLColor(hue: 120, saturation: 100, lightness: 70),
        chart4: HSLColor(hue: 300, saturation: 100, lightness: 75),
        chart5: HSLColor(hue: 20, saturation: 100, lightness: 70),
        chart6: HSLColor(hue: 200, saturation: 100, lightness: 70),
        chart7: HSLColor(hue: 330, saturation: 100, lightness: 75),
        chart8: HSLColor(hue: 90, saturation: 100, lightness: 65),
        sidebarBackground: HSLColor(hue: 0, saturation: 0, lightness: 0),
        sidebarForeground: HSLColor(hue: 0, saturation: 0, lightness: 100),
        sidebarPrimary: HSLColor(hue: 60, saturation: 100, lightness: 70),
        sidebarPrimaryForeground: HSLColor(hue: 0, saturation: 0, lightness: 0),
        sidebarAccent: HSLColor(hue: 0, saturation: 0, lightness: 8),
        sidebarAccentForeground: HSLColor(hue: 0, saturation: 0, lightness: 100),
        sidebarBorder: HSLColor(hue: 0, saturation: 0, lightness: 100),
        sidebarRing: HSLColor(hue: 60, saturation: 100, lightness: 70),
        glassSurface: HSLColor(hue: 0, saturation: 0, lightness: 6),
        glassSurfaceSoft: HSLColor(hue: 0, saturation: 0, lightness: 10),
        glassSurfaceDeep: HSLColor(hue: 0, saturation: 0, lightness: 0),
        glassBorder: HSLColor(hue: 0, saturation: 0, lightness: 100),
        glassHighlight: HSLColor(hue: 0, saturation: 0, lightness: 100),
        glassShadow: HSLColor(hue: 0, saturation: 0, lightness: 0),
        glassTint: HSLColor(hue: 60, saturation: 100, lightness: 50),
        labelSecondaryAlpha: 0.85,
        labelTertiaryAlpha: 0.7,
        labelQuaternaryAlpha: 0.5,
        focusRingAlpha: 1,
        gain: HSLColor(hue: 180, saturation: 100, lightness: 70),
        loss: HSLColor(hue: 0, saturation: 100, lightness: 70),
        colorblindGain: HSLColor(hue: 160, saturation: 65, lightness: 52),
        colorblindLoss: HSLColor(hue: 24, saturation: 90, lightness: 62))
}

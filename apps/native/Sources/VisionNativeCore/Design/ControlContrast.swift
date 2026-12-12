import Foundation

/// WCAG 2.1 contrast for the theme's own colours (frontend audit 2026-12-12, #3 and #5).
public enum ThemeContrast: Sendable {
    /// The relative luminance of a colour.
    public static func luminance(_ color: HSLColor) -> Double {
        func linear(_ value: Double) -> Double {
            value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        let rgb = color.rgb
        return 0.2126 * linear(rgb.red) + 0.7152 * linear(rgb.green) + 0.0722 * linear(rgb.blue)
    }

    public static func ratio(_ first: HSLColor, _ second: HSLColor) -> Double {
        ratio(luminance(first), luminance(second))
    }

    static func ratio(_ first: Double, _ second: Double) -> Double {
        (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    /// The least opacity of `foreground` over `surface` whose blend reaches `target` (1 when even
    /// the opaque colour does not), to a hundredth.
    public static func minimumAlpha(_ foreground: HSLColor, over surface: HSLColor, target: Double) -> Double {
        let top = foreground.rgb
        let bottom = surface.rgb
        let surfaceLuminance = luminance(surface)
        func blendLuminance(_ alpha: Double) -> Double {
            func mix(_ a: Double, _ b: Double) -> Double { alpha * a + (1 - alpha) * b }
            func linear(_ value: Double) -> Double {
                value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(mix(top.red, bottom.red)) + 0.7152 * linear(mix(top.green, bottom.green))
                + 0.0722 * linear(mix(top.blue, bottom.blue))
        }
        func reaches(_ step: Int) -> Bool { ratio(blendLuminance(Double(step) / 100), surfaceLuminance) >= target }
        guard reaches(100) else { return 1 }
        // The blend's contrast grows with the opacity, so a binary search over hundredths.
        var (low, high) = (0, 100)
        while low < high {
            let middle = (low + high) / 2
            if reaches(middle) { high = middle } else { low = middle + 1 }
        }
        return Double(low) / 100
    }
}

extension ThemePalette {
    /// The opacity of the label colour that draws an unchecked or unfocused control's edge
    /// (field outline, checkbox and radio border, off switch track) at the 3:1 non-text contrast
    /// WCAG asks for against the card, and no darker.
    public var controlBoundaryAlpha: Double {
        ThemeContrast.minimumAlpha(foreground, over: card, target: 3)
    }
}

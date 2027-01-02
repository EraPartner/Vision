import AppKit
import CoreText
import SwiftUI
import VisionNativeCore

/// The web's faces (`--font-display`: Fraunces, then Iowan Old Style; `--font-body`: Inter, then
/// the system font). The bundled TrueType files (the web's latin subsets, OFL-1.1) are
/// registered for this process on first use; without one, text falls back to the web stack's
/// next face.
nonisolated enum VisionFonts {
    static let displayName = "Fraunces-SemiBold"

    /// Every bundled face in `Resources/Fonts`: Fraunces 400/600/700 and Inter 400, 400 italic,
    /// 500, 600 and 700, the faces `styles/fonts.css` ships.
    static let bundledFaces = [
        "Fraunces-Regular", "Fraunces-SemiBold", "Fraunces-Bold",
        "Inter-Regular", "Inter-Italic", "Inter-Medium", "Inter-SemiBold", "Inter-Bold",
    ]

    /// The bundled faces that are usable by PostScript name, after registering the files once.
    private nonisolated static let registered: Set<String> = registeredFaces()

    private nonisolated static func registeredFaces() -> Set<String> {
        var available = Set<String>()
        for name in bundledFaces {
            guard let url = Bundle.module.url(forResource: name, withExtension: "ttf", subdirectory: "Fonts")
            else { continue }
            if CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
                || (CTFontCopyPostScriptName(CTFontCreateWithName(name as CFString, 12, nil)) as String?) == name
            {
                available.insert(name)
            }
        }
        return available
    }

    /// Whether a bundled face registered (registering the files on first use).
    nonisolated static func isAvailable(_ name: String) -> Bool { registered.contains(name) }

    /// `type-large-title`, `type-title-1/2/3`: Fraunces 600 at the web size, scaled with
    /// Dynamic Type relative to `style`.
    static func display(_ size: CGFloat, relativeTo style: Font.TextStyle) -> Font {
        registered.contains(displayName)
            ? Font.custom(displayName, size: size, relativeTo: style)
            : Font.custom("Iowan Old Style", size: size, relativeTo: style).weight(.semibold)
    }

    /// The Inter face for a CSS weight (400, 500, 600 and 700 are bundled; others round to them).
    nonisolated static func bodyFaceName(weight: Int) -> String {
        switch weight {
        case ..<450: return "Inter-Regular"
        case ..<550: return "Inter-Medium"
        case ..<650: return "Inter-SemiBold"
        default: return "Inter-Bold"
        }
    }

    /// `type-headline`, `-body`, `-callout`, `-footnote`, `-caption`: Inter at the web size and
    /// weight, scaled with Dynamic Type relative to `style`. Falls back to the system font.
    nonisolated static func body(_ size: CGFloat, weight: Int = 400, relativeTo style: Font.TextStyle) -> Font {
        let name = bodyFaceName(weight: weight)
        return registered.contains(name)
            ? Font.custom(name, size: size, relativeTo: style)
            : Font.system(size: size, weight: systemWeight(weight))
    }

    /// A role of the web's type ramp (`DesignTokens.Typography`). Tracking and line height are not part
    /// of a `Font`: apply `style.tracking * style.size` with `.tracking(_:)` and the line height
    /// with `.lineSpacing(_:)`.
    static func font(_ style: TypeStyle, relativeTo textStyle: Font.TextStyle) -> Font {
        switch style.face {
        case .display: return display(CGFloat(style.size), relativeTo: textStyle)
        case .body: return body(CGFloat(style.size), weight: style.weight, relativeTo: textStyle)
        }
    }

    private nonisolated static func systemWeight(_ weight: Int) -> Font.Weight {
        switch weight {
        case ..<450: return .regular
        case ..<550: return .medium
        case ..<650: return .semibold
        default: return .bold
        }
    }
}

private extension CTFont {
}

extension Font {
    // Pure font values, nonisolated so test argument lists and other non-main-actor code can
    // build them with the UI's default main-actor isolation.
    /// `type-large-title`: page titles.
    nonisolated static var visionLargeTitle: Font { VisionFonts.display(32, relativeTo: .largeTitle) }
    /// `font-display type-headline`: the topbar's scrolled page title.
    nonisolated static var visionDisplayHeadline: Font { VisionFonts.display(14, relativeTo: .headline) }
    /// `type-title-1`: stat-card values and the onboarding welcome.
    nonisolated static var visionTitle1: Font { VisionFonts.display(24, relativeTo: .title) }
    /// `type-title-3`: `CardTitle variant="sm"` and `ChartCard` titles.
    nonisolated static var visionTitle3: Font { VisionFonts.display(17, relativeTo: .title3) }
    /// `type-title-2`: `CardTitle`'s default.
    nonisolated static var visionCardTitle: Font { VisionFonts.display(20, relativeTo: .title2) }

    // The text roles at the token sizes (`DesignTokens.Typography`) in the system face. The macOS
    // text styles are 1 to 2 pt smaller (`.body` 13, `.callout` 12, `.footnote` and `.caption`
    // 10), which made labels above figures the smallest text on a page and inverted label and
    // detail sizes. Weight stays with the call site (`.weight(_:)`), as with the text styles.
    /// `type-body`: 14 pt; also the shell's default text size.
    nonisolated static var visionBody: Font { .system(size: CGFloat(DesignTokens.Typography.body.size)) }
    /// `type-callout`: 13 pt.
    nonisolated static var visionCallout: Font { .system(size: CGFloat(DesignTokens.Typography.callout.size)) }
    /// `type-footnote`: 12 pt.
    nonisolated static var visionFootnote: Font { .system(size: CGFloat(DesignTokens.Typography.footnote.size)) }
    /// `type-caption`: 11 pt.
    nonisolated static var visionCaption: Font { .system(size: CGFloat(DesignTokens.Typography.caption.size)) }
}

/// The parts of a `type-*` role that a `Font` cannot carry: tracking (`letter-spacing`, in em) and
/// the extra leading that brings a line up to the role's `line-height`.
nonisolated enum VisionTextRoleMetrics {
    /// `letter-spacing` in points.
    static func tracking(_ style: TypeStyle) -> CGFloat { CGFloat(style.tracking * style.size) }

    /// Extra space between lines: the role's line height less the face's natural line height
    /// (ascent + descent + leading of the bundled face, else the system font), never negative.
    static func lineSpacing(_ style: TypeStyle) -> CGFloat {
        max(0, CGFloat(style.lineHeight) - naturalLineHeight(style))
    }

    /// The line height the face gives on its own: ascent + descent + leading.
    static func naturalLineHeight(_ style: TypeStyle) -> CGFloat {
        let size = CGFloat(style.size)
        let name = style.face == .display ? VisionFonts.displayName : VisionFonts.bodyFaceName(weight: style.weight)
        let bundled = VisionFonts.isAvailable(name) ? NSFont(name: name, size: size) : nil
        let font = bundled ?? NSFont.systemFont(ofSize: size)
        return font.ascender - font.descender + font.leading
    }
}

extension View {
    /// Applies a whole `type-*` role: face, size and weight, tracking, and line height.
    func visionTextRole(_ style: TypeStyle, relativeTo textStyle: Font.TextStyle) -> some View {
        font(VisionFonts.font(style, relativeTo: textStyle))
            .tracking(VisionTextRoleMetrics.tracking(style))
            .lineSpacing(VisionTextRoleMetrics.lineSpacing(style))
    }
}

/// The label above a figure ("Value", "Investment return", "Total outstanding"): `type-footnote`
/// at 500 in the secondary label colour. Labels in the 10 pt caption style and the tertiary colour
/// read as the least important text on the page, smaller even than the detail line under them.
private struct VisionFigureLabel: ViewModifier {
    @Environment(\.visionTheme) private var theme

    func body(content: Content) -> some View {
        content
            .font(.visionFootnote.weight(.medium))
            .foregroundStyle(theme.secondaryLabel)
    }
}

extension View {
    /// The shared label style above a financial figure.
    func visionFigureLabel() -> some View { modifier(VisionFigureLabel()) }
}

import Charts
import SwiftUI
import VisionNativeCore

/// lib/motion.ts and tokens.css curves and durations.
nonisolated enum VisionMotion {
    /// `easings.outExpo` / `--ease-out-expo`.
    static func outExpo(_ duration: Double) -> Animation { .visionCurve(DesignTokens.Ease.outExpo, duration: duration) }
    /// `--ease-glide`.
    static func glide(_ duration: Double) -> Animation { .visionCurve(DesignTokens.Ease.glide, duration: duration) }
    /// `durations.page`.
    static let page = 0.52
    /// `--duration-reveal`.
    static let reveal = DesignTokens.Duration.reveal
}

/// `DonutChart`'s hover motion: the hovered arc grows by `whileHover: { scale: 1.045 }` over
/// `durations.slow` on out-expo, and the hollow's content swaps through `AnimatePresence
/// mode="wait"`: the old content fades out over `durations.fast`, then the new one fades and scales
/// in from 0.96 over the same time. Under Reduce Motion nothing grows and the swap is instant.
enum DonutHoverMotion {
    static let restingOuter = 0.93
    static func outer(hovered: Bool, reduceMotion: Bool) -> Double {
        hovered && !reduceMotion ? restingOuter * 1.045 : restingOuter
    }
    static func arc(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : VisionMotion.outExpo(DesignTokens.Duration.slow)
    }
    static func center(reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .identity }
        let fast = DesignTokens.Duration.fast
        return .asymmetric(
            insertion: .opacity.combined(with: .scale(scale: 0.96))
                .animation(VisionMotion.outExpo(fast).delay(fast)),
            removal: .opacity.animation(VisionMotion.outExpo(fast)))
    }
}

/// PageTransition: each pathname enters with opacity 0 → 1 and y 14 → 0 over 0.52 s on the
/// out-expo curve; enter-only, and none under Reduce Motion. The web's scale 0.995 → 1 is left
/// out: an invisible half-percent.
struct PageEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View { content.layerMotion(.page, isOn: !reduceMotion) }
}

/// RollingNumber: every digit is a reel of 0–9 that rolls to its value (from 0 on first
/// appearance) over 0.6 s on the glide curve; reels keep their place from the right so
/// 999 → 1.000 rolls rather than jumps. A currency symbol is smaller and raised and the
/// decimal part is smaller and dimmed, as with `formatToParts`. VoiceOver reads the value.
struct RollingNumber: View {
    let value: String
    var decimalSeparator: Character?
    var animate = true
    /// The display face the figure is drawn in (see `MoneyDisplaySize`); nil keeps the caller's `.font`.
    var display: MoneyDisplaySize?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.visionTheme) private var theme

    /// Printed pages and reduced motion show the final figures without reels.
    private var rolls: Bool { animate && !reduceMotion && !theme.isPrintReport }

    enum Role { case plain, currency, minor }

    var body: some View {
        let characters = Array(value)
        let roles = Self.roles(characters, decimalSeparator: decimalSeparator)
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            ForEach(Array(characters.enumerated()), id: \.offset) { index, character in
                styled(character, role: roles[index])
                    // Identity from the right keeps a reel when the string grows.
                    .id(characters.count - index)
            }
        }
        .modifier(DisplayFontModifier(display: display))
        .monospacedDigit()
        .lineLimit(1)
        .fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(value)
    }

    @ViewBuilder
    private func styled(_ character: Character, role: Role) -> some View {
        let glyph = glyphView(character)
        switch role {
        case .plain: glyph
        case .currency:
            // `text-[0.85em]`: a smaller glyph. Text scale resizes the layout too; a scale
            // effect left each glyph's full-size slot, which spread the figures apart.
            if let display {
                glyph.font(display.font(scale: MoneyDisplaySize.currencyScale)).padding(.trailing, 1)
            } else {
                glyph.fontWeight(.medium).textScale(.secondary).padding(.trailing, 1)
            }
        case .minor:
            if let display {
                glyph.font(display.font(scale: MoneyDisplaySize.fractionScale))
            } else {
                glyph.textScale(.secondary)
            }
        }
    }

    @ViewBuilder
    private func glyphView(_ character: Character) -> some View {
        if let digit = character.wholeNumberValue, character.isASCII, rolls {
            DigitReel(digit: digit)
        } else {
            Text(String(character))
        }
    }

    static func roles(_ characters: [Character], decimalSeparator: Character?) -> [Role] {
        var roles = [Role](repeating: .plain, count: characters.count)
        for (index, character) in characters.enumerated()
        where character.unicodeScalars.contains(where: { $0.properties.generalCategory == .currencySymbol }) {
            roles[index] = .currency
        }
        if let separator = decimalSeparator, let last = characters.lastIndex(of: separator) {
            var index = last
            while index < characters.count, characters[index] == separator || characters[index].isNumber {
                roles[index] = .minor
                index += 1
            }
        }
        return roles
    }
}

/// One digit: a vertical strip of 0–9, clipped to the digit it stands at.
private struct DigitReel: View {
    let digit: Int

    var body: some View {
        Text(verbatim: "0")
            .hidden()
            .overlay(alignment: .top) {
                VStack(spacing: 0) {
                    ForEach(0..<10, id: \.self) { Text(verbatim: String($0)) }
                }
                .fixedSize()
                .layerMotion(.digit(digit))
                .alignmentGuide(.top) { $0.height * CGFloat(digit) / 10 }
                .animation(nil, value: digit)
            }
            .clipped()
            .accessibilityHidden(true)
    }
}

/// The web charts' first-presentation entrance (`ChartReveal`, `BarChart`'s grow): lines and areas
/// sweep in from the left over `durations.page`; bars grow up from the baseline over
/// `durations.normal`. Only the plot area moves, so the axes stay still. It plays once per
/// appearance: hover and data refreshes never restart it. Printed pages and Reduce Motion show the
/// final state at once.
struct ChartEntrance: ViewModifier {
    /// nil: no entrance, and nothing clips the plot.
    let motion: LayerMotion?
    /// What enters with the marks: see `VisionLineChart`.
    let drawings: [ChartDrawing]
    let marksOnTop: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.visionTheme) private var theme
    @Environment(\.chartIsStill) private var isStill

    func body(content: Content) -> some View {
        content.chartPlotStyle { marks in
            let plot =
                marks
                .background { if marksOnTop { ChartPicture(drawings: drawings) } }
                .overlay { if !marksOnTop, !drawings.isEmpty { ChartPicture(drawings: drawings) } }
            switch motion {
            case let motion? where !isStill && !theme.isPrintReport:
                plot.layerMotion(motion, isOn: !reduceMotion).clipShape(Rectangle())
            case _?: plot.clipShape(Rectangle())
            case nil: plot
            }
        }
    }
}

extension View {
    /// The chart's one-time entrance; see `ChartEntrance`.
    func chartEntrance(_ motion: LayerMotion?, drawings: [ChartDrawing] = [], marksOnTop: Bool = false) -> some View {
        modifier(ChartEntrance(motion: motion, drawings: drawings, marksOnTop: marksOnTop))
    }
}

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
/// out: an invisible half-percent, it made every layer of the screen re-render each frame.
/// The screen always settles on appear; Reduce Motion only decides whether it animates there, so
/// turning the preference off while the screen stays mounted cannot hide it.
struct PageEntrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var entered = false

    static func shown(entered: Bool, reduceMotion: Bool) -> Bool { entered || reduceMotion }
    /// The animation to settle with, or nil to settle at once.
    static func settleAnimation(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : VisionMotion.outExpo(VisionMotion.page)
    }

    func body(content: Content) -> some View {
        let shown = Self.shown(entered: entered, reduceMotion: reduceMotion)
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 14)
            .onAppear {
                withAnimation(Self.settleAnimation(reduceMotion: reduceMotion)) { entered = true }
            }
    }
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
    @State private var settled = false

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
        .onAppear {
            // Always settle, so reels drawn later (Reduce Motion turned off while mounted) show
            // the value rather than zeros. Only a rolling figure waits a turn to roll from 0.
            if rolls {
                DispatchQueue.main.async { settled = true }
            } else {
                settled = true
            }
        }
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
            DigitReel(digit: settled ? digit : 0)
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

/// One digit: a clipped vertical strip of 0–9 offset by the digit's height.
private struct DigitReel: View {
    let digit: Int

    var body: some View {
        Text("0")
            .hidden()
            .overlay(alignment: .top) {
                GeometryReader { proxy in
                    VStack(spacing: 0) {
                        ForEach(0..<10, id: \.self) { value in
                            Text(String(value)).frame(height: proxy.size.height)
                        }
                    }
                    .offset(y: -CGFloat(digit) * proxy.size.height)
                    .animation(VisionMotion.glide(VisionMotion.reveal), value: digit)
                }
            }
            .clipped()
            .accessibilityHidden(true)
    }
}

/// The web charts' first-presentation entrance (`ChartReveal`, `BarChart`'s grow): lines and areas
/// sweep in from the left over `durations.page`; bars grow up from the baseline over
/// `durations.normal`. Only the plot area is clipped, so the axes stay still. It plays once per
/// appearance: hover and data refreshes never restart it. Printed pages and Reduce Motion show the
/// final state at once, and the clip always settles, so turning Reduce Motion off mid-way cannot
/// leave the plot hidden. The clip is a rectangle, not a `mask`: a mask stayed after the entrance and
/// had the plot drawn apart and combined with it for every frame the chart was in.
struct ChartEntrance: ViewModifier {
    nonisolated enum Style { case sweep, grow }
    /// nil: no entrance (a sparkline).
    let style: Style?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.visionTheme) private var theme
    @Environment(\.chartIsStill) private var isStill
    @State private var progress: CGFloat = 0

    func body(content: Content) -> some View {
        let shown = style == nil || reduceMotion || isStill || theme.isPrintReport ? 1 : progress
        content
            .chartPlotStyle { plot in plot.clipShape(ChartEntranceClip(style: style, shown: shown)) }
            .onAppear {
                let duration = style == .sweep ? VisionMotion.page : DesignTokens.Duration.normal
                withAnimation(reduceMotion ? nil : VisionMotion.outExpo(duration)) { progress = 1 }
            }
    }
}

/// The part of the plot `ChartEntrance` shows: from the left edge, or up from the baseline.
nonisolated struct ChartEntranceClip: Shape {
    let style: ChartEntrance.Style?
    /// 0 hides the plot, 1 shows all of it.
    var shown: CGFloat
    var animatableData: CGFloat {  // lint:allow dead-declaration SwiftUI reads it to animate the shape
        get { shown }
        set { shown = newValue }
    }

    func path(in rect: CGRect) -> Path {
        switch style {
        case .sweep, nil:
            Path(CGRect(x: rect.minX, y: rect.minY, width: rect.width * shown, height: rect.height))
        case .grow:
            Path(
                CGRect(x: rect.minX, y: rect.maxY - rect.height * shown, width: rect.width, height: rect.height * shown))
        }
    }
}

extension View {
    /// The chart's one-time entrance; see `ChartEntrance`.
    func chartEntrance(_ style: ChartEntrance.Style?) -> some View { modifier(ChartEntrance(style: style)) }
}

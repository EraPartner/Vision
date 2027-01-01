import AppKit
import SwiftUI
import VisionNativeCore

/// A size of the display face (Fraunces, `type-large-title` to `type-title-3`) for money drawn in
/// it. SwiftUI's `textScale` does not resize a custom face, so the fraction (`text-[0.88em]`) and
/// the currency symbol (`text-[0.85em]`) take an explicit smaller size of the same face.
enum MoneyDisplaySize: Sendable {
    case largeTitle
    case title1
    case title2
    case title3

    private var style: TypeStyle {
        switch self {
        case .largeTitle: return DesignTokens.Typography.largeTitle
        case .title1: return DesignTokens.Typography.title1
        case .title2: return DesignTokens.Typography.title2
        case .title3: return DesignTokens.Typography.title3
        }
    }

    private var textStyle: Font.TextStyle {
        switch self {
        case .largeTitle: return .largeTitle
        case .title1: return .title
        case .title2: return .title2
        case .title3: return .title3
        }
    }

    /// The face at the ramp size times `scale`.
    func font(scale: CGFloat = 1) -> Font {
        VisionFonts.display(CGFloat(style.size) * scale, relativeTo: textStyle)
    }

    /// `Money`'s fraction: `text-[0.88em]`.
    static let fractionScale: CGFloat = 0.88
    /// `Money`'s currency symbol: `text-[0.85em]`.
    static let currencyScale: CGFloat = 0.85
}

/// Gain above zero, loss below, neutral at zero: one rule for every coloured amount, so a loss
/// reads as a loss on the Dashboard, Portfolio, Transactions and the account ledger alike.
nonisolated enum MoneyTone: Equatable, Sendable {
    case gain, loss, neutral

    init(_ amount: Decimal) {
        self = amount > 0 ? .gain : amount < 0 ? .loss : .neutral
    }
}

extension MoneyTone {
    func color(_ theme: VisionTheme, neutral: Color) -> Color {
        switch self {
        case .gain: return theme.gain
        case .loss: return theme.loss
        case .neutral: return neutral
        }
    }
}

/// `<Money amount currency signed />`: the amount in the app's number format and decimal
/// places, in tabular digits, coloured by `MoneyTone` (gain above zero, loss below, the label
/// colour at zero) unless `colored` is off.
struct MoneyText: View {
    let amount: Decimal
    let currency: CurrencyCode
    let settings: NativeAppSettings
    var signed = true
    /// Positive amounts take the gain colour and negative ones the loss colour; a total may opt out.
    var colored = true
    /// Hero figures roll their digits (`RollingNumber`), as `fmtParts` values do on the web.
    var rolling = false
    /// The display face the amount is drawn in, when it is one of the ramp's titles; the small
    /// fraction and symbol need it (see `MoneyDisplaySize`). Nil keeps the surrounding `.font`.
    var display: MoneyDisplaySize?
    /// Spending pace is a positive magnitude. Keep its displayed value unsigned but its tone consistent with ledger debits.
    var isExpenseMagnitude = false
    /// Reserve a separate suffix column only in tabular layouts with enough space.
    var alignedCurrency = false
    /// The figure's weight when it is not that of the surrounding font. The cents need to know it, and
    /// a view does not see a `.fontWeight` around it.
    var weight: Font.Weight?
    /// The colour of a zero, where it is not the label colour.
    var neutral: Color?
    @Environment(\.visionTheme) var theme
    @Environment(\.accessibilityEnabled) private var isAssisted
    @Environment(\.font) private var font
    @Environment(\.fontResolutionContext) private var fontContext

    var body: some View {
        let small = display == nil ? MoneySmallFonts.fonts(beside: font, weight: weight, in: fontContext) : nil
        let text = Self.text(amount, currency: currency, settings: settings, signed: signed)
        let separator = settings.numberFormat.locale.decimalSeparator?.first
        let color = color(theme)
        Group {
            if rolling {
                RollingNumber(value: text, decimalSeparator: separator, display: display)
            } else if alignedCurrency {
                // In a column too narrow for both, the number shrinks or is cut and the currency stays.
                let columns = columns(theme: theme, small: small)
                let figure = HStack(alignment: .firstTextBaseline, spacing: Self.currencyGap) {
                    columns.figure.lineLimit(1)
                    if let currency = columns.currency {
                        currency
                            .fixedSize()
                            .frame(minWidth: Self.currencyWidth, alignment: .trailing)
                            .layoutPriority(1)
                    }
                }
                if isAssisted {
                    figure.accessibilityElement(children: .ignore).accessibilityLabel(Text(verbatim: text))
                } else {
                    figure
                }
            } else {
                Self.styled(text, decimalSeparator: separator, color: color, display: display, weight: weight, small: small)
                    .monospacedDigit().lineLimit(1)
            }
        }
        .modifier(DisplayFontModifier(display: display))
        .foregroundStyle(color)
    }

    private func color(_ theme: VisionTheme) -> Color {
        guard colored else { return theme.foreground }
        let visible = VisionFormat.displayValue(amount, fractionDigits: settings.showDecimalPlaces)
        return MoneyTone(isExpenseMagnitude ? -abs(visible) : visible).color(theme, neutral: neutral ?? theme.foreground)
    }

    /// The least width of a currency in a column of its own, and the gap before it.
    static let currencyWidth: CGFloat = 24
    static let currencyGap: CGFloat = 4

    /// The number, and the currency that follows it in a column of its own.
    func columns(theme: VisionTheme, small: MoneySmallFonts?) -> (figure: Text, currency: Text?) {
        let text = Self.text(amount, currency: currency, settings: settings, signed: signed)
        let end = text.lastIndex(where: \.isNumber).map(text.index(after:)) ?? text.endIndex
        let suffix = text[end...].trimmingCharacters(in: .whitespaces)
        let color = color(theme)
        let figure = Self.styled(
            String(text[..<end]), decimalSeparator: settings.numberFormat.locale.decimalSeparator?.first, color: color,
            weight: weight, small: small)
        return (
            figure.monospacedDigit(),
            suffix.isEmpty ? nil : Self.run(suffix, role: .currency, display: nil, small: small).foregroundStyle(color))
    }

    /// Money.tsx micro-typography in one `Text`, so it still truncates and reads as one
    /// value: the currency symbol is smaller and medium weight, the decimal separator and
    /// fraction smaller. Neither is dimmed any more: at 85 % and 75 % opacity a gain's symbol
    /// and cents fell to 3.95:1 and 3.26:1 on a white card (frontend audit 2026-12-12, #3).
    static func styled(
        _ text: String, decimalSeparator: Character?, color: Color, display: MoneyDisplaySize? = nil,
        weight: Font.Weight? = nil, small: MoneySmallFonts? = nil
    ) -> Text {
        let characters = Array(text)
        let roles = RollingNumber.roles(characters, decimalSeparator: decimalSeparator)
        if let small { return small.joined(characters, roles: roles, color: color) }
        var result: Text?
        var start = 0
        while start < characters.count {
            var end = start + 1
            while end < characters.count, roles[end] == roles[start] { end += 1 }
            // Every run takes `color`: a caller that styled only the fraction showed "+27.000" in
            // the label colour and ",00 €" in gain gold.
            let part = run(String(characters[start..<end]), role: roles[start], display: display, weight: weight)
                .foregroundStyle(color)
            // Text in Text is looked up as a localised key each time, so only what must be joined is.
            result = result.map { Text("\($0)\(part)") } ?? part
            start = end
        }
        return result ?? Text(verbatim: "")
    }

    private static func run(
        _ characters: String, role: RollingNumber.Role, display: MoneyDisplaySize?, weight: Font.Weight? = nil,
        small: MoneySmallFonts? = nil
    ) -> Text {
        let run = Text(verbatim: characters)
        switch role {
        case .plain: return weight.map { run.fontWeight($0) } ?? run
        case .currency:
            if let display { return run.font(display.font(scale: MoneyDisplaySize.currencyScale)) }
            if let small { return small.currency.applied(to: run) }
            return run.fontWeight(.medium).textScale(.secondary)
        case .minor:
            if let display { return run.font(display.font(scale: MoneyDisplaySize.fractionScale)) }
            return (weight.map { run.fontWeight($0) } ?? run).textScale(.secondary)
        }
    }

    /// The formatted amount, for labels and tests.
    static func text(_ amount: Decimal, currency: CurrencyCode, settings: NativeAppSettings, signed: Bool = true) -> String {
        MoneyTextCache.shared.text(
            amount, currency: currency, locale: settings.numberFormat.locale,
            fractionDigits: settings.showDecimalPlaces, signed: signed)
    }
}

/// The fonts of the cents and the currency sign beside a figure in the system's face.
///
/// `textScale(.secondary)` gives them, but the text system then makes a font anew every time it lays the
/// text out, up to a third of what a fast scroll through the ledger cost. These are the fonts it makes,
/// made once: the same size, weight and spacing, and the same pixels.
struct MoneySmallFonts {
    struct Face {
        let font: Font
        let tracking: CGFloat

        func applied(to text: Text) -> Text { text.font(font).tracking(tracking) }
    }

    let figure: Font
    let fraction: Face
    let currency: Face

    /// One text of the figure, its cents and its currency sign. Texts put into a text are looked up as
    /// a localised string at every layout.
    func joined(_ characters: [Character], roles: [RollingNumber.Role], color: Color) -> Text {
        var joined = AttributedString()
        var start = 0
        while start < characters.count {
            var end = start + 1
            while end < characters.count, roles[end] == roles[start] { end += 1 }
            var run = AttributedString(String(characters[start..<end]))
            switch roles[start] {
            case .plain: run.swiftUI.font = figure
            case .minor:
                run.swiftUI.font = fraction.font
                run.swiftUI.tracking = fraction.tracking
            case .currency:
                run.swiftUI.font = currency.font
                run.swiftUI.tracking = currency.tracking
            }
            joined.append(run)
            start = end
        }
        joined.swiftUI.foregroundColor = color
        return Text(joined)
    }

    private struct Key: Equatable {
        let font: Font?
        let weight: Font.Weight?
        let context: Font.Context
    }

    /// A few dozen at most, and not a dictionary: with fonts as its keys the app ended at random while it
    /// started (3 of 18 launches, against none of 18 with this list).
    @MainActor private static var made: [(key: Key, fonts: MoneySmallFonts?)] = []
    private static let capacity = 64

    /// Nil where the system's smaller text is not a plain font: another face, a heavier one, or a size
    /// outside 11 to 14 points, the app's text roles. Those keep `textScale`.
    @MainActor static func fonts(beside font: Font?, weight: Font.Weight?, in context: Font.Context) -> MoneySmallFonts? {
        let key = Key(font: font, weight: weight, context: context)
        if let known = made.first(where: { $0.key == key }) { return known.fonts }
        let beside = font ?? .body
        let figure = weight.map { beside.weight($0) } ?? beside
        let fonts = Self(beside: figure.resolve(in: context), figure: figure.monospacedDigit())
        if made.count >= capacity { made.removeAll() }
        made.append((key, fonts))
        return fonts
    }

    private init?(beside figure: Font.Resolved, figure font: Font) {
        self.figure = font
        let traits = CTFontCopyTraits(figure.ctFont) as NSDictionary
        let isSystemFace = (CTFontCopyFamilyName(figure.ctFont) as String).hasPrefix(".")
        guard isSystemFace, !figure.isItalic, (11...14).contains(figure.pointSize),
            let weight = traits[kCTFontWeightTrait] as? CGFloat,
            let fraction = Self.face(size: figure.pointSize, weight: weight),
            let currency = Self.face(size: figure.pointSize, weight: NSFont.Weight.medium.rawValue)
        else { return nil }
        self.fraction = fraction
        self.currency = currency
    }

    private struct Recipe {
        let beside: NSFont.Weight
        let scale: CGFloat
        let weight: CGFloat
        let tracking: CGFloat
    }

    private static let recipes = [
        Recipe(beside: .regular, scale: 0.8, weight: 0.21, tracking: 0.25),
        Recipe(beside: .medium, scale: 0.8, weight: 0.29, tracking: 0.43),
        Recipe(beside: .semibold, scale: 0.84, weight: 0.4, tracking: 0),
        Recipe(beside: .bold, scale: 0.85, weight: 0.45, tracking: -0.04),
    ]

    private static func face(size: CGFloat, weight: CGFloat) -> Face? {
        // A resolved weight is off in its last digits.
        guard let recipe = recipes.first(where: { abs($0.beside.rawValue - weight) < 0.01 }) else { return nil }
        let font = NSFont.monospacedDigitSystemFont(ofSize: size * recipe.scale, weight: NSFont.Weight(rawValue: recipe.weight))
        return Face(font: Font(font), tracking: recipe.tracking)
    }
}

/// Applies the display face of a `MoneyDisplaySize`, if any, to the amount.
struct DisplayFontModifier: ViewModifier {
    let display: MoneyDisplaySize?

    func body(content: Content) -> some View {
        if let display {
            content.font(display.font())
        } else {
            content
        }
    }
}

/// The locale of the screen's language, for weekday names (`appLanguageToLocale`).
enum LanguageLocale {
    static func locale(_ language: NativeLanguage) -> Locale {
        switch language {
        case .nl: return Locale(identifier: "nl_NL")
        case .en: return Locale(identifier: "en_US")
        }
    }

    /// `Intl.DateTimeFormat(locale, { weekday: "short" })`.
    static func shortWeekday(_ date: Date, language: NativeLanguage, calendar: Calendar) -> String {
        let style = Date.FormatStyle(locale: locale(language), calendar: calendar, timeZone: calendar.timeZone)
            .weekday(.abbreviated)
        return date.formatted(style)
    }
}

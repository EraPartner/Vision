import Foundation

/// One text of a report. The section says what stands there; the reader's language decides the
/// words and how a number, an amount and a date are written.
public indirect enum NativeReportText: Codable, Equatable, Sendable {
    /// A name, a symbol or another text of the user's own, shown as it is.
    case verbatim(String)
    /// A text of the string tables, with its `{name}` places filled.
    case words(NativeTextKey, [String: NativeReportText])
    /// A number grouped by thousands, with at most three decimals.
    case count(Double)
    /// An amount with its ISO currency code before it.
    case money(Double, String)
    /// A percentage (`12.5` is 12.5%); a signed one always shows its sign.
    case percent(Double, digits: Int, isSigned: Bool)
    case day(NativeReportDay, NativeReportDayStyle)
    /// A month of a year, as `Jan'25`.
    case month(year: Int, month: Int)
    case list([NativeReportText], separator: String)

    public static func words(_ key: NativeTextKey) -> NativeReportText { .words(key, [:]) }
    /// Nothing to show.
    public static let none = NativeReportText.verbatim("—")
    public static let empty = NativeReportText.verbatim("")
}

/// A calendar day; the weekday counts from Sunday, 0.
public struct NativeReportDay: Codable, Equatable, Sendable {
    public let year: Int
    public let month: Int
    public let day: Int
    public let weekday: Int

    public init(year: Int, month: Int, day: Int, weekday: Int) {
        self.year = year
        self.month = month
        self.day = day
        self.weekday = weekday
    }
}

public enum NativeReportDayStyle: String, Codable, Sendable {
    /// `12 Jan 2025`, in tables.
    case table
    /// `Jan 12, 2025`, on the cover.
    case short
    /// `January 12, 2025`.
    case long
    /// `Sunday, January 12, 2025`.
    case weekday
}

/// Writes report texts in the reader's language.
public struct NativeReportWriter: Sendable {
    let strings: any Localizing

    public init(strings: any Localizing) { self.strings = strings }

    private var isDutch: Bool { strings.language == .nl }

    public func text(_ text: NativeReportText) -> String {
        switch text {
        case .verbatim(let text): return text
        case .words(let key, let values): return strings.t(key, values.mapValues { self.text($0) })
        case .count(let value): return number(value, minimumFraction: 0, maximumFraction: 3)
        case .money(let amount, let code):
            // A narrow space after the minus and a fixed space after the code keep an amount on one line.
            let sign = amount < 0 ? "-\u{202F}" : ""
            return "\(sign)\(code)\u{00A0}\(number(abs(amount), minimumFraction: 2, maximumFraction: 2))"
        case .percent(let value, let digits, let isSigned):
            let sign = value < 0 ? "-" : isSigned ? "+" : ""
            return "\(sign)\(number(abs(value), minimumFraction: digits, maximumFraction: digits, isGrouped: false))%"
        case .day(let day, let style): return self.day(day, style)
        case .month(let year, let month):
            return "\(shortMonth(month))'\(String(year).dropFirst(2))"
        case .list(let texts, let separator): return texts.map { self.text($0) }.joined(separator: separator)
        }
    }

    /// The number rounded half away from zero, with this language's marks.
    func number(_ value: Double, minimumFraction: Int, maximumFraction: Int, isGrouped: Bool = true) -> String {
        guard value.isFinite, let decimal = try? PrecisionDecimal(value) else { return "—" }
        let rounded = decimal.toDecimalPlaces(maximumFraction, .halfUp)
        let parts = rounded.abs.description.split(separator: ".")
        var whole = parts.first.map(String.init) ?? "0"
        var fraction = parts.count > 1 ? String(parts[1]) : ""
        fraction += String(repeating: "0", count: max(0, minimumFraction - fraction.count))
        if isGrouped {
            var grouped = ""
            for (offset, digit) in whole.reversed().enumerated() {
                if offset > 0, offset.isMultiple(of: 3) { grouped.append(isDutch ? "." : ",") }
                grouped.append(digit)
            }
            whole = String(grouped.reversed())
        }
        let sign = value < 0 && !rounded.isZero ? "-" : ""
        return sign + whole + (fraction.isEmpty ? "" : (isDutch ? "," : ".") + fraction)
    }

    private func longMonth(_ month: Int) -> String { Self.name(month, in: isDutch ? Self.dutchMonths : Self.englishMonths) }

    /// The first three letters; the Dutch abbreviation of maart is "mrt".
    private func shortMonth(_ month: Int) -> String {
        isDutch && month == 3 ? "mrt" : String(longMonth(month).prefix(3))
    }

    private func day(_ day: NativeReportDay, _ style: NativeReportDayStyle) -> String {
        let weekday = Self.name(day.weekday + 1, in: isDutch ? Self.dutchWeekdays : Self.englishWeekdays)
        switch (style, isDutch) {
        case (.table, true), (.short, true): return "\(day.day) \(shortMonth(day.month)) \(day.year)"
        case (.long, true): return "\(day.day) \(longMonth(day.month)) \(day.year)"
        case (.weekday, true): return "\(weekday) \(day.day) \(longMonth(day.month)) \(day.year)"
        // The British abbreviation of September has four letters.
        case (.table, false): return "\(day.day) \(day.month == 9 ? "Sept" : shortMonth(day.month)) \(day.year)"
        case (.short, false): return "\(shortMonth(day.month)) \(day.day), \(day.year)"
        case (.long, false): return "\(longMonth(day.month)) \(day.day), \(day.year)"
        case (.weekday, false): return "\(weekday), \(longMonth(day.month)) \(day.day), \(day.year)"
        }
    }

    private static func name(_ number: Int, in names: [String]) -> String {
        names.indices.contains(number - 1) ? names[number - 1] : "—"
    }

    private static let englishMonths = [
        "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November",
        "December",
    ]
    private static let dutchMonths = [
        "januari", "februari", "maart", "april", "mei", "juni", "juli", "augustus", "september", "oktober", "november",
        "december",
    ]
    private static let englishWeekdays = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
    private static let dutchWeekdays = ["zondag", "maandag", "dinsdag", "woensdag", "donderdag", "vrijdag", "zaterdag"]
}

/// Its key as text. The stored form of a report names its words this way.
extension NativeTextKey: Codable {}

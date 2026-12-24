import Foundation

/// A calendar-day helper refused its input: malformed day text, or a day outside the
/// epoch-millisecond range.
struct CalendarDaysError: Error, Equatable, Sendable {
    let message: String
}

/// Calendar-day math over `YYYY-MM-DD` text and day numbers, plus the epoch-millisecond codec
/// (ADR-276, ADR-277): `carriedEpochMilliseconds` and `utcDay(epochMilliseconds:)` produce the
/// epoch-millisecond numbers the market/research wire contract records, bounded to ±100,000,000
/// days, and exist only at those edges. Business math uses the
/// calendar-day helpers (`epochDay`, `adding`, `firstOfMonth`, `carriedDayNumber`), never the
/// epoch-millisecond form.
enum CalendarDays {
    static let millisecondsPerDay = 86_400_000
    /// The largest day number the epoch-millisecond codec holds, either side of the epoch; the
    /// calendar-day helpers have no such bound.
    static let dayLimit = 100_000_000
    /// A day or instant outside the epoch-millisecond codec's range.
    static let outOfRange = CalendarDaysError(message: "Invalid Date")

    static func floorDivide(_ value: Int, _ divisor: Int) -> Int {
        let quotient = value / divisor
        return value % divisor < 0 ? quotient - 1 : quotient
    }

    /// Epoch milliseconds of a UTC wall-clock time with a zero-based month: fields past their
    /// range carry over, and a year from 0 to 99 means 1900 to 1999.
    static func carriedEpochMilliseconds(
        year: Int, monthIndex: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0
    ) -> Int {
        let seconds = carriedDayNumber(year: year, monthIndex: monthIndex, day: day) * 86_400
            + hour * 3600 + minute * 60 + second
        return seconds * 1000
    }

    /// The carried civil day `carriedEpochMilliseconds` lands on, as a day number since 1970-01-01:
    /// month arithmetic without the epoch-millisecond representation (ADR-276).
    static func carriedDayNumber(year: Int, monthIndex: Int, day: Int) -> Int {
        let fullYear = (0...99).contains(year) ? 1900 + year : year
        let carriedYear = fullYear + floorDivide(monthIndex, 12)
        let month = monthIndex - floorDivide(monthIndex, 12) * 12 + 1
        return ImportInterop.daysFromCivil(year: carriedYear, month: month, day: 1) + day - 1
    }

    /// The three numbers of `YYYY-MM-DD`, not checked as a real date; nil for any other text.
    private static func fields(_ text: String) -> (year: Int, month: Int, day: Int)? {
        var digits = 0  // YYYYMMDD
        var place = 0
        for byte in text.utf8 {
            switch (place, byte) {
            case (4, UInt8(ascii: "-")), (7, UInt8(ascii: "-")): break
            case (4, _), (7, _), (10..., _): return nil
            case (_, UInt8(ascii: "0")...UInt8(ascii: "9")): digits = digits * 10 + Int(byte - UInt8(ascii: "0"))
            default: return nil  // lint:allow switch-default any other byte or number, not an enum
            }
            place += 1
        }
        return place == 10 ? (digits / 10_000, digits / 100 % 100, digits % 100) : nil
    }

    /// The three numbers of `YYYY-MM-DD`, not checked as a real date.
    static func parts(_ text: String) throws -> (year: Int, month: Int, day: Int) {
        guard let fields = fields(text) else { throw CalendarDaysError(message: "Expected YYYY-MM-DD, got: \(text)") }
        return fields
    }

    private static func isReal(_ year: Int, _ month: Int, _ day: Int) -> Bool {
        switch month {
        case 1, 3, 5, 7, 8, 10, 12: return (1...31).contains(day)
        case 4, 6, 9, 11: return (1...30).contains(day)
        case 2: return (1...(year % 4 == 0 && year % 100 != 0 || year % 400 == 0 ? 29 : 28)).contains(day)
        default: return false  // lint:allow switch-default any other byte or number, not an enum
        }
    }

    /// Whether the text is a real day in `YYYY-MM-DD` form.
    static func isDay(_ text: String) -> Bool { fields(text).map(isReal) ?? false }

    /// The day number of a strict, real `YYYY-MM-DD`.
    static func epochDay(_ text: String) throws -> Int {
        let (year, month, day) = try parts(text)
        guard isReal(year, month, day) else { throw CalendarDaysError(message: "Invalid calendar date: \(text)") }
        return ImportInterop.daysFromCivil(year: year, month: month, day: day)
    }

    /// Positive when `to` is later.
    static func difference(from: String, to: String) throws -> Int {
        let end = try epochDay(to)
        return end - (try epochDay(from))
    }

    /// The day number's `YYYY-MM-DD`, within the range the epoch-millisecond codec holds.
    static func isoPrefix(dayNumber: Int) throws -> String {
        guard dayNumber.magnitude <= UInt(dayLimit) else { throw outOfRange }
        return FormulaSemantics.CalendarDay(dayNumber: dayNumber).isoPrefix
    }

    /// `addDaysYmd(text, days)`.
    static func adding(_ days: Int, to text: String) throws -> String {
        try isoPrefix(dayNumber: try epochDay(text) + days)
    }

    private static func padded(_ value: Int, _ width: Int) -> String {
        let text = String(value)
        return String(repeating: "0", count: Swift.max(0, width - text.count)) + text
    }

    /// The first day of the month `monthOffset` months from the one `text` names.
    static func firstOfMonth(_ text: String, monthOffset: Int = 0) throws -> String {
        let (year, month, _) = try parts(text)
        let dayNumber = carriedDayNumber(year: year, monthIndex: month - 1 + monthOffset, day: 1)
        let first = FormulaSemantics.CalendarDay(dayNumber: dayNumber)
        return "\(padded(first.year, 4))-\(padded(first.month, 2))-01"
    }

    /// `epochMsToUtcYmd(ms)`: the epoch-millisecond codec's UTC day.
    static func utcDay(epochMilliseconds: Int) throws -> String {
        guard epochMilliseconds.magnitude <= UInt(dayLimit * millisecondsPerDay) else { throw outOfRange }
        return try isoPrefix(dayNumber: floorDivide(epochMilliseconds, millisecondsPerDay))
    }
}

/// The zone business dates are computed in (`APP_TIMEZONE`, ADR-009): storage is UTC,
/// business math uses this zone. The API is typed over `Date` (ADR-276); epoch milliseconds
/// exist only at the persistence and JSON edges, converted where they are read.
struct AppTimeZone: Equatable, Sendable {
    static let defaultIdentifier = "Europe/Brussels"

    /// The zone itself, for the default the identifier always resolves.
    init(zone: TimeZone) {
        self.zone = zone
    }

    /// `APP_TIMEZONE`'s default zone (ADR-009): the app timezone a backend read without a
    /// settings row of its own resolves through.
    static let app = AppTimeZone(zone: TimeZone(identifier: defaultIdentifier) ?? .current)

    struct Invalid: Error, Equatable, Sendable {
        let identifier: String
        var message: String { "Invalid APP_TIMEZONE: \(identifier). Use an IANA zone name (e.g. Europe/Brussels)." }
    }

    /// Wall-clock fields in the zone; `month` is 1 to 12.
    struct Parts: Equatable, Sendable {
        var year: Int
        var month: Int
        var day: Int
        var hour = 0
        var minute = 0
        var second = 0
    }

    let zone: TimeZone

    /// The configured zone, or the default when none is configured.
    init(identifier: String? = nil) throws {
        let name = identifier.flatMap { $0.isEmpty ? nil : $0 } ?? Self.defaultIdentifier
        guard let zone = TimeZone(identifier: name) else { throw Invalid(identifier: name) }
        self.zone = zone
    }

    /// The wall clock in the zone. A year before 1 is the year of its era, as the formatter
    /// the ported TypeScript read printed it.
    func parts(at instant: Date) -> Parts {
        let seconds = Int(instant.timeIntervalSince1970.rounded(.down))
        let local = seconds + zone.secondsFromGMT(for: instant)
        let dayNumber = CalendarDays.floorDivide(local, 86_400)
        let secondOfDay = local - dayNumber * 86_400
        let day = FormulaSemantics.CalendarDay(dayNumber: dayNumber)
        return Parts(
            year: day.year < 1 ? 1 - day.year : day.year, month: day.month, day: day.day,
            hour: secondOfDay / 3600, minute: secondOfDay % 3600 / 60, second: secondOfDay % 60)
    }

    private static func utcMilliseconds(_ parts: Parts) -> Int {
        CalendarDays.carriedEpochMilliseconds(
            year: parts.year, monthIndex: parts.month - 1, day: parts.day, hour: parts.hour, minute: parts.minute,
            second: parts.second)
    }

    /// The instant of a wall clock in the zone, by the same two corrections the ported
    /// TypeScript made, so a time a clock change skips or repeats resolves the same way.
    func instant(_ parts: Parts) -> Date {
        let target = Self.utcMilliseconds(parts)
        var milliseconds = target
        for _ in 0..<2 {
            let difference = target - Self.utcMilliseconds(self.parts(at: Self.instant(milliseconds: milliseconds)))
            if difference == 0 { break }
            milliseconds += difference
        }
        return Self.instant(milliseconds: milliseconds)
    }

    private static func instant(milliseconds: Int) -> Date {
        Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    }

    /// The calendar day in the zone.
    func day(at instant: Date) -> String {
        let parts = parts(at: instant)
        func padded(_ value: Int, _ width: Int) -> String {
            let text = String(value)
            return String(repeating: "0", count: Swift.max(0, width - text.count)) + text
        }
        return "\(padded(parts.year, 4))-\(padded(parts.month, 2))-\(padded(parts.day, 2))"
    }

    /// The one sanctioned source of "today" for business logic.
    func today(now: Date = Date()) -> String {
        day(at: now)
    }

    /// The instant the day starts in the zone.
    func startOfDay(_ text: String) throws -> Date {
        let (year, month, day) = try CalendarDays.parts(text)
        return instant(Parts(year: year, month: month, day: day))
    }
}

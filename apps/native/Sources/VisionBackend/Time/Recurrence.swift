import Foundation
import VisionNativeCore

/// `lib/calculations/recurrence.ts`: the planned-payment pattern grammar and its steppers.
/// The grammar lives in `parseStep`; `nextOccurrenceYmd` is the string-space stepper
/// `executePlanned` advances with, `expandOccurrences` the horizon walk
/// `plannedTotalsService` counts with, and `monthlyOccurrenceFactor` the monthly weight of
/// a cadence.
enum Recurrence {
    struct Step: Equatable, Sendable {
        enum Unit: Equatable, Sendable { case day, month }
        let unit: Unit
        /// Whole steps per occurrence (>= 1), `parseInt`'s double.
        let amount: Double
    }

    /// The named cadences of the grammar, keyed by their normalized form.
    static let named: [String: Step] = [
        "daily": Step(unit: .day, amount: 1), "weekly": Step(unit: .day, amount: 7),
        "biweekly": Step(unit: .day, amount: 14), "monthly": Step(unit: .month, amount: 1),
        "quarterly": Step(unit: .month, amount: 3), "yearly": Step(unit: .month, amount: 12),
    ]

    /// `parseRecurrenceStep` (exported `__parseRecurrenceStep`): a named cadence or
    /// `every N days`, case- and whitespace-insensitive; a non-string, an empty string and
    /// anything else are nil.
    static func parseStep(_ pattern: WireValue?) -> Step? {
        guard let text = pattern?.stringValue, !text.isEmpty else { return nil }
        let normalized = TextWhitespace.trim(text.lowercased())
        if let named = Self.named[normalized] { return named }
        // `/^every\s+(\d+)\s+days?$/` over the normalized text: whitespace-runs around the
        // digits, `day` or `days`, and nothing after.
        guard normalized.hasPrefix("every") else { return nil }
        var rest = Substring(normalized.dropFirst(5))
        // `\s+` needs at least one whitespace character before the digits and after them.
        guard rest.first?.isJSWhitespace == true,
            let space = rest.firstIndex(where: { !$0.isJSWhitespace })
        else { return nil }
        rest = rest[space...]
        guard let lastDigit = rest.firstIndex(where: { !$0.isASCIIDigit }) else { return nil }
        let digits = rest[..<lastDigit]
        guard !digits.isEmpty else { return nil }
        rest = rest[lastDigit...]
        guard rest.first?.isJSWhitespace == true, let afterDigits = rest.firstIndex(where: { !$0.isJSWhitespace }) else { return nil }
        let tail = TextWhitespace.trim(String(rest[afterDigits...]))
        guard ["day", "days"].contains(tail) else { return nil }
        guard let days = IntegralDouble.parse(String(digits)), days >= 1 else { return nil }
        return Step(unit: .day, amount: days)
    }

    /// `addMonthsClampedYmd`: `months` added to a `YYYY-MM-DD` string, the day clamped to
    /// the target month's last day (Jan 31 + 1 → Feb 28). `day` replaces the date's own day,
    /// so a date a shorter month moved returns to it (Feb 28 on day 31 → Mar 31, ADR-284).
    static func addMonthsClamped(_ ymd: String, _ months: Int, day wanted: Int? = nil) throws -> String {
        let parts = try CalendarDays.parts(ymd)
        let firstOfTarget = try CalendarDays.firstOfMonth(ymd, monthOffset: months)
        let firstOfNextTarget = try CalendarDays.firstOfMonth(ymd, monthOffset: months + 1)
        let lastDay = try CalendarDays.adding(-1, to: firstOfNextTarget)
        let day = min(wanted ?? parts.day, Int(String(lastDay.suffix(2))) ?? 1)
        return "\(firstOfTarget.prefix(8))\(String(format: "%02d", day))"
    }

    /// The day of the month a series standing on `ymd` belongs on: the stored day while
    /// `ymd` is that day shortened to its month's end, else the day of `ymd`. A stored day
    /// that does not fit the date is stale (another writer moved the date) and is ignored.
    static func anchorDay(_ ymd: String, stored: Int?) throws -> Int {
        let day = try CalendarDays.parts(ymd).day
        guard let stored, stored > day else { return day }
        return try addMonthsClamped(ymd, 0, day: stored) == ymd ? stored : day
    }

    /// The day to store beside a date reached with `anchorDay`: only when it was shortened.
    static func shortenedDay(_ ymd: String, anchorDay: Int) throws -> Int? {
        try CalendarDays.parts(ymd).day < anchorDay ? anchorDay : nil
    }

    /// `nextOccurrenceYmd`: the occurrence after `ymd`, or nil for a pattern the grammar
    /// cannot advance. A month step lands on `anchorDay`, or on the day of `ymd` without one.
    static func nextOccurrenceYmd(_ ymd: String, _ pattern: String?, anchorDay: Int? = nil) throws -> String? {
        guard let step = parseStep(.string(pattern ?? "")) else { return nil }
        return step.unit == .day
            ? try CalendarDays.adding(exactDays(step.amount), to: ymd)
            : try addMonthsClamped(ymd, Int(step.amount), day: anchorDay)
    }

    /// The occurrence before `ymd`: `nextOccurrenceYmd` with the same `anchorDay` leads back to it.
    static func previousOccurrenceYmd(_ ymd: String, _ pattern: String?, anchorDay: Int? = nil) throws -> String? {
        guard let step = parseStep(.string(pattern ?? "")) else { return nil }
        return step.unit == .day
            ? try CalendarDays.adding(-exactDays(step.amount), to: ymd)
            : try addMonthsClamped(ymd, -Int(step.amount), day: anchorDay)
    }

    /// `addDaysYmd`'s `Number.isInteger` guard, then a Swift `Int` for the calendar walk; an
    /// amount outside the day grid is the invalid `Date` the TypeScript walks into.
    static func exactDays(_ days: Double) throws -> Int {
        // Far past the calendar's end already, and small enough to add to any day number.
        guard days.rounded() == days, abs(days) <= 1_000_000_000, let exact = Int(exactly: days) else {
            throw CalendarDays.outOfRange
        }
        return exact
    }

    /// `isValidPattern`.
    static func isValidPattern(_ pattern: WireValue?) -> Bool { parseStep(pattern) != nil }

    /// `fastForwardYmd`: a stale day-stepped anchor jumped a whole number of steps before
    /// `targetYmd`; month steppers and near anchors unchanged.
    static func fastForward(_ ymd: String, _ pattern: String?, _ targetYmd: String) throws -> String {
        guard let step = parseStep(.string(pattern ?? "")), step.unit == .day else { return ymd }
        let deficit = try CalendarDays.difference(from: ymd, to: targetYmd)
        let stepDays = try exactDays(step.amount)
        if deficit <= stepDays { return ymd }
        let hops = deficit / stepDays - 1
        if hops <= 0 { return ymd }
        return try CalendarDays.adding(hops * stepDays, to: ymd)
    }

    /// `monthlyOccurrenceFactor`: how many occurrences of the pattern fall in an average
    /// month (30.4375 days), nil for a pattern the grammar does not recognise.
    static func monthlyOccurrenceFactor(_ pattern: String?) throws -> PrecisionDecimal? {
        guard let step = parseStep(.string(pattern ?? "")) else { return nil }
        let amount = try PrecisionDecimal.from(SQLArguments.wireText(step.amount))
        return step.unit == .month
            ? try PrecisionDecimal.one.dividedBy(amount)
            : try PrecisionDecimal.from("30.4375").dividedBy(amount)
    }

    /// `expandOccurrences` (the `plannedTotalsService` walk): the ordered occurrence dates
    /// of a row on or before `horizonYmd`, inclusive, capped at `maxOccurrences`. The
    /// TypeScript walks `calculateNextDate` on APP_TIMEZONE start-of-day `Date`s; the anchor
    /// and every hop of that walk are the same calendar days this string-space stepper
    /// produces, except that a month step returns to the series' own day after a shorter
    /// month (ADR-284, Swift only). `recurrenceDay` is the stored day of the row.
    static func expandOccurrences(
        row: (plannedDate: String, isRecurring: Bool, recurrencePattern: String?),
        recurrenceDay: Int?, horizonYmd: String, maxOccurrences: Int = 500
    ) throws -> [String] {
        let first = row.plannedDate
        guard first <= horizonYmd, (try? CalendarDays.epochDay(first)) != nil else { return [] }
        guard row.isRecurring, let pattern = row.recurrencePattern,
            parseStep(.string(pattern)) != nil
        else { return [first] }
        let day = try anchorDay(first, stored: recurrenceDay)
        var occurrences: [String] = []
        var current = first
        var count = 0
        while current <= horizonYmd && count < maxOccurrences {
            occurrences.append(current)
            // A step past the end of the calendar has no next date; one such plan must not take
            // the totals of all others down.
            guard let next = try? nextOccurrenceYmd(current, pattern, anchorDay: day), next > current else { break }
            current = next
            count += 1
        }
        return occurrences
    }
}

extension Character {
    /// JavaScript's `\d`: an ASCII digit, for a single-scalar grapheme.
    var isASCIIDigit: Bool {
        guard let scalar = unicodeScalars.first, unicodeScalars.count == 1 else { return false }
        return (0x30...0x39).contains(scalar.value)
    }

    /// JavaScript's `\s`: the Unicode whitespace a pattern's runs may hold.
    var isJSWhitespace: Bool { unicodeScalars.allSatisfy(TextWhitespace.contains) }
}

public import Foundation

/// A key press in a month calendar: where it takes the day the keyboard is on.
public enum CalendarStep: Sendable {
    case days(Int)
    case weeks(Int)
    case months(Int)
    case years(Int)
    case weekStart
    case weekEnd

    /// The day after this step; the 31st lands on the last day of a shorter month.
    /// `firstWeekday` is `1` for sunday to `7` for saturday.
    public func day(from day: PlannedDay, calendar: Calendar, firstWeekday: Int) -> PlannedDay {
        switch self {
        case .days(let count): return day.adding(days: count, calendar: calendar)
        case .weeks(let count): return day.adding(days: 7 * count, calendar: calendar)
        case .months(let count): return Self.moved(day, by: .month, count, calendar)
        case .years(let count): return Self.moved(day, by: .year, count, calendar)
        case .weekStart: return day.adding(days: -Self.place(day, calendar, firstWeekday), calendar: calendar)
        case .weekEnd: return day.adding(days: 6 - Self.place(day, calendar, firstWeekday), calendar: calendar)
        }
    }

    private static func moved(
        _ day: PlannedDay, by unit: Calendar.Component, _ count: Int, _ calendar: Calendar
    ) -> PlannedDay {
        guard let date = day.date(calendar: calendar), let next = calendar.date(byAdding: unit, value: count, to: date)
        else { return day }
        return PlannedDay(next, calendar: calendar)
    }

    /// The day's place in its week, `0` for the first.
    private static func place(_ day: PlannedDay, _ calendar: Calendar, _ firstWeekday: Int) -> Int {
        guard let date = day.date(calendar: calendar) else { return 0 }
        return (calendar.component(.weekday, from: date) - firstWeekday + 7) % 7
    }
}

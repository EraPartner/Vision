import Foundation
import Testing
@testable import VisionNativeCore

/// The keys of the month calendar in a date field.
@Suite struct CalendarStepTests {
    private static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? .gmt
        return calendar
    }()

    private func step(_ step: CalendarStep, from ymd: String, firstWeekday: Int = 2) throws -> String {
        let day = try #require(PlannedDay(ymd: ymd, calendar: Self.calendar))
        return step.day(from: day, calendar: Self.calendar, firstWeekday: firstWeekday).ymd
    }

    @Test func arrowsMoveByDayAndWeekAcrossMonths() throws {
        #expect(try step(.days(1), from: "2026-12-31") == "2027-01-01")
        #expect(try step(.days(-1), from: "2026-03-01") == "2026-02-28")
        #expect(try step(.weeks(1), from: "2026-12-28") == "2027-01-04")
        #expect(try step(.weeks(-1), from: "2026-12-03") == "2026-11-26")
    }

    @Test func aShorterMonthOrYearEndsOnItsLastDay() throws {
        #expect(try step(.months(1), from: "2026-01-31") == "2026-02-28")
        #expect(try step(.months(-1), from: "2026-03-31") == "2026-02-28")
        #expect(try step(.years(1), from: "2028-02-29") == "2029-02-28")
    }

    @Test func homeAndEndFollowTheChosenFirstWeekday() throws {
        // 24 December 2026 is a Thursday.
        #expect(try step(.weekStart, from: "2026-12-24") == "2026-12-21")
        #expect(try step(.weekEnd, from: "2026-12-24") == "2026-12-27")
        #expect(try step(.weekStart, from: "2026-12-24", firstWeekday: 1) == "2026-12-20")
        #expect(try step(.weekEnd, from: "2026-12-24", firstWeekday: 1) == "2026-12-26")
        #expect(try step(.weekStart, from: "2026-12-20", firstWeekday: 1) == "2026-12-20")
    }
}

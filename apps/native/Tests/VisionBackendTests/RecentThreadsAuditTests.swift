import Foundation
import Testing

@testable import VisionBackend

/// Backend fixes of the December 2026 audit of recent threads.
@Suite struct RecentThreadsAuditTests {
    /// Date sweep P8: a month range from the 31st started on the 3rd of the wrong month.
    @Test func aMonthRangeFromAMonthEndStartsOnTheLastDayOfAShorterMonth() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        func noon(_ year: Int, _ month: Int, _ day: Int) throws -> Double {
            let date = try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)))
            return date.timeIntervalSince1970 * 1000
        }
        func start(_ range: String, _ now: Double) -> [Int?] {
            let parts = calendar.dateComponents(
                [.year, .month, .day, .hour],
                from: Date(timeIntervalSince1970: YahooResearchAdapter.rangeToDate(range, nowMs: now) / 1000))
            return [parts.year, parts.month, parts.day, parts.hour]
        }
        #expect(start("1mo", try noon(2026, 3, 31)) == [2026, 2, 28, 0])
        #expect(start("3mo", try noon(2026, 5, 31)) == [2026, 2, 28, 0])
        #expect(start("1y", try noon(2028, 2, 29)) == [2027, 2, 28, 0])
        #expect(start("6mo", try noon(2026, 7, 15)) == [2026, 1, 15, 0])
    }

    @Test func aMacroSeriesTrimsFromTheLastDayOfAShorterMonth() {
        func point(_ month: Int, _ day: Int) -> (time: Double, close: Double) {
            (AppTimeZone.app.instant(.init(year: 2026, month: month, day: day)).timeIntervalSince1970 * 1000, 1)
        }
        let points = [point(2, 27), point(2, 28), point(3, 2), point(3, 31)]
        #expect(MacroCatalog.trim(points, "1mo").map(\.time) == points.dropFirst().map(\.time))
        #expect(MacroCatalog.trim([point(1, 1), point(6, 30)], "1y").count == 2)
    }
}

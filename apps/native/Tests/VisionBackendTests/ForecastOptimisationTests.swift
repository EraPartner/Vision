import Foundation
import Synchronization
import Testing

@testable import VisionBackend

/// The forecast shortcuts give the answers of the plain calculation they replaced. The recorded
/// corpora (`ForecastParityTests`) pin the values; these cover the inputs the corpora leave out.
struct ForecastOptimisationTests {
    private static func day(_ offset: Int, from start: String = "2024-11-20") throws -> String {
        try CalendarDays.adding(offset, to: start)
    }

    private static func history(_ days: Int) throws -> [DailyNet] {
        try (0..<days).map { index in
            DailyNet(date: try day(index), net: Double((index * 7919) % 251) / 7 - Double(index % 31) * 1.37)
        }
    }

    /// Consolidated-95 #28: one calendar over many years answers as the holiday list of each year.
    @Test func theHolidayCalendarMatchesEachYearsList() throws {
        var calendar = BelgianHolidays.Calendar()
        var holidays = 0
        for offset in 0..<1500 {
            let date = try Self.day(offset)
            let expected = BelgianHolidays.dates(in: Int(date.prefix(4)) ?? 0).contains(date)
            let answer = calendar.contains(date)
            #expect(answer == expected)
            if expected { holidays += 1 }
        }
        #expect(holidays >= 40)
        #expect(!BelgianHolidays.contains("abcd-01-01"))
        #expect(!BelgianHolidays.contains(""))
    }

    /// The percentiles read the same values from a partly ordered list as from a sorted one.
    @Test func partialOrderingPlacesTheValuesPercentilesRead() {
        let percentiles: [Double] = [0, 5, 10, 25, 50, 75, 90, 95, 100]
        for count in [1, 2, 15, 16, 17, 100, 1000] {
            let spread = (0..<count).map { Double(($0 * 7919) % 1009) - 500 }
            for values in [spread, spread.sorted(), spread.sorted(by: >), spread.map { ($0 / 100).rounded() }] {
                for asked in [percentiles, [50], [5, 95], []] {
                    var partial = values
                    partial.place(ranks: ForecastCalendar.quantileRanks(asked, count: count))
                    let sorted = values.sorted()
                    #expect(
                        asked.map { ForecastCalendar.quantile(partial, $0) }
                            == asked.map { ForecastCalendar.quantile(sorted, $0) })
                    #expect(partial.sorted() == sorted)
                }
            }
        }
    }

    @Test func densifyFillsGapsAndKeepsADenseHistory() throws {
        let dense = try Self.history(40)
        #expect(try ForecastCalendar.densify(dense) == dense)
        #expect(try ForecastCalendar.densify(dense, through: dense[39].date) == dense)
        var filled = dense
        filled[3] = DailyNet(date: dense[3].date, net: 0)
        let gap = Array((dense[..<3] + dense[4...]).reversed())
        #expect(try ForecastCalendar.densify(gap) == filled)
        let longer = try ForecastCalendar.densify(dense, through: Self.day(41))
        #expect(longer == dense + [DailyNet(date: try Self.day(40), net: 0), DailyNet(date: try Self.day(41), net: 0)])
        #expect(try ForecastCalendar.densify(dense, through: Self.day(10)) == Array(dense[...10]))
        #expect(try ForecastCalendar.densify([]).isEmpty)
    }

    /// Consolidated-95 #26: a missing date counts as zero and a repeated date keeps its first value.
    @Test func theEnsembleReadsIrregularSeriesByDate() {
        let dates = ["2025-01-01", "2025-01-02", "2025-01-03"]
        let outputs = [
            ForecastEnsemble.MethodOutput(
                id: "a",
                series: [
                    ForecastPoint(date: "2025-01-03", value: 8), ForecastPoint(date: "2025-01-01", value: 2),
                    ForecastPoint(date: "2025-01-01", value: 100),
                ], failed: false),
            ForecastEnsemble.MethodOutput(
                id: "b", series: dates.map { ForecastPoint(date: $0, value: 4) }, failed: false),
            ForecastEnsemble.MethodOutput(
                id: "c", series: dates.map { ForecastPoint(date: $0, value: 1000) }, failed: true),
        ]
        let result = ForecastEnsemble.forecast(dates: dates, outputs: outputs, weights: [("a", 1), ("b", 3)])
        #expect(result == [
            ForecastPoint(date: "2025-01-01", value: 0.25 * 2 + 0.75 * 4),
            ForecastPoint(date: "2025-01-02", value: 0.75 * 4),
            ForecastPoint(date: "2025-01-03", value: 0.25 * 8 + 0.75 * 4),
        ])
    }

    /// Consolidated-95 #27 and #31: the central series does not depend on the bands asked for, nor
    /// on whether the two Monte Carlo methods share their seasonality.
    @Test func theCentralSeriesIsTheSameWithoutBandsAndWithSharedSeasonality() throws {
        let history = try Self.history(200)
        let dates = try (200..<230).map { try Self.day($0) }
        let shared = SharedSeasonality()
        let full = try MonteCarloForecast.parametric(history: history, dates: dates, paths: 101, seed: .number(7))
        let central = try MonteCarloForecast.parametric(
            history: history, dates: dates, paths: 101, percentiles: [], seed: .number(7), seasonality: shared)
        #expect(central.series == full.series)
        #expect(central.bands.isEmpty && central.cumulativeBands.isEmpty)
        let fullBlocks = try MonteCarloForecast.blockBootstrap(
            history: history, dates: dates, paths: 101, seed: .number(7))
        let blocks = try MonteCarloForecast.blockBootstrap(
            history: history, dates: dates, paths: 101, percentiles: [], seed: .number(7), seasonality: shared)
        #expect(blocks.series == fullBlocks.series)
        // A second history through the same object is not answered with the first one's buckets.
        let shorter = Array(history.prefix(90))
        #expect(
            try MonteCarloForecast.parametric(
                history: shorter, dates: dates, paths: 11, seed: .number(7), seasonality: shared)
                == MonteCarloForecast.parametric(history: shorter, dates: dates, paths: 11, seed: .number(7)))
    }

    /// List-74 #29: every month trains on exactly the dense history before it, with repeated days
    /// summed and no later day included.
    @Test func eachBacktestMonthTrainsOnlyOnTheDaysBeforeIt() throws {
        let days = try Self.history(400).filter { Int($0.date.suffix(2)) != 13 }
        let history = days + [DailyNet(date: days[40].date, net: 5.5)]
        let seen = Trainings()
        let method = ForecastBacktest.Method(id: "probe", label: "Probe") { training, dates in
            seen.add(training)
            return dates.map { ForecastPoint(date: $0, value: 1) }
        }
        let monthly = try ForecastBacktest.walkForward(history: history, methods: [method], asOfMonth: "2025-12")
        let expectedMonths = try (0..<12).compactMap { index -> [DailyNet]? in
            let target = try ForecastBacktest.addMonths("2025-12", index - 12)
            let end = try CalendarDays.adding(-1, to: "\(target)-01")
            let dense = try ForecastCalendar.densify(history.filter { $0.date <= end }, through: end)
            return dense.isEmpty ? nil : dense
        }
        #expect(seen.take() == expectedMonths)
        #expect(monthly.first?.months == expectedMonths.count)
        #expect(monthly.first?.perMonth.map(\.month).first == "2024-12")

        _ = try ForecastBacktest.walkForwardRolling(
            history: history, methods: [method], todayIso: "2025-12-10", daysForward: 45, windowCount: 9)
        let expectedWindows = try (1...9).compactMap { k -> [DailyNet]? in
            let end = try CalendarDays.adding(-45 * k, to: "2025-12-10")
            let dense = try ForecastCalendar.densify(history.filter { $0.date <= end }, through: end)
            return dense.isEmpty ? nil : dense
        }
        #expect(seen.take() == expectedWindows)
        #expect(expectedWindows.count < 9)
    }

    /// The training histories a probe method was given.
    private final class Trainings: Sendable {
        private let list = Mutex<[[DailyNet]]>([])
        func add(_ history: [DailyNet]) { list.withLock { $0.append(history) } }
        func take() -> [[DailyNet]] {
            list.withLock { current in
                defer { current = [] }
                return current
            }
        }
    }
}

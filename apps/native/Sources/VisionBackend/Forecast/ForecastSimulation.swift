import Foundation
import Synchronization

/// `simulationBands.ts`: the percentile bands of simulated paths, per day and cumulative.
struct SimulationSummary: Equatable, Sendable {
    /// The median of each single day.
    var series: [ForecastPoint] = []
    /// The median of the running sums: the middle of `cumulativeBands`, which a sum of daily
    /// medians is not. Swift only.
    var cumulativeSeries: [ForecastPoint] = []
    /// Keyed `p10`, `p50`, … in the order the percentiles were asked for.
    var bands: [(key: String, points: [ForecastPoint])] = []
    var cumulativeBands: [(key: String, points: [ForecastPoint])] = []

    static func == (lhs: SimulationSummary, rhs: SimulationSummary) -> Bool {
        lhs.series == rhs.series && lhs.cumulativeSeries == rhs.cumulativeSeries && lhs.bands.elementsEqual(rhs.bands, by: ==)
            && lhs.cumulativeBands.elementsEqual(rhs.cumulativeBands, by: ==)
    }

    var jsonValue: WireValue {
        func object(_ bands: [(key: String, points: [ForecastPoint])]) -> WireValue {
            var out = WireObject()
            for band in bands { out[band.key] = ForecastJSON.points(band.points) }
            return .object(out)
        }
        return .object(
            WireObject([
                ("series", ForecastJSON.points(series)), ("bands", object(bands)),
                ("cumulative_bands", object(cumulativeBands)),
            ]))
    }

    /// `summarizeSimulationPaths(samples, forecastDates, percentiles)`. `samples` holds the days one
    /// after the other in one buffer, every day with one finite value per path. Without percentiles
    /// only the central series is worked out, which is all a backtest reads (consolidated-95 #27).
    /// The days share one buffer (list-74 #50), ordered only as far as the percentiles read it.
    static func summarize(samples: [Double], dates: [String], percentiles: [Double]) -> SimulationSummary {
        let pathCount = dates.isEmpty ? 0 : samples.count / dates.count
        var cumulative = [Double](repeating: 0, count: pathCount)
        var sorted: [Double] = []
        sorted.reserveCapacity(pathCount)
        let dailyRanks = ForecastCalendar.quantileRanks(percentiles + [50], count: pathCount)
        let runningRanks = ForecastCalendar.quantileRanks(percentiles + [50], count: pathCount)
        var daily: [[ForecastPoint]] = percentiles.map { _ in [] }
        var running: [[ForecastPoint]] = percentiles.map { _ in [] }
        var series: [ForecastPoint] = []
        var sums: [ForecastPoint] = []
        for (h, date) in dates.enumerated() {
            let day = samples[(h * pathCount)..<((h + 1) * pathCount)]
            sorted.replaceSubrange(sorted.startIndex..., with: day)
            sorted.place(ranks: dailyRanks)
            series.append(ForecastPoint(date: date, value: ForecastCalendar.quantile(sorted, 50)))
            if percentiles.isEmpty { continue }
            for (index, q) in percentiles.enumerated() {
                daily[index].append(ForecastPoint(date: date, value: ForecastCalendar.quantile(sorted, q)))
            }
            for p in 0..<pathCount { cumulative[p] += day[day.startIndex + p] }
            sorted.replaceSubrange(sorted.startIndex..., with: cumulative)
            sorted.place(ranks: runningRanks)
            sums.append(ForecastPoint(date: date, value: ForecastCalendar.quantile(sorted, 50)))
            for (index, q) in percentiles.enumerated() {
                running[index].append(ForecastPoint(date: date, value: ForecastCalendar.quantile(sorted, q)))
            }
        }
        let keys = percentiles.map { "p" + NumberText.text($0) }
        return SimulationSummary(
            series: series, cumulativeSeries: sums, bands: merged(keys, daily), cumulativeBands: merged(keys, running))
    }

    /// `Object.fromEntries`: a repeated key keeps its first place and its last value.
    private static func merged(_ keys: [String], _ values: [[ForecastPoint]]) -> [(key: String, points: [ForecastPoint])] {
        var out: [(key: String, points: [ForecastPoint])] = []
        for (key, points) in zip(keys, values) {
            if let index = out.firstIndex(where: { $0.key == key }) {
                out[index].points = points
            } else {
                out.append((key, points))
            }
        }
        return out
    }
}

extension [Double] {
    /// Moves the values at `ranks` (ascending) to where sorting would put them, and orders the rest
    /// only as far as that needs. The values must be finite.
    mutating func place(ranks: [Int]) {
        guard !ranks.isEmpty else { return }
        place(ranks[...], in: indices)
    }

    private mutating func place(_ ranks: ArraySlice<Int>, in part: Range<Int>) {
        var ranks = ranks
        var part = part
        while part.count > 16, !ranks.isEmpty {
            // Hoare's partition around the median of three.
            let (first, middle, last) = (self[part.lowerBound], self[part.lowerBound + part.count / 2], self[part.upperBound - 1])
            let pivot = Swift.max(Swift.min(first, middle), Swift.min(Swift.max(first, middle), last))
            var low = part.lowerBound
            var high = part.upperBound - 1
            while low <= high {
                while self[low] < pivot { low += 1 }
                while self[high] > pivot { high -= 1 }
                if low <= high {
                    swapAt(low, high)
                    low += 1
                    high -= 1
                }
            }
            // The values between the two parts equal the pivot, so they are in place.
            place(ranks.prefix { $0 <= high }, in: part.lowerBound..<(high + 1))
            ranks = ranks.drop { $0 < low }
            part = low..<part.upperBound
        }
        guard !ranks.isEmpty else { return }
        self[part].sort()
    }
}

/// The two Monte Carlo forecast methods (`methods/monteCarloParametric.ts`,
/// `methods/monteCarloBlockBootstrap.ts`).
enum MonteCarloForecast {
    static let defaultPaths = 1000
    static let defaultPercentiles: [Double] = [10, 50, 90]
    static let meanBlockLength = 7.0

    /// Normal draws around each day's bucket mean, with the bucket's standard deviation.
    static func parametric(
        history: [DailyNet], dates: [String], paths: Int = defaultPaths, percentiles: [Double] = defaultPercentiles,
        seed: ForecastRandom.Seed = .text("default"), seasonality: SharedSeasonality = SharedSeasonality()
    ) throws -> SimulationSummary {
        let buckets = try seasonality.buckets(for: history)
        var random = ForecastRandom(seed)
        if dates.isEmpty { return SimulationSummary() }
        let rows = try dates.map { date -> (mean: Double, std: Double) in
            let bucket = try buckets.lookup(date)
            return (bucket.mean, bucket.std.isFinite ? bucket.std : 0)
        }
        let paths = max(paths, 0)
        var samples = [Double](repeating: 0, count: rows.count * paths)
        for p in 0..<paths {
            for (h, row) in rows.enumerated() { samples[h * paths + p] = row.mean + row.std * random.gaussian() }
        }
        return SimulationSummary.summarize(samples: samples, dates: dates, percentiles: percentiles)
    }

    /// Stationary block bootstrap: residuals around the bucket means, resampled in blocks of
    /// seven days on average.
    static func blockBootstrap(
        history: [DailyNet], dates: [String], paths: Int = defaultPaths, percentiles: [Double] = defaultPercentiles,
        seed: ForecastRandom.Seed = .text("default"), seasonality: SharedSeasonality = SharedSeasonality()
    ) throws -> SimulationSummary {
        if dates.isEmpty { return SimulationSummary() }
        let buckets = try seasonality.buckets(for: history)
        let residuals = try history.map { $0.net - (try buckets.lookup($0.date).mean) }
        var random = ForecastRandom(seed)
        if residuals.isEmpty {
            let zeros = dates.map { ForecastPoint(date: $0, value: 0) }
            var bands: [(key: String, points: [ForecastPoint])] = []
            for q in percentiles {
                let key = "p" + NumberText.text(q)
                if !bands.contains(where: { $0.key == key }) { bands.append((key, zeros)) }
            }
            return SimulationSummary(series: zeros, cumulativeSeries: zeros, bands: bands, cumulativeBands: bands)
        }
        let restart = 1 / meanBlockLength
        let count = Double(residuals.count)
        let means = try dates.map { try buckets.lookup($0).mean }
        let paths = max(paths, 0)
        var samples = [Double](repeating: 0, count: means.count * paths)
        for p in 0..<paths {
            var index = Int((random.next() * count).rounded(.down))
            for (h, mean) in means.enumerated() {
                if random.next() < restart { index = Int((random.next() * count).rounded(.down)) }
                samples[h * paths + p] = mean + residuals[index]
                index = (index + 1) % residuals.count
            }
        }
        return SimulationSummary.summarize(samples: samples, dates: dates, percentiles: percentiles)
    }
}

/// The seasonality buckets both Monte Carlo methods read, built once for a history they share
/// (consolidated-95 #31). Each method keeps its own random stream.
final class SharedSeasonality: Sendable {
    private let last: Mutex<(history: [DailyNet], buckets: SeasonalityBuckets)?> = Mutex(nil)

    func buckets(for history: [DailyNet]) throws -> SeasonalityBuckets {
        // Comparing an array with a copy of itself is one pointer comparison.
        if let known = last.withLock({ $0?.history == history ? $0?.buckets : nil }) { return known }
        let built = try SeasonalityBuckets(history)
        last.withLock { $0 = (history, built) }
        return built
    }
}

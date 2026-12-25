import Foundation

/// The point forecast methods of `calculations/forecast/methods`: each answers one value per
/// forecast date from the daily history.
enum PointForecast {
    private static func zeros(_ dates: [String]) -> [ForecastPoint] { dates.map { ForecastPoint(date: $0, value: 0) } }

    // MARK: simple_avg

    /// The mean of history on the same day of the month.
    static func simpleAverage(history: [DailyNet], dates: [String]) throws -> [ForecastPoint] {
        var byDay: [Int: [Double]] = [:]
        for row in history { byDay[try ForecastCalendar.dayOfMonth(row.date), default: []].append(row.net) }
        let means = byDay.mapValues { values in values.reduce(0, +) / Double(values.count) }
        return try dates.map { ForecastPoint(date: $0, value: means[try ForecastCalendar.dayOfMonth($0)] ?? 0) }
    }

    // MARK: weighted_avg

    /// The same, with a month weighted by its rank in the history (the oldest is 1).
    static func weightedAverage(history: [DailyNet], dates: [String]) throws -> [ForecastPoint] {
        let months = ForecastCalendar.orderedMonthKeys(history)
        let rank = Dictionary(uniqueKeysWithValues: months.enumerated().map { ($1, $0) })
        var buckets: [Int: (weight: Double, weighted: Double)] = [:]
        for row in history {
            let weight = Double((rank[ForecastCalendar.monthKey(row.date)] ?? 0) + 1)
            var bucket = buckets[try ForecastCalendar.dayOfMonth(row.date)] ?? (0, 0)
            bucket.weight += weight
            bucket.weighted += weight * row.net
            buckets[try ForecastCalendar.dayOfMonth(row.date)] = bucket
        }
        return try dates.map { date in
            let bucket = buckets[try ForecastCalendar.dayOfMonth(date)]
            return ForecastPoint(date: date, value: bucket.map { $0.weight > 0 ? $0.weighted / $0.weight : 0 } ?? 0)
        }
    }

    // MARK: ewma

    /// Exponential smoothing over the months, per day of the month.
    static func ewma(history: [DailyNet], dates: [String], alpha: Double = 0.15) throws -> [ForecastPoint] {
        let months = ForecastCalendar.orderedMonthKeys(history)
        var series: [Int: [String: Double]] = [:]
        for row in history {
            series[try ForecastCalendar.dayOfMonth(row.date), default: [:]][ForecastCalendar.monthKey(row.date), default: 0] +=
                row.net
        }
        var levels: [Int: Double] = [:]
        for (day, byMonth) in series {
            var level: Double?
            for month in months {
                guard let x = byMonth[month] else { continue }
                level = level.map { alpha * x + (1 - alpha) * $0 } ?? x
            }
            levels[day] = level ?? 0
        }
        return try dates.map { ForecastPoint(date: $0, value: levels[try ForecastCalendar.dayOfMonth($0)] ?? 0) }
    }

    // MARK: holt_winters

    private static let weekly = 7
    private static let monthly = 30
    private static let grid: [Double] = [0.05, 0.2, 0.4]

    private struct HoltWintersFit {
        let sse: Double
        let level: Double
        let trend: Double
        /// The last value of each seasonal position: index `t % weekly` holds day `t`.
        let weeklySeason: [Double]
        let monthlySeason: [Double]
    }

    private struct Smoothing {
        let alpha: Double
        let beta: Double
        let weekly: Double
        let monthly: Double

        /// Every combination of `grid`, the last parameter changing first.
        static let candidates = grid.flatMap { alpha in
            grid.flatMap { beta in
                grid.flatMap { weekly in
                    grid.map { Smoothing(alpha: alpha, beta: beta, weekly: weekly, monthly: $0) }
                }
            }
        }
    }

    /// The initial level, trend and seasonal positions. They do not depend on the smoothing
    /// parameters, so the grid search prepares them once (consolidated-95 #25).
    private struct HoltWintersStart {
        let level: Double
        let trend: Double
        let weeklySeason: [Double]
        let monthlySeason: [Double]

        init(_ y: [Double]) throws {
            let mean = y[0..<monthly].reduce(0, +) / Double(monthly)
            let weeklySeason = try (0..<weekly).map { i -> Double in
                let deviations = stride(from: i, to: monthly, by: weekly).map { y[$0] - mean }
                return deviations.isEmpty ? 0 : try ForecastCalendar.decimalMean(deviations)
            }
            level = mean
            trend = (y[monthly - 1] - y[0]) / Double(monthly)
            monthlySeason = (0..<monthly).map { y[$0] - mean - weeklySeason[$0 % weekly] }
            self.weeklySeason = weeklySeason
        }
    }

    /// Up to eight candidates at once, a lane each: the lanes do the same steps on the same days.
    /// Only the previous cycle of each season is ever read, so the seasons are ring buffers of one
    /// cycle instead of one value per day (consolidated-95 #30).
    private static func fits(
        _ y: [Double], from start: HoltWintersStart, _ candidates: ArraySlice<Smoothing>
    ) -> [HoltWintersFit] {
        typealias Lanes = SIMD8<Double>
        var alpha = Lanes.zero
        var beta = Lanes.zero
        var g1 = Lanes.zero
        var g2 = Lanes.zero
        for (lane, candidate) in candidates.enumerated() {
            alpha[lane] = candidate.alpha
            beta[lane] = candidate.beta
            g1[lane] = candidate.weekly
            g2[lane] = candidate.monthly
        }
        var s1 = start.weeklySeason.map { Lanes(repeating: $0) }
        var s2 = start.monthlySeason.map { Lanes(repeating: $0) }
        var level = Lanes(repeating: start.level)
        var trend = Lanes(repeating: start.trend)
        var sse = Lanes.zero
        for t in y.indices {
            let week = t % weekly
            let month = t % monthly
            let s1Lag = s1[week]
            let s2Lag = s2[month]
            let yt = y[t]
            let error = yt - (level + trend + s1Lag + s2Lag)
            sse += error * error
            let newLevel = alpha * (yt - s1Lag - s2Lag) + (1 - alpha) * (level + trend)
            let newTrend = beta * (newLevel - level) + (1 - beta) * trend
            s1[week] = g1 * (yt - newLevel - s2Lag) + (1 - g1) * s1Lag
            s2[month] = g2 * (yt - newLevel - s1Lag) + (1 - g2) * s2Lag
            level = newLevel
            trend = newTrend
        }
        return (0..<candidates.count).map { lane in
            HoltWintersFit(
                sse: sse[lane], level: level[lane], trend: trend[lane], weeklySeason: s1.map { $0[lane] },
                monthlySeason: s2.map { $0[lane] })
        }
    }

    /// Double-seasonal additive Holt-Winters, its four parameters chosen from a small grid by
    /// the in-sample squared error.
    static func holtWinters(history: [DailyNet], dates: [String]) throws -> [ForecastPoint] {
        let dense = try ForecastCalendar.densify(history)
        let y = dense.map(\.net)
        guard y.count >= monthly * 2 else { return zeros(dates) }
        let start = try HoltWintersStart(y)
        var best: HoltWintersFit?
        let candidates = Smoothing.candidates
        for first in stride(from: 0, to: candidates.count, by: 8) {
            for candidate in fits(y, from: start, candidates[first..<min(first + 8, candidates.count)])
            where best.map({ candidate.sse < $0.sse }) ?? true { best = candidate }
        }
        guard let best, let last = dense.last?.date, let first = dates.first else { return zeros(dates) }
        let n = y.count
        // Steps count from the last day of the history: before the month's first import that is
        // some days before the first forecast day, and the seasons must not shift by them. Swift
        // only.
        let gap = max(0, try CalendarDays.difference(from: last, to: first) - 1)
        return dates.enumerated().map { index, date in
            let h = gap + index + 1
            let value =
                best.level + Double(h) * best.trend + best.weeklySeason[(n - weekly + (h - 1) % weekly) % weekly]
                + best.monthlySeason[(n - monthly + (h - 1) % monthly) % monthly]
            return ForecastPoint(date: date, value: value)
        }
    }

    // MARK: prophet_lite

    private static let weeklyTerms = 3
    private static let yearlyTerms = 10
    private static let ridge = 1.0
    private static let changepointFraction = 0.8
    private static let changepointCount = 10

    private static func features(
        _ t: Double, _ date: String, _ changepoints: [Double], _ holidays: inout BelgianHolidays.Calendar
    ) throws -> [Double] {
        var row: [Double] = [1, t]
        for changepoint in changepoints { row.append(max(0, t - changepoint)) }
        let weekPhase = (2 * Double.pi * t) / 7
        for k in 1...weeklyTerms {
            row.append(sin(Double(k) * weekPhase))
            row.append(cos(Double(k) * weekPhase))
        }
        let dayOfYear = try CalendarDays.difference(from: "\(date.prefix(4))-01-01", to: date)
        let yearPhase = (2 * Double.pi * Double(dayOfYear)) / 365.25
        for k in 1...yearlyTerms {
            row.append(sin(Double(k) * yearPhase))
            row.append(cos(Double(k) * yearPhase))
        }
        row.append(holidays.contains(date) ? 1 : 0)
        return row
    }

    /// `x` holds one row of features per day. A row's products are added eight columns at a time;
    /// every cell still adds its days in order, so its sum is the same to the last bit.
    private static func solveRidge(_ x: [[Double]], _ y: [Double], _ lambda: Double) -> [Double] {
        let p = x[0].count
        let blocks = (p + 7) / 8
        var products = [SIMD8<Double>](repeating: .zero, count: p * blocks)
        var targets = [SIMD8<Double>](repeating: .zero, count: blocks)
        var packed = targets
        for (row, target) in zip(x, y) {
            for column in 0..<p { packed[column / 8][column % 8] = row[column] }
            for block in 0..<blocks { targets[block] += packed[block] * target }
            for a in 0..<p {
                for block in (a / 8)..<blocks { products[a * blocks + block] += packed[block] * row[a] }
            }
        }
        let xtx = (0..<p).map { a in
            (0..<p).map { b in
                let sum = products[min(a, b) * blocks + max(a, b) / 8][max(a, b) % 8]
                return a == b && a > 0 ? sum + lambda : sum
            }
        }
        return eliminate(xtx, (0..<p).map { targets[$0 / 8][$0 % 8] })
    }

    private static func eliminate(_ a: [[Double]], _ b: [Double]) -> [Double] {
        let n = a.count
        var m = zip(a, b).map { $0 + [$1] }
        for i in 0..<n {
            var pivot = i
            for k in (i + 1)..<max(n, i + 1) where abs(m[k][i]) > abs(m[pivot][i]) { pivot = k }
            if pivot != i { m.swapAt(i, pivot) }
            let pivotValue = m[i][i]
            if abs(pivotValue) < 1e-12 { continue }
            for k in (i + 1)..<max(n, i + 1) {
                let factor = m[k][i] / pivotValue
                for j in i...n { m[k][j] -= factor * m[i][j] }
            }
        }
        var x = [Double](repeating: 0, count: n)
        for i in stride(from: n - 1, through: 0, by: -1) {
            var sum = m[i][n]
            for j in (i + 1)..<max(n, i + 1) { sum -= m[i][j] * x[j] }
            x[i] = abs(m[i][i]) < 1e-12 ? 0 : sum / m[i][i]
        }
        return x
    }

    /// A ridge regression on a piecewise-linear trend, weekly and yearly Fourier terms and a
    /// Belgian public holiday flag.
    static func prophetLite(history: [DailyNet], dates: [String]) throws -> [ForecastPoint] {
        let dense = try ForecastCalendar.densify(history)
        guard dense.count >= 60, !dates.isEmpty else { return zeros(dates) }
        let start = try CalendarDays.epochDay(dense[0].date)
        let times = try dense.map { Double(try CalendarDays.epochDay($0.date) - start) }
        let changepointEnd = (times.last ?? 0) * changepointFraction
        let changepoints = (1...changepointCount).map { changepointEnd * Double($0) / Double(changepointCount + 1) }
        var holidays = BelgianHolidays.Calendar()
        let x = try zip(times, dense).map { try features($0, $1.date, changepoints, &holidays) }
        let beta = solveRidge(x, dense.map(\.net), ridge)
        return try dates.map { date in
            let row = try features(Double(try CalendarDays.epochDay(date) - start), date, changepoints, &holidays)
            var value = 0.0
            for (feature, coefficient) in zip(row, beta) { value += feature * coefficient }
            return ForecastPoint(date: date, value: value)
        }
    }
}

/// `holidays/be.ts`: the Belgian public holidays of a year.
enum BelgianHolidays {
    private static func iso(_ year: Int, _ month: Int, _ day: Int) -> String {
        func pad(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
        return "\(year)-\(pad(month))-\(pad(day))"
    }

    /// Easter Sunday by the anonymous Gregorian computus, as a day number.
    private static func easter(_ year: Int) -> Int {
        let a = year % 19
        let b = year / 100
        let c = year % 100
        let d = b / 4
        let e = b % 4
        let f = (b + 8) / 25
        let g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4
        let k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = (h + l - 7 * m + 114) % 31 + 1
        return ImportInterop.daysFromCivil(year: year, month: month, day: day)
    }

    static func dates(in year: Int) -> Set<String> {
        let easterDay = easter(year)
        func moved(_ days: Int) -> String {
            let day = FormulaSemantics.CalendarDay(dayNumber: easterDay + days)
            return iso(day.year, day.month, day.day)
        }
        return [
            iso(year, 1, 1), moved(1), iso(year, 5, 1), moved(39), moved(50), iso(year, 7, 21), iso(year, 8, 15),
            iso(year, 11, 1), iso(year, 11, 11), iso(year, 12, 25),
        ]
    }

    /// `isBelgianHoliday(date)` for a `YYYY-MM-DD` date.
    static func contains(_ date: String) -> Bool {
        var calendar = Calendar()
        return calendar.contains(date)
    }

    /// The same answer for many dates: each year's holidays are worked out once
    /// (consolidated-95 #28).
    struct Calendar {
        private var years: [Int: Set<String>] = [:]

        mutating func contains(_ date: String) -> Bool {
            let prefix = date.prefix(4)
            guard let year = Int(prefix), prefix.utf8.allSatisfy({ $0 >= 0x30 && $0 <= 0x39 }) else { return false }
            if let known = years[year] { return known.contains(date) }
            let holidays = BelgianHolidays.dates(in: year)
            years[year] = holidays
            return holidays.contains(date)
        }
    }
}

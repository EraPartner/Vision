import Foundation
import VisionNativeCore

/// `netWorthRepository.getNetWorthFromSnapshots` of `infoRepositoryNetWorth.ts`: the daily net
/// worth series (bank walk or transaction-flow fallback, plus forward-filled portfolio
/// snapshots), its current point and the monthly change.
enum NetWorthSeries {
    private static let holdingsOnly = "'crypto_exchange', 'wallet'"

    /// `NOT_TRACKING_ONLY`: rows attributed to a tracking-only or holdings-only account are out.
    /// `counts` is the condition for the account to count: in the history, or now.
    private static func notTrackingOnly(_ counts: String) -> String {
        """
                AND NOT EXISTS (
                  SELECT 1 FROM accounts a
                  WHERE a.id = t.account_id
                    AND (NOT \(counts)
                         OR a.type IN (\(holdingsOnly)))
                )
        """
    }

    /// `IS_LIABILITY_BY_ACCOUNT`: an unattributed row is liquid.
    private static let isLiabilityByAccount = """
                COALESCE(
                  (SELECT a.type = 'liability' FROM accounts a WHERE a.id = t.account_id),
                  false
                )
        """

    /// `walkAnswersCte(endYmd)` with the end bound as `?1`.
    private static let walkAnswers = """
          walk AS (
            SELECT EXISTS (
              SELECT 1
              FROM transactions t
              JOIN accounts a ON a.id = t.account_id
              WHERE t.is_active = true
                AND \(AccountBalanceSQL.countsInHistory("a"))
                AND a.type NOT IN (\(holdingsOnly))
                AND t.date <= ?1
            ) AS answers
          )
        """

    private static let attributedWhenWalkAnswers = """
                AND (t.account_id IS NOT NULL OR NOT (SELECT answers FROM walk))
        """

    private static let dayGrid = """
          days(day) AS (
            SELECT start_date FROM bounds WHERE start_date <= end_date
            UNION ALL
            SELECT add_days(d.day, 1)
            FROM days d, bounds b
            WHERE add_days(d.day, 1) <= b.end_date
          ),
        """

    /// One row before conversion: its day, liability bucket, currency and amount.
    struct Row {
        let day: String
        let isLiability: Bool
        let currency: String
        let amount: Double
    }

    /// The liquid and the liability balance of one day.
    private struct DayTotals: Equatable {
        var liquid = 0.0
        var liabilities = 0.0
    }

    struct Point {
        var date: String
        var liquid: Double
        var liabilities: Double
        var investments: Double
        var netWorth: Double
    }

    static func build(_ session: BackendSession, target: String, liveInvestments: Double?) throws
        -> [String: JSONValue]
    {
        let today = session.today()
        let firstRow = try session.row(
            """
            WITH \(walkAnswers)
            SELECT least(
              (SELECT min(snapshot_date) FROM portfolio_performance_snapshots WHERE currency = ?2),
              (SELECT min(t.date) FROM transactions t
                WHERE t.is_active = true AND t.date <= ?1
                  \(notTrackingOnly(AccountBalanceSQL.countsInHistory("a"))) \(attributedWhenWalkAnswers))
            ) AS first_data_date
            """,
            [.text(today), .text(target)])
        let firstText = try firstRow.flatMap { try text($0, "first_data_date") }
        guard let firstText, !firstText.isEmpty else {
            // No bank day and no snapshot yet: the live valuation is still today's whole net
            // worth, where Bun answered 0 for a portfolio-only user (Astra audit-102 #97, Swift
            // only). The series stays empty until there is history.
            let live = liveInvestments.flatMap { $0.isFinite && $0 != 0 ? cents($0) : nil }
            return [
                "current": .object([
                    "liquid": .int(0), "liabilities": .int(0),
                    "investments": live.map(number) ?? .int(0), "netWorth": live.map(number) ?? .int(0),
                    "currency": .string(target),
                ]),
                "monthlyChange": .int(0),
                "monthlyChangePercent": .int(0),
                "snapshots": .array([]),
            ]
        }
        let first = SQLTimestamps.formatDate(try SQLTimestamps.parseDate(String(firstText.prefix(10))))

        var investmentsByDay: [String: Double] = [:]
        for row in try session.rows(
            """
            SELECT to_char(snapshot_date, 'YYYY-MM-DD') AS day, value AS investments
            FROM portfolio_performance_snapshots
            WHERE currency = ?1
            ORDER BY snapshot_date ASC
            """, [.text(target)])
        {
            guard let day = try row.optionalText("day") else { continue }
            investmentsByDay[day] = numberOrZero(try text(row, "investments"))
        }

        // `computedBalanceSeriesCtes({ byCurrency: true })` over the bank accounts in net worth.
        var liabilities: [AccountID: Bool] = [:]
        var closingDays: [AccountID: String?] = [:]
        for row in try session.rows(
            """
            SELECT a.id, (a.type = 'liability') AS is_liability, \(AccountBalanceSQL.closingDay("a")) AS closing_day
            FROM accounts a
            WHERE \(AccountBalanceSQL.countsInHistory("a")) AND a.type NOT IN (\(holdingsOnly))
            """)
        {
            let id = AccountID(rawValue: try row.integerId("id"))
            liabilities[id] = try row.optionalBool("is_liability") ?? false
            closingDays[id] = .some(try row.optionalText("closing_day"))
        }
        let balances = try LedgerBalances.daily(session, accounts: closingDays, from: first, through: today)

        let currentRows = try session.rows(
            """
            SELECT a.name AS bank_account,
                   (a.type = 'liability') AS is_liability,
                   COALESCE(a.currency, 'EUR') AS account_currency,
                   bp.balance_parts AS balance_parts
            FROM accounts a
            \(AccountBalanceSQL.balancePartsJoin(asOfDate: "?1"))
            WHERE \(AccountBalanceSQL.countsNow("a"))
              AND a.type NOT IN (\(holdingsOnly))
            """, [.text(today)])
        var currentParts: [Row] = []
        for row in currentRows {
            let isLiability = try row.optionalBool("is_liability") ?? false
            for part in try AccountsArea.balanceParts(try row.optionalText("balance_parts")) {
                currentParts.append(
                    Row(
                        day: today, isLiability: isLiability, currency: part.currency,
                        amount: part.balance.toNumber))
            }
        }

        var converter = try Converter(session, target: target)
        let current = try converter.convert(currentParts)
        let days = try daysThrough(from: first, to: today)
        var totals: [DayTotals]

        if let filled = try dailyTotals(balances, liabilities: liabilities, days: days, converter: &converter) {
            totals = filled
        } else {
            let flowRows = try session.rows(
                """
                WITH RECURSIVE bounds AS (
                  SELECT ?1 AS start_date, ?2 AS end_date
                ),
                \(dayGrid)
                flow_rows AS (
                  SELECT
                    t.date AS day,
                    COALESCE(t.currency, 'EUR') AS currency,
                    \(isLiabilityByAccount) AS is_liability,
                    t.amount
                  FROM transactions t
                  WHERE t.is_active = true
                    AND t.date >= (SELECT start_date FROM bounds)
                    AND t.date <= (SELECT end_date FROM bounds)
                    \(notTrackingOnly(AccountBalanceSQL.countsNow("a")))
                ),
                buckets AS (
                  SELECT DISTINCT currency, is_liability FROM flow_rows
                ),
                tx_daily AS (
                  SELECT
                    day,
                    currency,
                    is_liability,
                    COALESCE(dec_sum(amount), '0') AS amount
                  FROM flow_rows
                  GROUP BY day, currency, is_liability
                ),
                tx_series AS (
                  SELECT
                    d.day,
                    b.currency,
                    b.is_liability,
                    COALESCE(td.amount, '0') AS amount
                  FROM days d
                  CROSS JOIN buckets b
                  LEFT JOIN tx_daily td
                    ON td.day = d.day
                   AND td.currency = b.currency
                   AND td.is_liability = b.is_liability
                ),
                tx_cumulative AS (
                  SELECT
                    day,
                    currency,
                    is_liability,
                    dec_sum(amount) OVER (PARTITION BY currency, is_liability ORDER BY day) AS value
                  FROM tx_series
                )
                SELECT
                  to_char(day, 'YYYY-MM-DD') AS day,
                  currency,
                  is_liability AS is_liability,
                  value
                FROM tx_cumulative
                ORDER BY day, currency, is_liability
                """,
                [.text(first), .text(today)]
            ).map { row in
                Row(
                    day: try row.text("day"), isLiability: try row.optionalBool("is_liability") ?? false,
                    currency: try row.optionalText("currency") ?? "EUR",
                    amount: amountNumber(try text(row, "value")))
            }
            var byDay: [String: DayTotals] = [:]
            for (row, amount) in try converter.convert(flowRows) {
                add(amount, isLiability: row.isLiability, to: &byDay[row.day, default: DayTotals()])
            }
            totals = days.map { byDay[$0] ?? DayTotals() }
        }

        var points: [Point] = []
        points.reserveCapacity(days.count)
        var lastInvestments = 0.0
        var previous: (totals: DayTotals, investments: Double)?
        for (day, total) in zip(days, totals) {
            if let value = investmentsByDay[day] { lastInvestments = value }
            // Most days change nothing, and rounding is the costly part.
            if let previous, previous.totals == total, previous.investments == lastInvestments, var point = points.last {
                point.date = day
                points.append(point)
                continue
            }
            previous = (total, lastInvestments)
            let liquid = cents(total.liquid)
            let liabilities = cents(total.liabilities)
            let investments = cents(lastInvestments)
            points.append(
                Point(
                    date: day, liquid: liquid, liabilities: liabilities, investments: investments,
                    netWorth: cents(liquid + liabilities + investments)))
        }

        points = sanitizeInvestmentSpikes(points)

        if !current.isEmpty, var last = points.last {
            var liquidNow = PrecisionDecimal.zero
            var liabilitiesNow = PrecisionDecimal.zero
            for (row, amount) in current {
                if row.isLiability {
                    liabilitiesNow = liabilitiesNow.plus(decimal(amount))
                } else {
                    liquidNow = liquidNow.plus(decimal(amount))
                }
            }
            last.liquid = cents(liquidNow.toNumber)
            last.liabilities = cents(liabilitiesNow.toNumber)
            last.netWorth = cents(last.liquid + last.liabilities + last.investments)
            points[points.count - 1] = last
        }

        if let liveInvestments, liveInvestments.isFinite, var last = points.last {
            let investments = cents(liveInvestments)
            last.investments = investments
            last.netWorth = cents(last.liquid + (last.liabilities.isNaN ? 0 : last.liabilities) + investments)
            points[points.count - 1] = last
        }

        let latest = points.last ?? Point(date: "", liquid: 0, liabilities: 0, investments: 0, netWorth: 0)
        var baseline: Point?
        if !latest.date.isEmpty {
            let month = String(latest.date.prefix(7))
            let firstIndex = points.firstIndex { $0.date.hasPrefix(month) } ?? -1
            baseline = firstIndex > 0 ? points[firstIndex - 1] : points.first
        } else {
            baseline = points.first
        }
        let monthlyChange = baseline.map { latest.netWorth - $0.netWorth } ?? 0
        let monthlyChangePercent: Double
        if let baseline, baseline.netWorth != 0 {
            monthlyChangePercent = (monthlyChange / abs(baseline.netWorth)) * 100
        } else {
            monthlyChangePercent = 0
        }

        return [
            "current": .object([
                "liquid": number(latest.liquid), "liabilities": number(latest.liabilities),
                "investments": number(latest.investments), "netWorth": number(latest.netWorth),
                "currency": .string(target),
            ]),
            "monthlyChange": number(cents(monthlyChange)),
            "monthlyChangePercent": number(cents(monthlyChangePercent)),
            "snapshots": .array(
                points.map { point in
                    .object([
                        "date": .string(point.date), "liquid": number(point.liquid),
                        "liabilities": number(point.liabilities), "investments": number(point.investments),
                        "netWorth": number(point.netWorth),
                    ])
                }),
            "unconvertedCurrencies": .array(converter.unconverted.sorted().map(JSONValue.string)),
        ]
    }

    // MARK: - Daily totals

    /// Every day from `first` through `last`.
    private static func daysThrough(from first: String, to last: String) throws -> [String] {
        var days: [String] = []
        var day = try SQLTimestamps.parseDate(first)
        let end = try SQLTimestamps.parseDate(last)
        while SQLTimestamps.diffDays(end, day) >= 0 {
            days.append(SQLTimestamps.formatDate(day))
            day = try SQLTimestamps.addDays(day, 1)
        }
        return days
    }

    private static func add(_ amount: Double, isLiability: Bool, to totals: inout DayTotals) {
        if isLiability {
            totals.liabilities = decimal(totals.liabilities).plus(decimal(amount)).toNumber
        } else {
            totals.liquid = decimal(totals.liquid).plus(decimal(amount)).toNumber
        }
    }

    /// One account's currency partition, read day by day.
    private struct Partition {
        let currency: String
        let isLiability: Bool
        let closingDay: String?
        let changes: [(day: String, amount: Double)]
        /// Nil in the target currency.
        var rates: (from: RateWalk, to: RateWalk)?
        var next = 0

        /// The converted balance of `day`, which comes after every day asked before: nil before the
        /// partition's first row, from its closing day on, and on a day without a usable rate.
        mutating func amount(on day: String) -> (value: Double?, isUnconverted: Bool) {
            if let closingDay, day >= closingDay { return (nil, false) }
            while next < changes.count, changes[next].day <= day { next += 1 }
            guard next > 0 else { return (nil, false) }
            let amount = changes[next - 1].amount
            guard rates != nil else { return (amount, false) }
            guard let from = rates?.from.rate(on: day), from != 0, let to = rates?.to.rate(on: day), to != 0
            else { return (nil, amount != 0) }
            return ((amount * from) / to, false)
        }
    }

    /// Each day's totals over the balances of that day, converted at the day's rates; nil when no
    /// balance converts on any day.
    private static func dailyTotals(
        _ balances: [LedgerBalances.DailyBalances], liabilities: [AccountID: Bool], days: [String],
        converter: inout Converter
    ) throws -> [DayTotals]? {
        var partitions = try balances.map { balance in
            Partition(
                currency: balance.partition.currency,
                isLiability: balance.partition.account.flatMap { liabilities[$0] } ?? false,
                closingDay: balance.closingDay,
                changes: balance.changes.map { ($0.day, amountNumber($0.balance.description)) },
                rates: try converter.walks(from: balance.partition.currency))
        }
        var totals: [DayTotals] = []
        totals.reserveCapacity(days.count)
        var amounts = [Double?](repeating: nil, count: partitions.count)
        var converts = false
        for day in days {
            // A day adds up again only when a balance or a rate moved.
            var moved = false
            for index in partitions.indices {
                let (amount, isUnconverted) = partitions[index].amount(on: day)
                if isUnconverted { converter.unconverted.insert(code(partitions[index].currency)) }
                guard amount != amounts[index] else { continue }
                amounts[index] = amount
                moved = true
            }
            guard moved else {
                totals.append(totals.last ?? DayTotals())
                continue
            }
            var total = DayTotals()
            for (partition, amount) in zip(partitions, amounts) {
                guard let amount else { continue }
                add(amount, isLiability: partition.isLiability, to: &total)
                converts = true
            }
            totals.append(total)
        }
        return converts ? totals : nil
    }

    // MARK: - Conversion

    /// `convertRowsWithHistoricalRateFallback(rows, target, "day", tally)`: each row at the
    /// stored rate on or before its day, else the latest stored rate; a row with neither is
    /// left out and its currency tallied.
    struct Converter {
        let target: String
        let latest: [String: Double]
        var index: [String: [(day: String, rate: Double)]] = [:]
        var indexed: Set<String> = []
        var unconverted: Set<String> = []
        let session: BackendSession

        init(_ session: BackendSession, target: String) throws {
            self.session = session
            self.target = NetWorthSeries.code(target)
            var latest: [String: Double] = [:]
            for (currency, rate) in try AccountsArea.latestRatesToEur(session) { latest[currency] = rate.toNumber }
            self.latest = latest
        }

        private mutating func load(_ currencies: Set<String>) throws {
            let wanted = currencies.union([target]).subtracting(indexed)
            guard !wanted.isEmpty else { return }
            let fetched = try PricesArea.historicalRateIndex(session, currencies: wanted.sorted())
            for (currency, entries) in fetched { index[currency] = entries }
            indexed.formUnion(wanted)
        }

        /// The rates that convert `currency` into the target on days asked in order; nil when it is
        /// the target.
        mutating func walks(from currency: String) throws -> (from: RateWalk, to: RateWalk)? {
            let currency = NetWorthSeries.code(currency)
            guard currency != target else { return nil }
            try load([currency])
            return (walk(currency), walk(target))
        }

        private func walk(_ currency: String) -> RateWalk {
            if currency == "EUR" { return RateWalk([], latest: 1) }  // lint:allow string-literal-compare the fixed base currency of the FX index
            return RateWalk(index[currency] ?? [], latest: latest[currency])
        }

        mutating func convert(_ rows: [Row]) throws -> [(Row, Double)] {
            guard !rows.isEmpty else { return [] }
            try load(Set(rows.map { NetWorthSeries.code($0.currency) }))
            var out: [(Row, Double)] = []
            for row in rows {
                let currency = NetWorthSeries.code(row.currency)
                if currency == target {
                    out.append((row, row.amount))
                    continue
                }
                let from = rate(currency, row.day)
                let to = rate(target, row.day)
                guard let from, from != 0, let to, to != 0 else {
                    if row.amount != 0 { unconverted.insert(currency) }
                    continue
                }
                out.append((row, (row.amount * from) / to))
            }
            return out
        }

        private func rate(_ currency: String, _ day: String) -> Double? {
            if currency == "EUR" { return 1 }  // lint:allow string-literal-compare the fixed base currency of the FX index
            return PricesArea.findRate(index, currency, day) ?? latest[currency]
        }
    }

    /// `(currency || "EUR").toUpperCase().trim()`.
    static func code(_ currency: String) -> String {
        let trimmed = currency.uppercased().trimmingCharacters(in: .whitespaces)
        return currency.isEmpty ? "EUR" : trimmed
    }

    // MARK: - Spike sanitizer

    /// `sanitizeIsolatedDailyInvestmentSpikes`: `sanitizeIsolatedValueSpikes(points,
    /// 'investments')`, then net worth recomputed on each smoothed point.
    static func sanitizeInvestmentSpikes(_ points: [Point]) -> [Point] {
        guard points.count >= 3 else { return points }
        var out = points
        let minJump = Foundation.log(1.18)
        let neighborTolerance = Foundation.log(1.12)
        let localNeedleRatio = 1.8
        for i in 1..<(out.count - 1) {
            let prev = out[i - 1].investments
            let current = out[i].investments
            let next = out[i + 1].investments
            guard prev.isFinite, current.isFinite, next.isFinite else { continue }
            guard prev > 0, current > 0, next > 0 else { continue }
            let jump = Foundation.log(current / prev)
            let revert = Foundation.log(next / current)
            let bridge = Foundation.log(next / prev)
            let opposite = (jump > 0 && revert < 0) || (jump < 0 && revert > 0)
            let largeMove = abs(jump) >= minJump && abs(revert) >= minJump
            let bridgeNormal = abs(bridge) <= neighborTolerance
            let peak = current >= max(prev, next) * localNeedleRatio && bridgeNormal
            let trough = current * localNeedleRatio <= min(prev, next) && bridgeNormal
            if (opposite && largeMove && bridgeNormal) || peak || trough {
                out[i].investments = cents((prev * next).squareRoot())
            }
        }
        for i in out.indices where out[i].investments != points[i].investments {
            let liquid = out[i].liquid.isNaN ? 0 : out[i].liquid
            let liabilities = out[i].liabilities.isNaN ? 0 : out[i].liabilities
            out[i].netWorth = cents(liquid + liabilities + out[i].investments)
        }
        return out
    }

    // MARK: - Helpers

    /// `roundMoney(number)`: half-even cents through decimal.js.
    static func cents(_ value: Double) -> Double { PortfolioSummaryResponse.round(decimal(value)) }

    static func decimal(_ value: Double) -> PrecisionDecimal { PortfolioSummaryResponse.decimal(value) }

    static func number(_ value: Double) -> JSONValue { InfoArea.number(value) }

    /// `toNumber(toDecimal(text ?? 0))`.
    static func amountNumber(_ text: String?) -> Double { PortfolioSummaryResponse.decimal(text).toNumber }

    /// `nanToZero(Number(text))`.
    static func numberOrZero(_ text: String?) -> Double { PortfolioSummaryResponse.numberOrZero(text) }

    /// A TEXT, INTEGER or REAL column as text (a NUMERIC column may arrive as any of them).
    static func text(_ row: SQLRow, _ column: String) throws -> String? {
        if let value = try? row.optionalText(column) { return value }
        if let value = try? row.optionalInt64(column) { return String(value) }
        if let value = try row.optionalDouble(column) { return SQLArguments.wireText(value) }
        return nil
    }
}

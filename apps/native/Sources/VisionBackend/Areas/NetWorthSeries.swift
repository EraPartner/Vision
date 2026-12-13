import Foundation
import VisionNativeCore

/// `netWorthRepository.getNetWorthFromSnapshots` of `infoRepositoryNetWorth.ts`: the daily net
/// worth series (bank walk or transaction-flow fallback, plus forward-filled portfolio
/// snapshots), its current point and the monthly change.
enum NetWorthSeries {
    private static let holdingsOnly = "'crypto_exchange', 'wallet'"

    /// `NOT_TRACKING_ONLY`: rows attributed to a tracking-only or holdings-only account are out.
    private static let notTrackingOnly = """
                AND NOT EXISTS (
                  SELECT 1 FROM accounts a
                  WHERE a.id = t.account_id
                    AND (a.in_net_worth = false
                         OR a.type IN (\(holdingsOnly)))
                )
        """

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
                AND a.in_net_worth = true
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

    /// `computedBalanceSeriesCtes({ byCurrency: true })` over `account_list` and `days`.
    private static var balanceSeries: String {
        let firstDay = "(SELECT first_day FROM bs_span)"
        let chronology = AccountBalanceSQL.chronology
        return """
          bs_span AS (
            SELECT MIN(day) AS first_day, MAX(day) AS last_day FROM days
          ),
          bs_opening AS (
            SELECT p.account_id,
                   p.currency,
                   p.currency AS row_currency,
                   add_days(\(firstDay), -1) AS date,
                   -1 AS id,
                   dec_key('-1') AS chronology,
                   dec_add(COALESCE(anch.balance, '0'), (
                     SELECT COALESCE(dec_sum(t.amount), '0')
                     FROM transactions t
                     WHERE t.account_id = p.account_id AND t.is_active = 1
                       AND t.date < \(firstDay)
                       AND t.currency = p.currency
                       AND \(AccountBalanceSQL.afterAnchor("t", "anch"))
                   )) AS balance,
                   '0' AS amount
            FROM (
              SELECT p0.account_id, p0.currency,
                     (SELECT t.id
                        FROM transactions t
                       WHERE t.account_id = p0.account_id AND t.is_active = 1
                         AND t.balance IS NOT NULL
                         AND t.date < \(firstDay)
                         AND t.currency = p0.currency
                       ORDER BY \(AccountBalanceSQL.newestFirst("t"))
                       LIMIT 1) AS anchor_id
              FROM (
                SELECT DISTINCT t.account_id, COALESCE(t.currency, 'EUR') AS currency
                FROM transactions t
                JOIN account_list bs_al ON bs_al.account_id = t.account_id
                WHERE t.is_active = 1 AND t.date < \(firstDay)
              ) p0
            ) p
            LEFT JOIN transactions anch ON anch.id = p.anchor_id
          ),
          bs_src AS (
            SELECT account_id, currency, row_currency, date, id, chronology, balance, amount
            FROM bs_opening
            UNION ALL
            SELECT t.account_id,
                   COALESCE(t.currency, 'EUR'),
                   COALESCE(t.currency, 'EUR'),
                   t.date, t.id, \(chronology("t")), t.balance, t.amount
            FROM transactions t
            JOIN account_list bs_al ON bs_al.account_id = t.account_id
            WHERE t.is_active = 1
              AND t.date >= \(firstDay)
              AND t.date <= (SELECT last_day FROM bs_span)
          ),
          bs_rows AS (
            SELECT account_id,
                   currency,
                   row_currency,
                   date,
                   id,
                   chronology,
                   balance,
                   greatest(date, \(firstDay)) AS day,
                   LEAD(greatest(date, \(firstDay))) OVER bs_w AS next_day,
                   dec_sum(amount) OVER bs_w AS cum,
                   COUNT(balance) OVER bs_w AS stamp_group
            FROM bs_src
            WINDOW bs_w AS (PARTITION BY account_id, currency ORDER BY date, chronology, id)
          ),
          bs_carry AS (
            SELECT account_id, currency, row_currency, day, next_day, cum,
                   dec_sum(CASE WHEN balance IS NOT NULL THEN dec_sub(balance, cum) END)
                     OVER (PARTITION BY account_id, currency, stamp_group) AS adj
            FROM bs_rows
          ),
          bs_day_end AS (
            SELECT account_id, currency, row_currency, day,
                   dec_add(cum, COALESCE(adj, '0')) AS balance
            FROM bs_carry
            WHERE next_day IS NOT day
          ),
          bs_spans AS (
            SELECT account_id, currency, balance, row_currency,
                   day AS from_day,
                   COALESCE(
                     add_days(LEAD(day) OVER (PARTITION BY account_id, currency ORDER BY day), -1),
                     (SELECT last_day FROM bs_span)
                   ) AS thru_day
            FROM bs_day_end
          ),
          bs_fill AS (
            SELECT account_id, currency, from_day AS day, balance, row_currency, thru_day
            FROM bs_spans
            WHERE from_day <= thru_day
            UNION ALL
            SELECT account_id, currency, add_days(day, 1), balance, row_currency, thru_day
            FROM bs_fill
            WHERE day < thru_day
          ),
          balance_series AS (
            SELECT account_id, currency, day, balance, row_currency
            FROM bs_fill
          )
        """
    }

    /// One row before conversion: its day, liability bucket, currency and amount.
    struct Row {
        let day: String
        let isLiability: Bool
        let currency: String
        let amount: Double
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
                WHERE t.is_active = true AND t.date <= ?1 \(notTrackingOnly) \(attributedWhenWalkAnswers))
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

        let historyRows = try session.rows(
            """
            WITH RECURSIVE bounds AS (
              SELECT ?1 AS start_date, ?2 AS end_date
            ),
            \(dayGrid)
            account_list AS (
              SELECT a.id AS account_id, a.name AS bank_account,
                     (a.type = 'liability') AS is_liability,
                     a.currency AS account_currency
              FROM accounts a
              WHERE a.in_net_worth = true
                AND a.type NOT IN (\(holdingsOnly))
                AND a.id IN (
                  SELECT t.account_id FROM transactions t
                   WHERE t.is_active = true AND t.account_id IS NOT NULL
                )
            ),
            \(balanceSeries)
            SELECT
              to_char(s.day, 'YYYY-MM-DD') AS day,
              a.bank_account,
              a.is_liability AS is_liability,
              COALESCE(s.row_currency, a.account_currency, 'EUR') AS currency,
              s.balance
            FROM balance_series s
            JOIN account_list a ON a.account_id = s.account_id
            ORDER BY s.day, s.account_id
            """,
            [.text(first), .text(today)]
        ).map { row in
            Row(
                day: try row.text("day"), isLiability: try row.optionalBool("is_liability") ?? false,
                currency: try row.optionalText("currency") ?? "EUR",
                amount: amountNumber(try text(row, "balance")))
        }

        let currentRows = try session.rows(
            """
            SELECT a.name AS bank_account,
                   (a.type = 'liability') AS is_liability,
                   COALESCE(a.currency, 'EUR') AS account_currency,
                   bp.balance_parts AS balance_parts
            FROM accounts a
            \(AccountBalanceSQL.balancePartsJoin(asOfDate: "?1"))
            WHERE a.in_net_worth = true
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
        var history = try converter.convert(historyRows)
        let current = try converter.convert(currentParts)

        if history.isEmpty {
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
                    \(notTrackingOnly)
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
            history = try converter.convert(flowRows)
        }

        var liquidByDay: [String: Double] = [:]
        var liabilitiesByDay: [String: Double] = [:]
        for (row, amount) in history {
            if row.isLiability {
                liabilitiesByDay[row.day] = decimal(liabilitiesByDay[row.day] ?? 0).plus(decimal(amount)).toNumber
            } else {
                liquidByDay[row.day] = decimal(liquidByDay[row.day] ?? 0).plus(decimal(amount)).toNumber
            }
        }

        var points: [Point] = []
        var lastInvestments = 0.0
        var day = try SQLTimestamps.parseDate(first)
        let end = try SQLTimestamps.parseDate(today)
        while SQLTimestamps.formatDate(day) <= SQLTimestamps.formatDate(end) {
            let key = SQLTimestamps.formatDate(day)
            let liquid = cents(liquidByDay[key] ?? 0)
            let liabilities = cents(liabilitiesByDay[key] ?? 0)
            if let value = investmentsByDay[key] { lastInvestments = value }
            let investments = cents(lastInvestments)
            points.append(
                Point(
                    date: key, liquid: liquid, liabilities: liabilities, investments: investments,
                    netWorth: cents(liquid + liabilities + investments)))
            day = try SQLTimestamps.addDays(day, 1)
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

        mutating func convert(_ rows: [Row]) throws -> [(Row, Double)] {
            guard !rows.isEmpty else { return [] }
            let wanted = Set(rows.map { NetWorthSeries.code($0.currency) } + [target]).subtracting(indexed)
            if !wanted.isEmpty {
                let fetched = try PricesArea.historicalRateIndex(session, currencies: wanted.sorted())
                for (currency, entries) in fetched { index[currency] = entries }
                indexed.formUnion(wanted)
            }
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
                    unconverted.insert(currency)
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

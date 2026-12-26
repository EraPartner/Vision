import Foundation
import VisionNativeCore

extension SnapshotBuilder {
    /// `BATCH_SIZE`: rows per upsert statement.
    static let batchSize = 500

    /// `SNAPSHOT_DECIMAL_COLUMNS`: each decimal snapshot column with its NUMERIC(p, s). The day walk
    /// computes plain numbers; each is stored as the text `vision_numeric` makes of it, which
    /// rounds half away from zero as the PostgreSQL assignment cast did (ADR-263).
    private static let decimalColumns: [(name: String, precision: Int, scale: Int, value: @Sendable (Row) -> Double)] = [
        ("invested", 18, 6, { $0.invested }),
        ("value", 18, 6, { $0.value }),
        ("stocks_etfs_value", 18, 6, { $0.stocksEtfsValue }),
        ("crypto_value", 18, 6, { $0.cryptoValue }),
        ("metals_value", 18, 6, { $0.metalsValue }),
        ("cash_value", 18, 6, { $0.cashValue }),
        ("gain_loss", 18, 6, { $0.gainLoss }),
        ("return_pct", 10, 4, { $0.returnPct }),
        ("inflation_adjusted_value", 18, 6, { $0.inflationAdjustedValue }),
        ("stocks_etfs_invested", 18, 6, { $0.stocksEtfsInvested }),
        ("crypto_invested", 18, 6, { $0.cryptoInvested }),
        ("metals_invested", 18, 6, { $0.metalsInvested }),
        ("value_fx_neutral", 18, 2, { $0.valueFxNeutral }),
    ]

    /// `computeAndStoreSnapshots`: recompute all daily snapshots and persist them in one
    /// transaction, so concurrent readers (e.g. /api/info/net-worth during startup warmup) see
    /// either fully-old or fully-new state. The answer is the computed rows.
    ///
    /// Only the days whose stored values differ are written: at launch that is normally today's.
    /// Without a change nothing is written, and the answers cached under the write stamp stay.
    ///
    /// The walk runs beside the database, which answers the screens meanwhile. Rows that changed
    /// before the walk ended are walked again, then without letting anything in between.
    public static func computeAndStoreSnapshots(
        _ targetCurrency: String = "EUR", database: BackendDatabase  // lint:allow raw-currency the target currency the service's parameter names
    ) async throws -> [Row] {
        @Sendable func version(_ session: BackendSession) -> (connection: UInt64, writes: [Int]) {
            (session.connection.serial, Source.tables.map(session.connection.writes(to:)))
        }
        let (read, readVersion) = try await database.run { session in (try source(session), version(session)) }
        let walked = try read.map { try computeDailySnapshots(targetCurrency, $0) } ?? []
        return try await database.run { session in
            let snapshots = version(session) == readVersion ? walked : try computeDailySnapshots(targetCurrency, session)
            guard let first = snapshots.first?.snapshotDate, let last = snapshots.last?.snapshotDate else {
                // Without a holding there are no rows: the history of holdings that are gone must not
                // stay in the charts.
                _ = try session.write(
                    "DELETE FROM portfolio_performance_snapshots WHERE currency = ?", [.text(targetCurrency)])
                return []
            }

            let includeFxNeutral = hasFxNeutralColumn(session)
            let columns = decimalColumns.filter { includeFxNeutral || $0.name != "value_fx_neutral" }
            let names = columns.map(\.name).joined(separator: ", ")

            var stored: [String: [SQLValue]] = [:]
            var hasOtherDays = false
            try session.scan(
                "SELECT snapshot_date, \(names) FROM portfolio_performance_snapshots WHERE currency = ?",
                [.text(targetCurrency)]
            ) { values in
                guard case .text(let day) = values[0], day >= first, day <= last else {
                    hasOtherDays = true
                    return true
                }
                stored[day] = Array(values.dropFirst())
                return true
            }
            var changed: [SQLValue] = []
            var changedDays = 0
            for snapshot in snapshots {
                let values = try columns.map { column -> SQLValue in
                    let exact = try ExactDecimal.parse(SQLArguments.wireText(column.value(snapshot)))
                    return .text(try exact.coerced(precision: column.precision, scale: column.scale).description)
                }
                guard stored[snapshot.snapshotDate] != values else { continue }
                changed += [.text(snapshot.snapshotDate), .text(targetCurrency)] + values
                changedDays += 1
            }
            guard changedDays > 0 || hasOtherDays else { return snapshots }

            let rowCells = "(" + String(repeating: "?, ", count: columns.count + 2) + "NOW())"
            let width = columns.count + 2
            let updates = columns.map { "\($0.name) = EXCLUDED.\($0.name)" } + ["computed_at = NOW()"]
            try session.transaction {
                if hasOtherDays {
                    _ = try session.write(
                        """
                        DELETE FROM portfolio_performance_snapshots
                        WHERE currency = ? AND NOT (snapshot_date BETWEEN ? AND ?)
                        """,
                        [.text(targetCurrency), .text(first), .text(last)])
                }
                for start in stride(from: 0, to: changedDays, by: batchSize) {
                    let end = min(start + batchSize, changedDays)
                    _ = try session.write(
                        """
                        INSERT INTO portfolio_performance_snapshots \
                        (snapshot_date, currency, \(names), computed_at) \
                        VALUES \([String](repeating: rowCells, count: end - start).joined(separator: ", ")) \
                        ON CONFLICT (snapshot_date, currency) DO UPDATE SET \(updates.joined(separator: ", "))
                        """,
                        Array(changed[(start * width)..<(end * width)]))
                }
            }
            return snapshots
        }
    }

    /// `hasFxNeutralColumn`: migrations are user-applied, so the writer degrades gracefully
    /// on databases that haven't run 0039 yet — the FX-neutral series is not persisted.
    static func hasFxNeutralColumn(_ session: BackendSession) -> Bool {
        ((try? session.rows(
            """
            SELECT 1 FROM pragma_table_info('portfolio_performance_snapshots') \
            WHERE name = 'value_fx_neutral' LIMIT 1
            """)) ?? []).isEmpty == false
    }

    // MARK: - The spike sanitiser (`sanitizeSnapshotSpikes`)

    /// `sanitizeSnapshotSpikes`: `sanitizeIsolatedValueSpikes(snapshots, 'value')` with the
    /// sleeve legs smoothed alongside, the total reconciled against the stored sleeves, and
    /// the FX-neutral parallel total rescaled to the shared cash leg.
    static func sanitizeSnapshotSpikes(_ snapshots: [Row]) -> [Row] {
        guard snapshots.count >= 3 else { return snapshots }
        var out = snapshots
        let minJump = Foundation.log(1.18)
        let neighborTolerance = Foundation.log(1.12)
        let localNeedleRatio = 1.8
        // Each leg and the total are rounded to cents independently upstream, so an exact
        // decomposition can still show a few cents of drift.
        let decompositionTolerance = PortfolioSummaryResponse.decimal("0.05")

        func smoothedMean(_ a: Double, _ b: Double) -> Double {
            let va = a.isNaN ? 0 : a
            let vb = b.isNaN ? 0 : b
            let mean = va > 0 && vb > 0 ? (va * vb).squareRoot() : (va + vb) / 2
            return PortfolioSummaryResponse.round(decimal(mean))
        }

        let sumFields: [WritableKeyPath<Row, Double>] = [
            \Row.stocksEtfsValue, \Row.cryptoValue, \Row.metalsValue, \Row.cashValue,
        ]
        let extraFields: [WritableKeyPath<Row, Double>] = [
            \Row.stocksEtfsValue, \Row.cryptoValue, \Row.metalsValue, \Row.valueFxNeutral,
        ]

        func sumOf(_ row: Row, _ fields: [WritableKeyPath<Row, Double>]) -> PrecisionDecimal? {
            var legs: [PrecisionDecimal] = []
            for field in fields {
                let leg = row[keyPath: field]
                guard leg.isFinite else { return nil }
                legs.append(decimal(leg))
            }
            return legs.reduce(PrecisionDecimal.zero) { $0.plus($1) }
        }

        func decomposes(_ row: Row) -> Bool {
            let total = row.value
            guard let parts = sumOf(row, sumFields), total.isFinite else { return false }
            return decimal(total).minus(parts).abs.lte(decompositionTolerance)
        }

        for i in 1..<(out.count - 1) {
            let prev = out[i - 1].value
            let current = out[i].value
            let next = out[i + 1].value
            guard prev.isFinite, current.isFinite, next.isFinite else { continue }
            guard prev > 0, current > 0, next > 0 else { continue }
            let jump = Foundation.log(current / prev)
            let revert = Foundation.log(next / current)
            let bridge = Foundation.log(next / prev)
            let oppositeDirections = (jump > 0 && revert < 0) || (jump < 0 && revert > 0)
            let largeMove = abs(jump) >= minJump && abs(revert) >= minJump
            let bridgeLooksNormal = abs(bridge) <= neighborTolerance
            let localNeedlePeak =
                current >= Swift.max(prev, next) * localNeedleRatio && bridgeLooksNormal
            let localNeedleTrough =
                current * localNeedleRatio <= Swift.min(prev, next) && bridgeLooksNormal
            if (oppositeDirections && largeMove && bridgeLooksNormal) || localNeedlePeak
                || localNeedleTrough
            {
                let reconcilable =
                    decomposes(out[i - 1]) && decomposes(out[i]) && decomposes(out[i + 1])
                for field in extraFields {
                    out[i][keyPath: field] =
                        smoothedMean(out[i - 1][keyPath: field], out[i + 1][keyPath: field])
                }
                let reconciled = reconcilable ? sumOf(out[i], sumFields) : nil
                out[i].value =
                    PortfolioSummaryResponse.round(
                        reconciled ?? decimal((prev * next).squareRoot()))

                guard let reconciled else { continue }
                // The FX-neutral parallel total: the quoted part rescaled, the cash leg kept.
                guard out[i - 1].valueFxNeutral.isFinite, out[i + 1].valueFxNeutral.isFinite else { continue }
                var ratios: [Double] = []
                for (neighbor, mainTotal) in [(out[i - 1], prev), (out[i + 1], next)] {
                    let exclusive = decimal(mainTotal).minus(decimal(neighbor.cashValue))
                    guard exclusive.gt(.zero) else { continue }
                    let rowRatio =
                        (try? decimal(neighbor.valueFxNeutral).minus(decimal(neighbor.cashValueFxNeutral))
                            .dividedBy(exclusive))?
                        .toNumber
                    if let rowRatio, rowRatio.isFinite, rowRatio > 0 { ratios.append(rowRatio) }
                }
                // A neighbor holding nothing outside the cash leg carries no ratio; with neither
                // usable the quoted part is degenerate, and 1 leaves an all-cash portfolio on its
                // own FX-neutral cash leg.
                let ratio =
                    ratios.count == 2 ? (ratios[0] * ratios[1]).squareRoot() : (ratios.first ?? 1)
                out[i].valueFxNeutral = PortfolioSummaryResponse.round(
                    reconciled.minus(decimal(out[i].cashValue)).times(decimal(ratio))
                        .plus(decimal(out[i].cashValueFxNeutral)))
            }
        }
        return out
    }

    // MARK: - Helpers

    /// `getFirstDataDate`: the earliest of the active investments' first transaction date and
    /// created_at day, or nil when no investment is active. A failed read throws: nil clears the
    /// stored history.
    static func firstDataDate(_ session: BackendSession) throws -> String? {
        try session.row(
            """
            SELECT MIN(first_date) AS "first_data_date::date" FROM (
              SELECT MIN(pt.date) AS first_date FROM portfolio_transactions pt
              JOIN investments i ON i.id = pt.investment_id WHERE i.is_active = 1
              UNION ALL
              SELECT MIN(COALESCE(ts_date(created_at), today())) AS first_date
              FROM investments WHERE is_active = 1
            ) seed
            """)?.optionalText("first_data_date::date")
    }

    /// The three-way UNION of `getRowsForPortfolioMath` (`sellsLastWithinDay: true`) and its
    /// ordering, for the active investments only (`activeInvestmentsOnly`). The walk values the
    /// active investments, so the money put into an archived one must not stay in "invested",
    /// and its asset transfers must not be replayed.
    static func unionRows(
        _ session: BackendSession, from firstDateYmd: String, to todayYmd: String
    ) throws -> [UnionRow] {
        try session.rows(
            """
            SELECT * FROM (
            SELECT pt.id AS "id::bigint", pt.investment_id, pt.type AS type,
                   COALESCE(pt.amount, '0') AS amount,
                   COALESCE(pt.units, '0') AS units,
                   COALESCE(pt.fees, '0') AS fees,
                   COALESCE(pt.taxes, '0') AS taxes,
                   to_char(pt.date, 'YYYY-MM-DD') AS date,
                   to_char(pt.date, 'YYYY-MM-DD') AS day,
                   COALESCE(pt.currency, i.currency, 'EUR') AS currency,
                   pt.fx_rate_to_eur,
                   pt.account_id, NULL AS source_account_id,
                   NULL AS destination_account_id, '0' AS fee_units,
                   pt.source_record_hash, NULL AS adjustment_kind, NULL AS basis_policy,
                   NULL AS "eligible_source_record_hashes::json", pt.income_recognition_role
            FROM portfolio_transactions pt
            JOIN investments i ON i.id = pt.investment_id
            WHERE i.is_active = 1 AND pt.date >= ? AND pt.date <= ?
            UNION ALL
            SELECT at.id, at.investment_id, 'asset_transfer' AS type, '0' AS amount,
                    at.units, '0' AS fees, '0' AS taxes, to_char(at.date,'YYYY-MM-DD') AS date,
                    to_char(at.date,'YYYY-MM-DD') AS day, COALESCE(i.currency,'EUR') AS currency,
                    NULL AS fx_rate_to_eur, NULL AS account_id,
                    at.source_account_id, at.destination_account_id, at.fee_units,
                    at.source_record_hash,NULL,NULL,NULL,'standard'
               FROM portfolio_asset_transfers at JOIN investments i ON i.id=at.investment_id
               WHERE i.is_active = 1 AND at.date >= ? AND at.date <= ?
            UNION ALL
            SELECT aa.id,aa.investment_id,'asset_adjustment','0',aa.units,'0','0',
                   to_char(aa.date,'YYYY-MM-DD'),to_char(aa.date,'YYYY-MM-DD'),COALESCE(i.currency,'EUR'),
                   NULL,aa.account_id,NULL,NULL,'0',aa.source_record_hash,
                   aa.adjustment_kind,aa.basis_policy,aa.eligible_source_record_hashes,'standard'
              FROM portfolio_asset_adjustments aa JOIN investments i ON i.id=aa.investment_id
              WHERE i.is_active = 1 AND aa.date >= ? AND aa.date <= ?
            ) events ORDER BY events.date, CASE WHEN events.type = 'sell' THEN 1 ELSE 0 END, events."id::bigint"
            """,
            [
                .text(firstDateYmd), .text(todayYmd),
                .text(firstDateYmd), .text(todayYmd),
                .text(firstDateYmd), .text(todayYmd),
            ])
            .map { row in
                UnionRow(
                    id: String(try row.int64("id::bigint")),
                    investmentId: Double(try row.optionalInt64("investment_id") ?? 0),
                    type: try row.text("type"),
                    amount: try row.text("amount"),
                    units: try row.text("units"),
                    fees: try row.text("fees"),
                    taxes: try row.text("taxes"),
                    day: try row.text("day"),
                    currency: try row.text("currency"),
                    fxRateToEur: try row.optionalText("fx_rate_to_eur").map(number(text:)),
                    accountId: try row.optionalInt64("account_id").map(Double.init),
                    sourceAccountId: try row.optionalInt64("source_account_id").map(Double.init),
                    destinationAccountId: try row.optionalInt64("destination_account_id")
                        .map(Double.init),
                    feeUnits: try row.text("fee_units"),
                    sourceRecordHash: try row.optionalText("source_record_hash"),
                    adjustmentKind: try row.optionalText("adjustment_kind"),
                    basisPolicy: try row.optionalText("basis_policy"),
                    eligibleSourceRecordHashes: eligibleHashes(
                        try row.optionalText("eligible_source_record_hashes::json")),
                    incomeRecognitionRole: try row.optionalText("income_recognition_role"))
            }
    }

    /// The `eligible_source_record_hashes::json` text as the JSON array it holds: a string
    /// stays, anything else is nil, and a missing or non-array value is empty.
    static func eligibleHashes(_ text: String?) -> [String?] {
        guard let text, !text.isEmpty, case .array(let items)? = WireValue.parse(Data(text.utf8)) else {
            return []
        }
        return items.map { item -> String? in
            if case .string(let value) = item { return value }
            return nil
        }
    }

    /// `createSleeveAccumulator`.
    static func sleeveAccumulator() -> [String: PrecisionDecimal] {
        var sleeves: [String: PrecisionDecimal] = [:]
        for sleeve in self.sleeves { sleeves[sleeve] = .zero }
        return sleeves
    }

    /// `addToSleeve`.
    static func addToSleeve(
        _ accumulator: inout [String: PrecisionDecimal], _ assetClass: String?, _ value: PrecisionDecimal
    ) {
        guard let assetClass, let sleeve = sleeveByAssetClass[assetClass] else { return }
        accumulator[sleeve] = (accumulator[sleeve] ?? .zero).plus(value)
    }

    /// `dayPart`: the text before the 'T'.
    static func dayPart(_ value: String) -> String {
        if let separator = value.firstIndex(of: "T") {
            return String(value[value.startIndex..<separator])
        }
        return value
    }

    /// `latestDayOnOrBefore`: binary search of an ascending day list; nil when every day is
    /// later (or the list is empty).
    static func latestDayOnOrBefore(_ days: [String], _ day: String) -> String? {
        var low = 0
        var high = days.count - 1
        var bestDay: String?
        while low <= high {
            let middle = (low + high) >> 1
            let candidate = days[middle]
            if candidate <= day {
                bestDay = candidate
                low = middle + 1
            } else {
                high = middle - 1
            }
        }
        return bestDay
    }

    /// `roundMoney(value)`: half-even through decimal.js.
    static func round(_ value: PrecisionDecimal, places: Int = 2) -> Double {
        PortfolioSummaryResponse.round(value, places)
    }

    /// `toDecimal(number)`.
    static func decimal(_ value: Double) -> PrecisionDecimal {
        PortfolioSummaryResponse.decimal(value)
    }

    /// `toDecimal(text || 0)`.
    static func decimalFrom(_ text: String) -> PrecisionDecimal {
        PortfolioSummaryResponse.decimal(text)
    }

    /// `Number(text)`: the JavaScript number the text names.
    static func number(text: String?) -> Double {
        guard let text else { return 0 }
        return NumberText.fromString(text)
    }

    /// `nanToZero`.
    static func nanToZero(_ value: Double) -> Double {
        value.isNaN ? 0 : value
    }

    /// `nonZeroOr(value, fallback)`.
    static func nonZeroOr(_ value: Double, _ fallback: Double) -> Double {
        value == 0 || value.isNaN ? fallback : value
    }

    /// `calendarDaysBetween(from, to)` over 'YYYY-MM-DD' days.
    static func calendarDaysBetween(_ from: String, _ to: String) -> Int {
        dayNumber(to) - dayNumber(from)
    }

    /// The days-from-epoch number of a 'YYYY-MM-DD' day (Howard Hinnant's algorithm).
    static func dayNumber(_ ymd: String) -> Int {
        if let day = try? CalendarDays.epochDay(ymd) { return day }
        let parts = ymd.split(separator: "-", omittingEmptySubsequences: false).map {
            Int($0) ?? 0
        }
        let year = parts.count > 0 ? parts[0] : 0
        let month = parts.count > 1 ? parts[1] : 1
        let day = parts.count > 2 ? parts[2] : 1
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    /// The 'YYYY-MM-DD' day of a days-from-epoch number.
    static func civilDay(_ dayNumber: Int) -> String {
        FormulaSemantics.CalendarDay(dayNumber: dayNumber).isoPrefix
    }

    /// A stable sort over the enumerated elements: equal keys keep their input order, as
    /// Array.prototype.sort does.
    static func indexedSort<Element>(
        _ items: [(element: Element, index: Int)],
        by areInIncreasingOrder: (
            (element: Element, index: Int), (element: Element, index: Int)
        ) -> Bool
    ) -> [Element] {
        items.sorted(by: areInIncreasingOrder).map { $0.element }
    }
}

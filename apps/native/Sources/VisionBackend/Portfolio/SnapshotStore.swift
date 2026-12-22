import Foundation
import VisionNativeCore

extension SnapshotBuilder {
    /// `BATCH_SIZE`: rows per upsert statement.
    static let batchSize = 500

    /// `SNAPSHOT_DECIMAL_COLUMNS`: NUMERIC(p, s) of each decimal snapshot column; the day
    /// walk computes plain numbers and each is bound as the text node-postgres sent
    /// (`String(n)`), stored through `vision_numeric`, which rounds half away from zero as
    /// the PostgreSQL assignment cast did (ADR-263).
    static let decimalColumns: [String: (precision: Int, scale: Int)] = [
        "invested": (18, 6),
        "value": (18, 6),
        "stocks_etfs_value": (18, 6),
        "crypto_value": (18, 6),
        "metals_value": (18, 6),
        "cash_value": (18, 6),
        "gain_loss": (18, 6),
        "return_pct": (10, 4),
        "inflation_adjusted_value": (18, 6),
        "stocks_etfs_invested": (18, 6),
        "crypto_invested": (18, 6),
        "metals_invested": (18, 6),
        "value_fx_neutral": (18, 2),
    ]

    /// `computeAndStoreSnapshots`: recompute all daily snapshots and persist them — the
    /// atomic replace (the delete and the batched upserts) in one transaction, so concurrent
    /// readers (e.g. /api/info/net-worth during startup warmup) see either fully-old or
    /// fully-new state. The answer is the computed rows.
    public static func computeAndStoreSnapshots(
        _ targetCurrency: String = "EUR", database: BackendDatabase  // lint:allow raw-currency the target currency the service's parameter names
    ) async throws -> [Row] {
        try await database.run { session in
            let snapshots = try computeDailySnapshots(targetCurrency, session)
            guard !snapshots.isEmpty else { return [] }

            let includeFxNeutral = hasFxNeutralColumn(session)
            var columns = [
                "snapshot_date", "invested", "value", "stocks_etfs_value", "crypto_value",
                "metals_value", "cash_value", "gain_loss", "return_pct", "currency",
                "inflation_adjusted_value", "stocks_etfs_invested", "crypto_invested",
                "metals_invested",
            ]
            if includeFxNeutral { columns.append("value_fx_neutral") }

            /// The statement cells of one row, in `columns` order: `snapshot_date`, then each
            /// decimal column (or plain one when the column is not decimal) and `currency`.
            func cells(_ snap: Row) -> (cells: [String], arguments: [SQLValue]) {
                var cells: [String] = []
                var arguments: [SQLValue] = []
                cells.append("?")
                arguments.append(.text(snap.snapshotDate))
                var numericIndex = 0
                let numeric: [Double] = [
                    snap.invested, snap.value, snap.stocksEtfsValue, snap.cryptoValue,
                    snap.metalsValue, snap.cashValue, snap.gainLoss, snap.returnPct,
                    snap.inflationAdjustedValue, snap.stocksEtfsInvested, snap.cryptoInvested,
                    snap.metalsInvested, snap.valueFxNeutral,
                ]
                for column in columns {
                    guard column != "snapshot_date" else { continue }
                    guard column != "currency" else {
                        // In the column list's own position, not after the decimals.
                        cells.append("?")
                        arguments.append(.text(targetCurrency))
                        continue
                    }
                    let value = numeric[numericIndex]
                    numericIndex += 1
                    if let typmod = decimalColumns[column] {
                        cells.append("vision_numeric(?, \(typmod.precision), \(typmod.scale))")
                    } else {
                        cells.append("?")
                    }
                    arguments.append(.text(SQLArguments.wireText(value)))
                }
                return (cells, arguments)
            }

            try session.transaction {
                _ = try session.write(
                    "DELETE FROM portfolio_performance_snapshots WHERE currency = ?",
                    [.text(targetCurrency)])

                var start = 0
                while start < snapshots.count {
                    let batch = snapshots[start..<min(start + batchSize, snapshots.count)]
                    var rowCells: [String] = []
                    var arguments: [SQLValue] = []
                    for snap in batch {
                        let row = cells(snap)
                        rowCells.append("(\(row.cells.joined(separator: ", ")), NOW())")
                        arguments.append(contentsOf: row.arguments)
                    }
                    let updateSet = columns
                        .filter { $0 != "snapshot_date" && $0 != "currency" }
                        .map { "\($0) = EXCLUDED.\($0)" }
                        + ["computed_at = NOW()"]
                    _ = try session.write(
                        """
                        INSERT INTO portfolio_performance_snapshots \
                        (\(columns.joined(separator: ", ")), computed_at) \
                        VALUES \(rowCells.joined(separator: ", ")) \
                        ON CONFLICT (snapshot_date, currency) DO UPDATE SET \(updateSet.joined(separator: ", "))
                        """,
                        arguments)
                    start += batchSize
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
                // The FX-neutral parallel total, rescaled to the shared cash leg.
                let shared = sumOf(out[i], [\Row.cashValue]) ?? .zero
                let prevShared = sumOf(out[i - 1], [\Row.cashValue]) ?? .zero
                let nextShared = sumOf(out[i + 1], [\Row.cashValue]) ?? .zero
                let prevParallel = out[i - 1].valueFxNeutral
                let nextParallel = out[i + 1].valueFxNeutral
                guard prevParallel.isFinite, nextParallel.isFinite else { continue }
                var ratios: [Double] = []
                for (parallelTotal, mainTotal, rowShared) in [
                    (prevParallel, prev, prevShared),
                    (nextParallel, next, nextShared),
                ] {
                    let exclusive = decimal(mainTotal).minus(rowShared)
                    guard exclusive.gt(.zero) else { continue }
                    let rowRatio =
                        (try? decimal(parallelTotal).minus(rowShared).dividedBy(exclusive))?
                        .toNumber
                    if let rowRatio, rowRatio.isFinite, rowRatio > 0 { ratios.append(rowRatio) }
                }
                // A neighbor holding nothing outside the shared legs carries no ratio; with
                // neither usable the exclusive part is degenerate, and 1 keeps a shared-only
                // total (an all-cash portfolio) exactly on `value`.
                let ratio =
                    ratios.count == 2 ? (ratios[0] * ratios[1]).squareRoot() : (ratios.first ?? 1)
                out[i].valueFxNeutral = PortfolioSummaryResponse.round(
                    reconciled.minus(shared).times(decimal(ratio)).plus(shared))
            }
        }
        return out
    }

    // MARK: - Helpers

    /// `getFirstDataDate`: the earliest of the first transaction date and the active
    /// investments' created_at day, or nil over an empty database.
    static func firstDataDate(_ session: BackendSession) -> String? {
        guard
            let row = try? session.row(
                """
                SELECT MIN(first_date) AS "first_data_date::date" FROM (
                  SELECT MIN(date) AS first_date FROM portfolio_transactions
                  UNION ALL
                  SELECT MIN(COALESCE(ts_date(created_at), today())) AS first_date
                  FROM investments WHERE is_active = 1
                ) seed
                """)
        else { return nil }
        return try? row.text("first_data_date::date")
    }

    /// The three-way UNION of `getRowsForPortfolioMath` (`sellsLastWithinDay: true`), its
    /// filters and its ordering verbatim.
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
            WHERE pt.date >= ? AND pt.date <= ?
            UNION ALL
            SELECT at.id, at.investment_id, 'asset_transfer' AS type, '0' AS amount,
                    at.units, '0' AS fees, '0' AS taxes, to_char(at.date,'YYYY-MM-DD') AS date,
                    to_char(at.date,'YYYY-MM-DD') AS day, COALESCE(i.currency,'EUR') AS currency,
                    NULL AS fx_rate_to_eur, NULL AS account_id,
                    at.source_account_id, at.destination_account_id, at.fee_units,
                    at.source_record_hash,NULL,NULL,NULL,'standard'
               FROM portfolio_asset_transfers at JOIN investments i ON i.id=at.investment_id
               WHERE at.date >= ? AND at.date <= ?
            UNION ALL
            SELECT aa.id,aa.investment_id,'asset_adjustment','0',aa.units,'0','0',
                   to_char(aa.date,'YYYY-MM-DD'),to_char(aa.date,'YYYY-MM-DD'),COALESCE(i.currency,'EUR'),
                   NULL,aa.account_id,NULL,NULL,'0',aa.source_record_hash,
                   aa.adjustment_kind,aa.basis_policy,aa.eligible_source_record_hashes,'standard'
              FROM portfolio_asset_adjustments aa JOIN investments i ON i.id=aa.investment_id
              WHERE aa.date >= ? AND aa.date <= ?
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

    /// `closePrincipalSegment`: a principal change from `day` on accrues at the new principal.
    static func closePrincipalSegment(
        _ state: inout [Double: NonUnitState], _ investmentId: Double, _ current: NonUnitState,
        _ day: String
    ) {
        guard let segmentStart = current.segmentStart, day > segmentStart else { return }
        let principal = current.runningInvested.gt(.zero) ? current.runningInvested : .zero
        state[investmentId]?.closedPrincipalDays = current.closedPrincipalDays.plus(
            principal.times(decimal(Double(calendarDaysBetween(segmentStart, day)))))
        state[investmentId]?.segmentStart = day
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
        let z = dayNumber + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let year = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let dayOfMonth = doy - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        return String(format: "%04d-%02d-%02d", month <= 2 ? year + 1 : year, month, dayOfMonth)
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

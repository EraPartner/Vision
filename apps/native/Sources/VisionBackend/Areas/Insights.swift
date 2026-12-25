import Foundation
import Synchronization
import VisionNativeCore

/// The insights digest of `routes/info/statistics.ts` and its three services:
/// `insightsDigestService.ts` (the aggregate over the detectors plus the count state),
/// `subscriptionCreepService.ts` (the pure diff/filter over the recurring-pattern
/// detector), `categoryOutlierService.ts` (the month-windowed MAD detector) and
/// `cashForecastInsightService.ts` (the month-end distillation of the Monte-Carlo
/// forecast, `CashflowForecast`).
///
/// The detectors' short-TTL in-process caches port as the response caches of ADR-273: a
/// corpus replay freezes the clock, so the entries never expire there and the corpus keeps
/// its writes ahead of the first digest call, so a fresh recompute answers the same. The
/// count endpoint's background refresh does port (below), because its state machine is
/// observable through the response.
enum InsightsArea {
    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase, caches: BackendResponseCaches? = nil
    ) {
        backend.serve(OpenAPIOperations.GetInsightsDigest.self) { request in
            try await database.run { session in
                // The route's intentional graceful degradation: any failure answers the
                // empty digest, so the Statistics screen stays usable.
                do { return try InsightsArea.digest(session, caches: caches) }
                catch {
                    // The route's `logger.error("Error building insights digest; ...")`.
                    DiagnosticLog.shared.failure("insights digest", error)
                    return InsightsArea.emptyDigest
                }
            }
        }
        backend.serve(OpenAPIOperations.GetInsightsCount.self) { request in
            let result = try await database.run { session in try InsightsArea.count(session) }
            InsightsCountRefresh.ensure(result, database: database, caches: caches)
            return result
        }
        backend.serve(OpenAPIOperations.DismissInsight.self) { request in
            let body = try InsightsArea.dismissalInput(try RequestBody.parseWire(request.body))
            return try await database.run { session in
                try InsightsArea.dismiss(session, body: body, caches: caches)
            }
        }
    }

    // MARK: - The digest

    /// The route's degraded answer: the empty digest.
    static let emptyDigest = Answer(
        value: StatisticsDigest(
            subscriptionCreep: .init(new: [], priceChanges: []), categoryOutliers: [], cashForecast: nil),
        data: try digestJSON(SubscriptionCreep(), outliers: [], cashForecast: nil))

    private static func digestJSON(
        _ creep: SubscriptionCreep, outliers: [OutlierFinding], cashForecast: OpenAPI.CashForecastInsight?
    ) throws -> JSONValue {
        .object([
            "subscriptionCreep": .object([
                "new": .array(creep.new.map(\.json)), "priceChanges": .array(creep.priceChanges.map(\.json)),
            ]),
            "categoryOutliers": .array(outliers.map { outlierJson($0).envelopeValue }),
            "cashForecast": try cashForecast.map { try JSONValue.wire($0) } ?? .null,
        ])
    }

    /// `getInsightsDigest`: the three detectors over the shared dismissal list, with the
    /// digest's count saved to the state row. `isShown` is false for a caller that shows no page
    /// (the badge count, the AI tool): it never moves the forecast's baseline, so an alert is
    /// still there when the user opens Statistics (A10-4).
    static func digest(
        _ session: BackendSession, caches: BackendResponseCaches? = nil, isShown: Bool = true
    ) throws -> Answer<StatisticsDigest> {
        let state = try countState(session)
        let version = state.map { (try? $0.int64("dirty_version")) ?? 0 } ?? 0
        let dismissals = try listDismissals(session)
        let subscriptionRecords = subscriptionDismissRecords(session, dismissals)
        let outlierRecords = outlierDismissRecords(dismissals)

        let creep = try detectSubscriptionCreep(session, records: subscriptionRecords, caches: caches)
        let outliers = try detectCategoryOutliers(session, records: outlierRecords, caches: caches)
        let cashForecast = try cashForecastInsight(session, isShown: isShown)

        // `countDigest`: the two creep lists, the outliers, and an alert forecast.
        let isAlert = cashForecast?.prominence == .alert
        let digestCount = creep.new.count + creep.priceChanges.count + outliers.count + (isAlert ? 1 : 0)
        try saveCountIfVersion(session, count: digestCount, version: version)
        return Answer(
            value: StatisticsDigest(
                subscriptionCreep: .init(
                    new: try creep.new.map { try $0.screenValue() },
                    priceChanges: try creep.priceChanges.map { try $0.screenValue() }),
                categoryOutliers: try outliers.map(outlierScreenValue), cashForecast: cashForecast),
            data: try digestJSON(creep, outliers: outliers, cashForecast: cashForecast))
    }

    /// The dismissal body's discriminated-union `kind` values.
    static let SubscriptionNewKind = "subscription_new"

    /// See `SubscriptionNewKind`.
    static let SubscriptionPriceChangeKind = "subscription_price_change"

    /// See `SubscriptionNewKind`.
    static let CategoryOutlierKind = "category_outlier"

    /// The two subscription dismissal kinds.
    static let SubscriptionKinds: Set<String> = [SubscriptionNewKind, SubscriptionPriceChangeKind]

    /// Every dismissal kind the body accepts.
    static let DismissalKinds: Set<String> = [
        SubscriptionNewKind, SubscriptionPriceChangeKind, CategoryOutlierKind,
    ]

    /// `mapDismissals`'s subscription records: `{recipientId, findingType}` and the calendar day
    /// of the dismissal.
    static func subscriptionDismissRecords(
        _ session: BackendSession, _ rows: [SQLRow]
    ) -> [(recipient: Int64, isNew: Bool, day: String)] {
        rows.compactMap { (row) -> (recipient: Int64, isNew: Bool, day: String)? in
            guard let kind = try? row.text("kind"),
                SubscriptionKinds.contains(kind),
                let recipient = try? row.optionalInt64("recipient_id")
            else { return nil }
            let day = (try? row.instant("dismissed_at")).map { dismissedAt in
                let instant = SQLTimestamps.Instant(ms: Int64(epochMilliseconds(dismissedAt.date)))
                return SQLTimestamps.formatDate(session.time.localDate(of: instant))
            }
            return (recipient, kind == SubscriptionNewKind, day ?? session.today())
        }
    }

    /// `mapDismissals`'s outlier records.
    static func outlierDismissRecords(_ rows: [SQLRow]) -> [(category: Int64, monthKey: String, dismissedMs: Double, deviation: Double)] {
        rows.compactMap { row in
            guard let kind = try? row.text("kind"), kind == CategoryOutlierKind,
                let category = try? row.optionalInt64("category_id"),
                let monthKey = try? row.optionalText("month_key"),
                let dismissedAt = try? row.text("dismissed_at"),
                let instant = Instant(dismissedAt),
                let deviation = try? row.optionalDouble("deviation_at_dismiss")
            else { return nil }
            return (category, monthKey, Double(epochMilliseconds(instant.date)), deviation)
        }
    }

    // MARK: - Subscription creep

    /// A payee the detector found no plan or dismissal for.
    struct NewSubscription: Sendable {
        let pattern: InfoArea.RecurringPattern

        func screenValue() throws -> StatisticsDigest.NewSubscription {
            .init(
                recipientId: pattern.recipientId, recipientName: pattern.recipientName,
                latestAmount: try ScreenValue.decimal(pattern.latestAmount),
                currency: try ScreenValue.currency(pattern.currency), detectedPattern: pattern.detectedPattern,
                predictedNext: pattern.predictedNext)
        }

        var json: JSONValue {
            .object([
                "recipientId": .int(pattern.recipientId.rawValue),
                "recipientName": .string(pattern.recipientName),
                "findingType": .string("new"),
                "latestAmount": InfoArea.number(pattern.latestAmount),
                "currency": .string(pattern.currency),
                "detectedPattern": .string(pattern.detectedPattern),
                "intervalDays": .int(pattern.intervalDays),
                "predictedNext": .string(pattern.predictedNext),
                "confidence": .int(pattern.confidence),
            ])
        }
    }

    /// A payee whose latest amount differs from the ones before.
    struct SubscriptionPriceChange: Sendable {
        let pattern: InfoArea.RecurringPattern
        let change: InfoArea.AmountChange

        func screenValue() throws -> StatisticsDigest.PriceChange {
            .init(
                recipientId: pattern.recipientId, recipientName: pattern.recipientName,
                previousAmount: try ScreenValue.decimal(change.previousAmount),
                newAmount: try ScreenValue.decimal(change.newAmount),
                percentChange: try ScreenValue.decimal(change.percentChange),
                direction: change.increased ? "increased" : "decreased",
                currency: try ScreenValue.currency(pattern.currency))
        }

        var json: JSONValue {
            .object([
                "recipientId": .int(pattern.recipientId.rawValue),
                "recipientName": .string(pattern.recipientName),
                "findingType": .string("priceChange"),
                "previousAmount": InfoArea.number(change.previousAmount),
                "newAmount": InfoArea.number(change.newAmount),
                "percentChange": InfoArea.number(change.percentChange),
                "direction": .string(change.increased ? "increased" : "decreased"),
                "currency": .string(pattern.currency),
                "confidence": .int(pattern.confidence),
            ])
        }
    }

    /// `buildSubscriptionCreep`'s answer.
    struct SubscriptionCreep: Sendable {
        var new: [NewSubscription] = []
        var priceChanges: [SubscriptionPriceChange] = []
    }

    /// `buildSubscriptionCreep`: the expense patterns that are not dismissed, their
    /// latest amount change, each list capped to five by confidence descending. A dismissed price
    /// change hides the changes up to its own day, never a later one (A10-5).
    static func buildSubscriptionCreep(
        _ patterns: [InfoArea.RecurringPattern], records: [(recipient: Int64, isNew: Bool, day: String)]
    ) -> SubscriptionCreep {
        var dismissedNew = Set<Int64>()
        var dismissedChange: [Int64: String] = [:]
        for record in records {
            if record.isNew { dismissedNew.insert(record.recipient) } else { dismissedChange[record.recipient] = record.day }
        }
        let expenses = patterns.enumerated()
            .filter { !$0.element.income }
            .sorted {
                $0.element.confidence != $1.element.confidence
                    ? $0.element.confidence > $1.element.confidence : $0.offset < $1.offset
            }
            .map(\.element)
        return SubscriptionCreep(
            new: expenses.lazy.filter { !dismissedNew.contains(Int64($0.recipientId.rawValue)) }
                .prefix(5).map(NewSubscription.init),
            // The LAST element of `amountChanges` is the most recent change.
            priceChanges: expenses.lazy.compactMap { pattern in
                guard let change = pattern.amountChanges.last,
                    dismissedChange[Int64(pattern.recipientId.rawValue)].map({ $0 < change.date.prefix(10) }) ?? true
                else { return nil }
                return SubscriptionPriceChange(pattern: pattern, change: change)
            }
            .prefix(5).map { $0 })
    }

    /// `detectSubscriptionCreep`: the recurring-pattern detector with the creep
    /// diff/filter on top.
    static func detectSubscriptionCreep(
        _ session: BackendSession, records: [(recipient: Int64, isNew: Bool, day: String)], caches: BackendResponseCaches? = nil
    ) throws -> SubscriptionCreep {
        let patterns = try InfoArea.detectRecurringPatterns(session, caches: caches)
        return buildSubscriptionCreep(patterns, records: records)
    }

    // MARK: - Category outliers

    /// One raw expense row of the detector's query.
    struct OutlierExpenseRow: Sendable {
        let date: String
        let amount: PrecisionDecimal
        let categoryId: Int  // lint:allow raw-id the expense row's category id the TypeScript passes as a number
        let categoryName: String?
    }

    /// One finding of `computeOutliers`.
    struct OutlierFinding: Sendable {
        let categoryId: Int  // lint:allow raw-id the finding's category id the TypeScript passes as a number
        let categoryName: String
        let monthKey: String
        let comparisonEndDay: Int
        let currentAmount: PrecisionDecimal
        let baselineMedian: Double
        let deviation: Double
        /// The currency of both amounts; `computeOutliers` leaves it to the caller that converted.
        var currency = "EUR"
    }

    static func outlierScreenValue(_ finding: OutlierFinding) throws -> StatisticsDigest.Outlier {
        .init(
            categoryId: CategoryID(rawValue: finding.categoryId), categoryName: finding.categoryName,
            monthKey: finding.monthKey, comparisonEndDay: finding.comparisonEndDay,
            currentAmount: try ScreenValue.decimal(roundMoney(finding.currentAmount.toNumber)),
            baselineMedian: try ScreenValue.decimal(roundMoney(finding.baselineMedian)),
            currency: try ScreenValue.currency(finding.currency),
            deviation: try ScreenValue.decimal(roundMoney(finding.deviation)), direction: "increased")
    }

    static func outlierJson(_ finding: OutlierFinding) -> WireValue {
        .object(WireObject([
            ("categoryId", WireValue.number(Double(finding.categoryId))),
            ("categoryName", .string(finding.categoryName)),
            ("monthKey", .string(finding.monthKey)),
            ("comparisonEndDay", WireValue.number(Double(finding.comparisonEndDay))),
            ("currentAmount", ForecastJSON.number(roundMoney(finding.currentAmount.toNumber))),
            ("baselineMedian", ForecastJSON.number(roundMoney(finding.baselineMedian))),
            ("currency", .string(finding.currency)),
            ("deviation", ForecastJSON.number(roundMoney(finding.deviation))),
            ("direction", .string("increased")),
        ]))
    }

    /// `toCalendarParts` over the `YYYY-MM-DD` prefix of the stored date.
    static func calendarParts(_ value: String) -> (year: Int, month: Int, day: Int)? {
        let parts = value.prefix(10).split(separator: "-")
        guard parts.count == 3,
            let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
        else { return nil }
        return (year, month, day)
    }

    /// `priorMonthKeys`: the `count` months before the given one, most recent first.
    static func priorMonthKeys(year: Int, month: Int, count: Int) -> [String] {
        var keys: [String] = []
        var y = year
        var m = month
        for _ in 0..<count {
            m -= 1
            if m == 0 { m = 12; y -= 1 }
            keys.append(String(format: "%04d-%02d", y, m))
        }
        return keys
    }

    /// `computeOutliers`: bucket by category and month with the like-for-like day-1..N
    /// window, flag the overspend outliers via the modified z-score. `today` decides the
    /// window size N and the current month; `oneEuro` is one euro in the currency of the rows,
    /// which the thresholds in euros follow.
    static func computeOutliers(
        _ rows: [OutlierExpenseRow], today: String,
        outlierZThreshold: Double = 3.5, flatBaselineOverspendFloorEur: Double = 50, oneEuro: Double = 1
    ) -> [OutlierFinding] {
        guard let parts = calendarParts(today) else { return [] }
        let windowDay = parts.day
        let currentKey = String(format: "%04d-%02d", parts.year, parts.month)
        let priorKeys = priorMonthKeys(year: parts.year, month: parts.month, count: 6)
        var considered = Set(priorKeys)
        considered.insert(currentKey)

        struct Group {
            var categoryName: String
            var months: [(key: String, spend: PrecisionDecimal)] = []
        }
        var byCategory: [Int: Group] = [:]
        var categoryOrder: [Int] = []
        for row in rows {
            guard let rowParts = calendarParts(row.date), rowParts.day <= windowDay else { continue }
            let key = String(format: "%04d-%02d", rowParts.year, rowParts.month)
            guard considered.contains(key) else { continue }
            if byCategory[row.categoryId] == nil {
                byCategory[row.categoryId] = Group(categoryName: row.categoryName ?? "Unknown")
                categoryOrder.append(row.categoryId)
            }
            let spend = row.amount.lt(.zero) ? PrecisionDecimal.zero.minus(row.amount) : row.amount
            if var group = byCategory[row.categoryId] {
                if let index = group.months.firstIndex(where: { $0.key == key }) {
                    group.months[index].spend = group.months[index].spend.plus(spend)
                } else {
                    group.months.append((key, spend))
                }
                byCategory[row.categoryId] = group
            }
        }

        let modifiedZScale = 0.6745
        var findings: [OutlierFinding] = []
        for categoryId in categoryOrder {
            guard let group = byCategory[categoryId] else { continue }
            func monthSpend(_ key: String) -> PrecisionDecimal? {
                group.months.first { $0.key == key }?.spend
            }
            // The baseline sample: populated prior months only.
            let priorWindowValues = priorKeys.compactMap { monthSpend($0)?.toNumber }
            if priorWindowValues.count < 4 { continue }
            guard let currentSpend = monthSpend(currentKey) else { continue }
            let currentValue = currentSpend.toNumber
            guard let baselineMedian = RobustStatistics.median(priorWindowValues),
                let mad = RobustStatistics.median(priorWindowValues.map { abs($0 - baselineMedian) })
            else { continue }

            let diff = currentValue - baselineMedian
            guard diff > 0 else { continue }

            var deviation: Double
            if mad <= oneEuro {
                // Degenerate (near-flat) baseline: an absolute overspend floor takes over.
                guard diff > flatBaselineOverspendFloorEur * oneEuro else { continue }
                deviation = (modifiedZScale * diff) / oneEuro
            } else {
                deviation = (modifiedZScale * diff) / mad
                guard deviation > outlierZThreshold else { continue }
            }
            findings.append(OutlierFinding(
                categoryId: categoryId, categoryName: group.categoryName, monthKey: currentKey,
                comparisonEndDay: windowDay, currentAmount: currentSpend,
                baselineMedian: baselineMedian, deviation: deviation))
        }
        // Sort by deviation descending, stable for ties.
        return findings.enumerated()
            .sorted { $0.element.deviation != $1.element.deviation
                ? $0.element.deviation > $1.element.deviation
                : $0.offset < $1.offset }
            .map(\.element)
    }

    /// `filterDismissedFindings`: a fresh (14 days) dismissal suppresses its finding
    /// unless the deviation has visibly worsened; the latest dismissal per key wins.
    static func filterDismissedFindings(
        _ findings: [OutlierFinding],
        records: [(category: Int64, monthKey: String, dismissedMs: Double, deviation: Double)],
        nowMs: Double
    ) -> [OutlierFinding] {
        guard !findings.isEmpty else { return [] }
        if records.isEmpty { return findings }
        var latestByKey: [String: (dismissedMs: Double, deviation: Double)] = [:]
        for record in records {
            let key = "\(record.category):\(record.monthKey)"
            if let prev = latestByKey[key], record.dismissedMs <= prev.dismissedMs { continue }
            latestByKey[key] = (record.dismissedMs, record.deviation)
        }
        return findings.filter { finding in
            guard let record = latestByKey["\(finding.categoryId):\(finding.monthKey)"] else { return true }
            if nowMs - record.dismissedMs > 14 * 24 * 60 * 60 * 1000 { return true }
            if finding.deviation.isFinite, finding.deviation >= record.deviation + 0.5 { return true }
            return false
        }
    }

    /// `getRawFindings`'s query, bounded to the last seven months of expenses: the rows, category
    /// and display currency of the Statistics category table (A10-2, A10-3).
    static func rawOutlierFindings(_ session: BackendSession, caches: BackendResponseCaches? = nil) throws -> [OutlierFinding] {
        let display = try AiToolSupport.displayCurrency(nil, session)
        let includeTransfers = try settingIncludeTransfers(session)
        let build = { try rawOutlierFindingsUncached(session, target: display, includeTransfers: includeTransfers) }
        guard let caches else { return try build() }
        return try caches.outlierFindings.resolve(
            key: "findings:\(display):\(includeTransfers)", ttlMs: 180_000, nowMs: session.currentInstant().ms,
            stamp: session.connectionStamp(), build)
    }

    private static func rawOutlierFindingsUncached(
        _ session: BackendSession, target: String, includeTransfers: Bool
    ) throws -> [OutlierFinding] {
        let rows = try session.rows(
            """
            SELECT t.date, t.currency, dec_sum(t.amount) AS amount, c.id AS category_id, c.path_name AS category_name
            FROM transactions t
            LEFT JOIN recipients r ON t.recipient_id = r.id
            LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
            JOIN categories c ON c.id = COALESCE(t.category_id, r.default_category_id, pr.default_category_id)
            WHERE t.is_active = 1 AND dec_sign(t.amount) < 0
              \(includeTransfers ? "" : "AND t.is_transfer = 0")
              AND t.date >= add_months(today(), -7)
            GROUP BY c.id, c.path_name, t.date, t.currency
            ORDER BY c.id, t.date
            """)
        let converter = try AggregationsArea.RateConverter(
            session, target: target, currencies: try rows.map { try $0.text("currency") })
        // A row without a stored rate is left out, as in the category table.
        let expense: [OutlierExpenseRow] = try rows.compactMap { row in
            let date = String(try row.text("date").prefix(10))
            let amount = try PrecisionDecimal.from(try row.text("amount")).toNumber
            guard let converted = converter.convert(amount, from: try row.text("currency"), on: date) else { return nil }
            return OutlierExpenseRow(
                date: date, amount: try PrecisionDecimal(converted),
                categoryId: try row.integerId("category_id"), categoryName: try row.optionalText("category_name"))
        }
        let today = session.today()
        return computeOutliers(expense, today: today, oneEuro: converter.convert(1, from: "EUR", on: today) ?? 1)
            .map { finding in
                var finding = finding
                finding.currency = converter.target
                return finding
            }
    }

    /// `detectCategoryOutliers`.
    static func detectCategoryOutliers(
        _ session: BackendSession, records: [(category: Int64, monthKey: String, dismissedMs: Double, deviation: Double)],
        caches: BackendResponseCaches? = nil
    ) throws -> [OutlierFinding] {
        let raw = try rawOutlierFindings(session, caches: caches)
        return filterDismissedFindings(raw, records: records, nowMs: CashflowForecast.nowMs(session))
    }

    // MARK: - The cash forecast insight

    /// `buildCashForecastInsight`'s answer, as the digest's `cashForecast` slice.
    static func buildCashForecastInsight(
        _ payload: WireObject, previousMonthEndNetCashflow: Double?
    ) throws -> OpenAPI.CashForecastInsight? {
        guard case .array(let methods)? = payload["methods"] else { return nil }
        // `pickPrimaryMethod`: the first Monte Carlo method with bands, else the ensemble,
        // else the first error-free method.
        let usable = methods.filter { ($0.objectValue?["error"] ?? .null) == .null }
        guard let method = usable.first(where: { method in
            let id = method.objectValue?["id"]?.stringValue ?? ""
            return McMethodIds.contains(id) && (method.objectValue?["bands"] ?? .null) != .null
        }) ?? usable.first(where: { ($0.objectValue?["id"]?.stringValue ?? "") == EnsembleMethodId })
            ?? usable.first,
            let methodObject = method.objectValue
        else { return nil }

        guard case .array(let cumulative)? = methodObject["cumulative"], let monthEnd = cumulative.last,
            let monthEndObject = monthEnd.objectValue
        else { return nil }
        let monthEndNetCashflow = monthEndObject["value"]?.wireNumber ?? 0
        let currentDay = payload["current_day"]?.wireNumber ?? 0
        let hasFuture = cumulative.count > Int(currentDay)

        var low: Double? = nil
        var high: Double? = nil
        if (methodObject["cumulative_bands"] ?? .null) != .null, !hasFuture {
            low = monthEndNetCashflow
            high = monthEndNetCashflow
        } else if case .object(let bands)? = methodObject["cumulative_bands"] {
            low = bandLast(bands["p10"])
            high = bandLast(bands["p90"])
        }

        let movedSignificantly = previousMonthEndNetCashflow.map { previous in
            abs(monthEndNetCashflow - previous) >= max(100, 0.15 * abs(previous))
        } ?? false

        return OpenAPI.CashForecastInsight(
            month: payload["month"]?.stringValue ?? "",
            currency: try ScreenValue.currency(payload["currency"]?.stringValue ?? ""),
            monthEndNetCashflow: try ScreenValue.decimal(roundMoney(monthEndNetCashflow)),
            monthEndNetCashflowLow: try ScreenValue.decimal(ifPresent: low.map(roundMoney)),
            monthEndNetCashflowHigh: try ScreenValue.decimal(ifPresent: high.map(roundMoney)),
            movedSignificantly: movedSignificantly, prominence: movedSignificantly ? .alert : .standing,
            methodId: methodObject["id"]?.stringValue ?? "")
    }

    /// The last point of one cumulative band, `p10?.at(-1)?.value`.
    static func bandLast(_ band: WireValue?) -> Double? {
        band?.arrayValue?.last?.objectValue?["value"]?.wireNumber
    }

    /// `roundMoney(value)` of `lib/money.ts`: the nearest double at two places.
    static func roundMoney(_ value: Double) -> Double {
        (try? DecimalMoney.roundMoney(PrecisionDecimal(value))) ?? value
    }

    /// The Monte Carlo method ids (`MC_METHOD_IDS`).
    static let McMethodIds: Set<String> = ["monte_carlo_parametric", "monte_carlo_block_bootstrap"]

    /// `ENSEMBLE_METHOD_ID`.
    static let EnsembleMethodId = "ensemble_imse"

    /// `getCashForecastInsight`: the forecast, its month-end distillation and the stored
    /// projection as the comparison. That baseline moves to the new projection only when the
    /// page shows the finding and the baseline is a day old (`isShown`, see `digest`), or when
    /// the month has none yet.
    static func cashForecastInsight(_ session: BackendSession, isShown: Bool = true) throws -> OpenAPI.CashForecastInsight? {
        let includeTransfers = try settingIncludeTransfers(session)
        let payload = try CashflowForecast.compute(session, includeTransfers: includeTransfers)
        guard let initial = try buildCashForecastInsight(payload, previousMonthEndNetCashflow: nil) else { return nil }
        let month = initial.month
        let currency = initial.currency.rawValue
        let methodId = initial.methodId
        let previous = try getProjection(session, month: month, currency: currency, methodId: methodId)
        guard let finding = try buildCashForecastInsight(payload, previousMonthEndNetCashflow: previous?.value)
        else { return nil }
        if previous == nil || (isShown && previous?.isDayOld == true) {
            try saveProjection(
                session, month: month, currency: currency, methodId: methodId,
                value: NumberText.fromString(finding.monthEndNetCashflow.description))
        }
        return finding
    }

    /// `infoRepository.getIncludeTransfers`.
    static func settingIncludeTransfers(_ session: BackendSession) throws -> Bool {
        let value = try SettingsArea.get(session, key: "includeTransfers")
        guard case .bool(let flag)? = value.objectValue?["value"] else { return false }
        return flag
    }

    /// `insightCashProjectionRepository.getProjection`, with whether it was stored a day ago or
    /// longer.
    static func getProjection(
        _ session: BackendSession, month: String, currency: String, methodId: String  // lint:allow raw-id the forecast method's id text, not a database id
    ) throws -> (value: Double, isDayOld: Bool)? {
        guard let row = try session.row(
            """
            SELECT month_end_net_cashflow, observed_at <= sub_interval(now(), '1 day') AS day_old
              FROM insight_cash_projections
             WHERE month_start = ts_date(?) AND currency = ? AND method_id = ?
            """,
            [.text("\(month)-01"), .text(currency), .text(methodId)])
        else { return nil }
        // The column is canonical decimal text; `Number(value)`.
        return (NumberText.fromString(try row.text("month_end_net_cashflow")), try row.bool("day_old"))
    }

    /// `saveProjection`: the upsert plus the two-month retention prune in one transaction.
    static func saveProjection(
        _ session: BackendSession, month: String, currency: String, methodId: String, value: Double  // lint:allow raw-id the forecast method's id text, not a database id
    ) throws {
        try session.transaction {
            _ = try session.write(
                """
                INSERT INTO insight_cash_projections (month_start, currency, method_id, month_end_net_cashflow, observed_at)
                VALUES (ts_date(?), ?, ?, vision_numeric(?, 20, 4), now())
                ON CONFLICT (month_start, currency, method_id) DO UPDATE SET
                  month_end_net_cashflow = excluded.month_end_net_cashflow, observed_at = now()
                """,
                [.text("\(month)-01"), .text(currency), .text(methodId),
                 .text(SQLArguments.wireText(value))])
            _ = try session.write(
                """
                DELETE FROM insight_cash_projections
                 WHERE month_start < add_months(date_trunc('month', today()), -2)
                   AND NOT (month_start = ts_date(?) AND currency = ? AND method_id = ?)
                """,
                [.text("\(month)-01"), .text(currency), .text(methodId)])
        }
    }

    // MARK: - The dismissals

    /// `listDismissals`, in id order.
    static func listDismissals(_ session: BackendSession) throws -> [SQLRow] {
        try session.rows(
            """
            SELECT kind, recipient_id, category_id, to_char(month_start, 'YYYY-MM') AS month_key,
                   dismissed_at, deviation_at_dismiss
              FROM insight_dismissals ORDER BY id
            """)
    }

    /// `recipientExists`.
    static func recipientExists(_ session: BackendSession, recipient: Int) throws -> Bool {
        let row = try session.row(
            "SELECT EXISTS (SELECT 1 FROM recipients WHERE id = ?) AS \"exists::bool\"",
            [.integer(Int64(recipient))])
        guard let row else { return false }
        return try row.bool("exists::bool")
    }

    /// `dismissInsight`: the route (`PUT /insight-dismissals`).
    static func dismiss(
        _ session: BackendSession, body: OpenAPI.InsightDismissalRequest, caches: BackendResponseCaches? = nil
    ) throws -> HandlerResult {
        switch body {
        case .subscriptionNewOrSubscriptionPriceChange(let variant):
            let kind = variant.kind.rawValue
            let recipient = variant.recipientId.rawValue
            guard try recipientExists(session, recipient: recipient) else {
                throw BackendHTTPError.notFound("Recipient is no longer available")
            }
            let row = try upsertSubscription(session, kind: kind, recipient: recipient)
            return HandlerResult(data: row)
        case .categoryOutlier(let variant):
            let categoryId = variant.categoryId.rawValue
            let monthKey = variant.monthKey
            let findings = try detectCategoryOutliers(session, records: [], caches: caches)
            guard let finding = findings.first(where: { $0.categoryId == categoryId && $0.monthKey == monthKey })
            else {
                throw BackendHTTPError.notFound("Category outlier is no longer active")
            }
            let row = try upsertOutlier(session, categoryId: categoryId, monthKey: monthKey, deviation: finding.deviation)
            return HandlerResult(data: row)
        case .unknown:
            throw BackendHTTPError.validation(
                "Invalid discriminator value. Expected 'subscription_new' | "
                    + "'subscription_price_change' | 'category_outlier'")
        }
    }

    /// The parsed dismissal body as the generated union (`InsightDismissalRequest`), the
    /// zod checks kept so the 400s stay byte-identical.
    static func dismissalInput(_ body: WireValue?) throws -> OpenAPI.InsightDismissalRequest {
        guard case .object(let object)? = body else {
            throw BackendHTTPError.validation(
                "Invalid input: expected object, received \((body ?? .null).validationTypeName)")
        }
        let kind = object["kind"]?.stringValue
        guard let kind, DismissalKinds.contains(kind) else {
            throw BackendHTTPError.validation(
                "Invalid discriminator value. Expected 'subscription_new' | "
                    + "'subscription_price_change' | 'category_outlier'")
        }
        func strictKeys(_ allowed: [String]) throws {
            let unknown = object.keys.filter { !allowed.contains($0) }
            guard unknown.isEmpty else {
                let quoted = unknown.map { "\"\($0)\"" }.joined(separator: ", ")
                throw BackendHTTPError.validation(
                    unknown.count == 1 ? "Unrecognized key: \(quoted)" : "Unrecognized keys: \(quoted)")
            }
        }
        func positiveInt(_ key: String) throws -> Int {
            guard case .number(let value)? = object[key] else {
                throw BackendHTTPError.validation(
                    "Invalid input: expected number, received \(object[key]?.validationTypeName ?? "undefined")")
            }
            guard value.rounded(.towardZero) == value else {
                throw BackendHTTPError.validation("Invalid input: expected int, received number")
            }
            guard value > 0 else {
                throw BackendHTTPError.validation("Too small: expected number to be >0")
            }
            // zod's `int()` stops at 2^53 - 1; `Int(1e20)` would trap (Astra report 6 #44).
            guard value <= 9_007_199_254_740_991 else {
                throw BackendHTTPError.validation("Too big: expected int to be <=9007199254740991")
            }
            return Int(value)
        }
        if SubscriptionKinds.contains(kind) {
            let recipient = try positiveInt("recipient_id")
            try strictKeys(["kind", "recipient_id"])
            return .subscriptionNewOrSubscriptionPriceChange(
                OpenAPI.InsightDismissalRequest.SubscriptionNewOrSubscriptionPriceChangeVariant(
                    kind: .init(rawValue: kind), recipientId: RecipientID(rawValue: recipient)))
        } else {
            let category = try positiveInt("category_id")
            guard let monthKey = object["month_key"]?.stringValue else {
                throw BackendHTTPError.validation(
                    "Invalid input: expected string, received \(object["month_key"]?.validationTypeName ?? "undefined")")
            }
            let parts = monthKey.split(separator: "-", omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].count == 4, parts[1].count == 2,
                parts[0].allSatisfy({ $0.isASCII && $0.isNumber }),
                parts[1].allSatisfy({ $0.isASCII && $0.isNumber }),
                let month = Int(parts[1]), (1...12).contains(month)
            else {
                throw BackendHTTPError.validation(
                    "Invalid string: must match pattern /^\\d{4}-(0[1-9]|1[0-2])$/")
            }
            try strictKeys(["kind", "category_id", "month_key"])
            return .categoryOutlier(
                OpenAPI.InsightDismissalRequest.CategoryOutlierVariant(
                    kind: .categoryOutlier, categoryId: CategoryID(rawValue: category), monthKey: monthKey))
        }
    }

    /// `upsertSubscription`'s answer row. A price change dismissed again hides the changes up to
    /// this day; "not a new subscription" keeps its first day.
    static func upsertSubscription(_ session: BackendSession, kind: String, recipient: Int) throws -> JSONValue {
        let rows = try session.rows(
            """
            INSERT INTO insight_dismissals (kind, recipient_id)
            VALUES (?, ?)
            ON CONFLICT (kind, recipient_id) WHERE kind IN ('subscription_new', 'subscription_price_change')
            DO UPDATE SET dismissed_at = CASE WHEN excluded.kind = 'subscription_price_change'
              THEN now() ELSE insight_dismissals.dismissed_at END
            RETURNING id, kind, recipient_id, dismissed_at
            """,
            [.text(kind), .integer(Int64(recipient))])
        return try dismissalJson(rows.first, recipient: true)
    }

    /// `upsertOutlier`'s answer row.
    static func upsertOutlier(
        _ session: BackendSession, categoryId: Int, monthKey: String, deviation: Double  // lint:allow raw-id the category id the route validated, not a raw API type
    ) throws -> JSONValue {
        let rows = try session.rows(
            """
            INSERT INTO insight_dismissals (kind, category_id, month_start, deviation_at_dismiss)
            VALUES ('category_outlier', ?, ts_date(?), ?)
            ON CONFLICT (category_id, month_start) WHERE kind = 'category_outlier'
            DO UPDATE SET dismissed_at = now(), deviation_at_dismiss = excluded.deviation_at_dismiss
            RETURNING id, kind, category_id, to_char(month_start, 'YYYY-MM') AS month_key, dismissed_at, deviation_at_dismiss
            """,
            [.integer(Int64(categoryId)), .text("\(monthKey)-01"), .real(deviation)])
        return try dismissalJson(rows.first, recipient: false)
    }

    /// The repository's returning rows as `res.json` writes them.
    static func dismissalJson(_ row: SQLRow?, recipient: Bool) throws -> JSONValue {
        guard let row else { return .null }
        // `id` is a BIGINT, which the driver answers as decimal text ("1").
        var out: [(String, JSONValue)] = [
            ("id", .string(String(try row.integerId("id")))), ("kind", .string(try row.text("kind"))),
        ]
        if recipient {
            out.append(("recipient_id", .int(try row.integerId("recipient_id"))))
        } else {
            out.append(("category_id", .int(try row.integerId("category_id"))))
            out.append(("month_key", .string(try row.text("month_key"))))
        }
        out.append(("dismissed_at", .string(try row.instant("dismissed_at").text)))
        if !recipient {
            out.append(("deviation_at_dismiss", .double(try row.optionalDouble("deviation_at_dismiss") ?? 0)))
        }
        return .object(Dictionary(uniqueKeysWithValues: out))
    }

    // MARK: - The count

    /// `getInsightsCount`'s response.
    static func count(_ session: BackendSession) throws -> Answer<OpenAPI.InsightsCountData> {
        let state = try countState(session)
        let now = CashflowForecast.nowMs(session)
        if let state,
            let undismissed = try state.optionalInt64("undismissed_count"),
            (try state.int64("dirty_version")) == (try state.int64("computed_version")),
            let expiresAt = try state.optionalText("expires_at"),
            // The stored text is the canonical microsecond form; Instant reads ISO milliseconds.
            let iso = SQLRow.isoMilliseconds(fromCanonical: expiresAt),
            let instant = Instant(iso), Double(epochMilliseconds(instant.date)) > now
        {
            let canonical = try state.text("computed_at")
            let computedAt = SQLRow.isoMilliseconds(fromCanonical: canonical) ?? canonical
            return Answer(.init(
                count: Int(undismissed), status: .ready, computedAt: try ScreenValue.instant(computedAt)))
        }
        // The pending refresh the TypeScript starts in the background; the corpus never
        // observes its completion (every count follows a digest that saved the state), so
        // the answer is the state's own status.
        return Answer(.init(status: state == nil ? .unavailable : .pending))
    }

    /// `getCountState`.
    static func countState(_ session: BackendSession) throws -> SQLRow? {
        try session.row(
            """
            SELECT undismissed_count, dirty_version, computed_version, computed_at, expires_at
              FROM insight_digest_state WHERE singleton_id = 1
            """)
    }

    /// `saveCountIfVersion`.
    static func saveCountIfVersion(_ session: BackendSession, count: Int, version: Int64) throws {
        _ = try session.write(
            """
            UPDATE insight_digest_state
               SET undismissed_count = ?, computed_version = ?, computed_at = now(),
                   expires_at = add_interval(now(), '3 minutes')
             WHERE singleton_id = 1 AND dirty_version = ?
            """,
            [.integer(Int64(count)), .integer(version), .integer(version)])
    }
}

/// `getInsightsCount`'s background refresh: a pending count starts one digest per database,
/// which saves the count state, and a failed refresh waits a minute before the next try.
/// Without it a stale count stayed `pending` until the digest happened to be opened (Astra
/// audit-102 #48).
enum InsightsCountRefresh {
    private struct State {
        var inFlight: Set<ObjectIdentifier> = []
        var retryAfter: [ObjectIdentifier: ContinuousClock.Instant] = [:]
    }

    private static let state = Mutex(State())

    /// Starts the refresh when the answer is `pending` and none is running or waiting.
    static func ensure(_ result: Answer<OpenAPI.InsightsCountData>, database: BackendDatabase, caches: BackendResponseCaches?) {
        guard result.value.status == .pending else { return }
        let key = ObjectIdentifier(database)
        let start = state.withLock { state -> Bool in
            if state.inFlight.contains(key) { return false }
            if let after = state.retryAfter[key], ContinuousClock.now < after { return false }
            state.inFlight.insert(key)
            return true
        }
        guard start else { return }
        Task.detached {
            let failed: Bool
            do {
                _ = try await database.run { session in
                    try InsightsArea.digest(session, caches: caches, isShown: false)
                }
                failed = false
            } catch {
                failed = true
            }
            state.withLock { state in
                state.inFlight.remove(key)
                state.retryAfter[key] = failed ? ContinuousClock.now + .seconds(60) : nil
            }
        }
    }
}

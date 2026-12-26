import Foundation
import VisionNativeCore

/// `services/analysisFinancialDatasets.ts`: the six bounded financial service datasets of
/// ADR-263 — the descriptors and their column metadata, `strictDatedConversion` over the
/// stored FX table, `localRows` (the raw SQL the datasets read, the partitioned portfolio
/// core behind positions), the filters, groups and measures computed over the source, and
/// the canonical result with coverage and provenance.
///
/// `benchmark-history` reads the chart `researchAggregator.fetch("chart", …)` answers. The
/// callers fetch it through `withBenchmarks` before the database session opens, because the
/// executor runs inside a synchronous session (Astra audit-102 #51).
enum AnalysisFinancialDatasets {
    /// A plain service Error: the execute route maps it to `ANALYSIS_EXECUTION_REJECTED`.
    struct Failure: Error {
        let message: String
    }

    /// `present()`: a value an invariant of the caller guarantees; breaking it is a bug.
    private static func present<T>(_ value: T?, _ what: String) throws -> T {
        guard let value else { throw Failure(message: "Financial analysis invariant broken: \(what) is missing") }
        return value
    }

    // MARK: - The plan

    /// `FinancialAnalysisPlan` as the route's visual plan holds it.
    struct Plan {
        let datasetId: String  // lint:allow raw-id the TypeScript service's own dataset, field and request id names
        let fields: [String]
        let groups: [String]
        let measures: [String]
        let filters: [Filter]
        let orderBy: [(id: String, direction: String)]
        let limit: Double?
        let reportingCurrency: String?  // lint:allow raw-currency the plan's reporting currency code, passed through unvalidated
        let from: String?
        let to: String?
        let symbol: String?
        let range: String?
        let costBasisMethod: String?

        struct Filter {
            let fieldId: String  // lint:allow raw-id the TypeScript service's own dataset, field and request id names
            let `operator`: String
            let value: WireValue?
        }

        /// The plan's keys as the service reads them; `null` counts as absent the way the
        /// route schema's `nullAsAbsent` reads it.
        static func planNumber(_ value: WireValue?) -> Double? {
            if case .number(let number) = value { return number }
            return nil
        }

        init(_ object: WireObject) {
            datasetId = object["datasetId"]?.stringValue ?? ""
            func list(_ key: String) -> [String] {
                object[key]?.arrayValue?.compactMap(\.stringValue) ?? []
            }
            fields = list("fields")
            groups = list("groups")
            measures = list("measures")
            filters = (object["filters"]?.arrayValue ?? []).compactMap { item in
                guard let entry = item.objectValue, let fieldId = entry["fieldId"]?.stringValue,
                    let op = entry["operator"]?.stringValue
                else { return nil }
                return Filter(fieldId: fieldId, operator: op, value: entry["value"])
            }
            orderBy = (object["orderBy"]?.arrayValue ?? []).compactMap { item in
                guard let entry = item.objectValue, let id = entry["id"]?.stringValue,
                    let direction = entry["direction"]?.stringValue
                else { return nil }
                return (id: id, direction: direction)
            }
            limit = Self.planNumber(object["limit"])
            func text(_ key: String) -> String? {
                guard let value = object[key], value != .null else { return nil }
                return value.stringValue
            }
            reportingCurrency = text("reportingCurrency")
            from = text("from")
            to = text("to")
            symbol = text("symbol")
            range = text("range")
            costBasisMethod = text("costBasisMethod")
        }
    }

    // MARK: - The descriptors

    /// `financialColumnMetadata`: the unit, and the stock-column metadata, a decimal
    /// field carries. `total_units` is a quantity, `return_pct` a percentage of 100,
    /// `rate_to_eur` a ratio, and every other decimal a money amount in the plan's
    /// `currency` parameter (the benchmark's in its own currency column).
    private struct Field {
        let id: String
        let type: String
        let label: String?
        let unit: WireObject?
        let stock: Bool
        let additive: Bool

        init(_ id: String, _ type: String, label: String? = nil, unit: WireObject? = nil, stock: Bool = false, additive: Bool = true) {
            self.id = id
            self.type = type
            self.label = label
            self.unit = unit
            self.stock = stock
            self.additive = additive
        }
    }

    /// One field or measure as the result's columns carry it: id, label, type, then the
    /// metadata keys, in `financialColumnMetadata`'s order.
    private static func columnJSON(_ field: Field, id: String? = nil, label: String? = nil, accountKey: Bool = false) -> WireObject {
        var column = WireObject()
        column["id"] = .string(id ?? field.id)
        column["label"] = .string(label ?? field.label ?? field.id.replacingOccurrences(of: "_", with: " "))
        column["type"] = .string(field.type)
        if let unit = field.unit { column["unit"] = .object(unit) }
        if field.stock {
            column["temporalKind"] = .string("stock")
            column["aggregation"] = .string("last")
            if accountKey { column["requiredTimeGroups"] = .array([.string("account_key")]) }
        }
        return column
    }

    private static let quantityUnit = WireObject([("kind", .string("quantity")), ("instrumentColumn", .string("investment_id"))])
    private static let percentUnit = WireObject([("kind", .string("percentage")), ("percentageBasis", .string("percent"))])
    private static let ratioUnit = WireObject([("kind", .string("percentage")), ("percentageBasis", .string("ratio"))])
    private static let moneyParameterUnit = WireObject([("kind", .string("money")), ("currencyParameterId", .string("currency"))])
    private static let moneyColumnUnit = WireObject([("kind", .string("money")), ("currencyColumn", .string("currency"))])

    private static let positionFields: [Field] = [
        Field("investment_id", "integer"),
        Field("investment_name", "string"),
        Field("symbol", "string"),
        Field("asset_class", "string"),
        Field("currency", "currency"),
        Field("original_currency", "currency"),
        Field("total_units", "decimal", unit: quantityUnit),
        Field("current_value", "decimal", unit: moneyParameterUnit),
        Field("total_invested", "decimal", unit: moneyParameterUnit),
        Field("avg_cost_basis", "decimal", unit: moneyParameterUnit, additive: false),
        Field("realized_gain", "decimal", unit: moneyParameterUnit),
        Field("unrealized_gain", "decimal", unit: moneyParameterUnit),
        Field("gain_loss", "decimal", unit: moneyParameterUnit),
        Field("return_pct", "decimal", unit: percentUnit, additive: false),
        Field("coverage", "string"),
    ]
    private static let historyFields: [Field] = [
        Field("date", "date"),
        Field("currency", "currency"),
        Field("value", "decimal", unit: moneyParameterUnit, stock: true),
        Field("invested", "decimal", unit: moneyParameterUnit, stock: true),
        Field("gain_loss", "decimal", unit: moneyParameterUnit, stock: true),
        Field("return_pct", "decimal", unit: percentUnit, stock: true, additive: false),
    ]
    private static let fxHistoryFields: [Field] = [
        Field("date", "date"),
        Field("currency", "currency"),
        Field("rate_to_eur", "decimal", unit: ratioUnit, stock: true, additive: false),
    ]
    private static let benchmarkHistoryFields: [Field] = [
        Field("date", "date"),
        Field("symbol", "string"),
        Field("currency", "currency"),
        Field("close", "decimal", unit: moneyColumnUnit, stock: true, additive: false),
        Field("return_pct", "decimal", unit: percentUnit, stock: true, additive: false),
    ]

    /// One dataset: its label, fields, and the `count` plus avg/min/max(/sum) measures the
    /// decimal fields give, in `FINANCIAL_ANALYSIS_DATASETS`' declaration order.
    private static func descriptor(_ datasetId: String) -> (fields: [Field], measures: [Field], accountKey: Bool)? {  // lint:allow raw-id the TypeScript service's own dataset, field and request id names
        let fields: [Field]
        // A broker's stock belongs to its account: a calendar comparison has to group by it.
        var accountKey = false
        switch datasetId {
        case "positions":  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
            fields = positionFields
        case "cost-basis":  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
            fields = positionFields
        case "portfolio-history":  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
            fields = historyFields
        case "broker-history":  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
            fields = historyFields + [
                Field("account_key", "string"),
                Field("account_id", "integer"),
                Field("account_name", "string"),
            ]
            accountKey = true
        case "fx-history":  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
            fields = fxHistoryFields
        case "benchmark-history":  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
            fields = benchmarkHistoryFields
        default:
            return nil
        }
        var measures = [Field("count", "integer", label: "Row count")]
        for field in fields where field.unit != nil {
            let ops = ["avg", "min", "max"] + (field.additive ? ["sum"] : [])
            for op in ops {
                measures.append(
                    Field(
                        "\(op)_\(field.id)", "decimal", unit: field.unit, stock: field.stock,
                        additive: field.additive))
            }
        }
        return (fields, measures, accountKey)
    }

    /// `isFinancialAnalysisDataset`: the six service dataset ids.
    static func isFinancialDataset(_ id: String?) -> Bool {
        guard let id else { return false }
        return descriptor(id) != nil
    }

    // MARK: - strictDatedConversion

    /// A stored rate: decimal text that keeps the stored precision.
    struct StoredRate {
        let date: String
        let rate: String
    }

    /// `strictDatedConversion`: convert at the most recent stored rate strictly on or
    /// before the date; a missing rate is never a 1:1 estimate.
    static func strictDatedConversion(
        _ amount: PrecisionDecimal, from: String, to: String, date: String, rates: [String: [StoredRate]]
    ) -> (value: String?, coverage: String) {
        func rate(_ code: String) -> PrecisionDecimal? {
            guard code != "EUR" else { return .one }
            guard let entries = rates[code] else { return nil }
            var lo = 0
            var hi = entries.count - 1
            while lo <= hi {
                let mid = (lo + hi) / 2
                if entries[mid].date == date { return decimalGTZero(entries[mid].rate) }
                if entries[mid].date < date { lo = mid + 1 } else { hi = mid - 1 }
            }
            return hi >= 0 ? decimalGTZero(entries[hi].rate) : nil
        }
        if from == to {
            return (amount.description, "complete")
        }
        guard let source = rate(from), let target = rate(to) else {
            return (nil, "partial")
        }
        return (((try? amount.times(source).dividedBy(target)) ?? PrecisionDecimal.zero).description, "complete")
    }

    /// The rate as `toDecimal(value).gt(0)` reads it; text `toDecimal` refuses counts as absent.
    private static func decimalGTZero(_ text: String) -> PrecisionDecimal? {
        guard let value = try? PrecisionDecimal.from(text) else { return nil }
        return value.gt(.zero) ? value : nil
    }

    /// `toDecimal` of `lib/money.ts`: null, undefined and "" are 0; a number is its digits.
    private static func toDecimal(_ value: WireValue) throws -> PrecisionDecimal {
        switch value {
        case .null: return .zero
        case .number(let number): return (try? PrecisionDecimal(number)) ?? .zero
        case .string(let text):
            if text.isEmpty { return .zero }
            guard let decimal = try? PrecisionDecimal.from(text) else {
                throw Failure(message: "[not a valid decimal]")
            }
            return decimal
        case .bool, .array, .object: return .zero
        }
    }

    // MARK: - localRows

    /// One source row: pg values as the service reads them (text for NUMERIC, numbers for
    /// INTEGER, null for NULL), plus the positions' `missing_quote` and `missing_fx` flags.
    private static func rowObject(_ pairs: [(String, WireValue)]) -> WireObject {
        var row = WireObject()
        for (key, value) in pairs { row[key] = value }
        return row
    }

    private static let MAX_ROWS = 100000

    private static func bounded<R>(_ rows: [R]) throws -> [R] {
        if rows.count > MAX_ROWS { throw Failure(message: "Financial dataset exceeds source row limit") }
        return rows
    }

    /// `localRows`: the raw SQL each local dataset reads over the database.
    private static func localRows(_ session: BackendSession, _ plan: Plan, currency: String) throws -> [WireObject] {
        if plan.datasetId == "fx-history" {  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
            // The read stops one row past the limit, as Bun's `LIMIT MAX_ROWS + 1` (Astra audit-102 #8).
            let rows = try bounded(try session.rows(
                """
                SELECT to_char(rate_date,'YYYY-MM-DD') AS date, currency_code AS currency, rate_to_eur \
                FROM exchange_rates WHERE rate_date BETWEEN ? AND ? ORDER BY rate_date,currency_code \
                LIMIT \(MAX_ROWS + 1)
                """,
                [.text(plan.from ?? "1900-01-01"), .text(plan.to ?? session.today())]))
            return try rows.map({ row in
                    rowObject([
                        ("date", .string(try row.text("date"))),
                        ("currency", .string(try row.text("currency"))),
                        ("rate_to_eur", .string(try row.text("rate_to_eur"))),
                    ])
                })
        }
        if plan.datasetId.hasSuffix("history") {
            let broker = plan.datasetId == "broker-history"  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
            if broker {
                let schema = try session.rows(
                    "SELECT name AS relation FROM sqlite_schema WHERE type = 'table' AND name = 'portfolio_broker_snapshots'")
                guard let relation = try schema.first?.optionalText("relation"), !relation.isEmpty else { return [] }
            }
            let table = broker ? "portfolio_broker_snapshots" : "portfolio_performance_snapshots"
            let returnColumn = broker
                ? "CASE WHEN dec_sign(invested) <> 0 THEN dec_mul(dec_div(gain_loss, invested), 100) ELSE NULL END AS return_pct"
                : "return_pct"
            let order = broker ? " ORDER BY snapshot_date,account_key" : " ORDER BY snapshot_date"
            let rows = try session.rows(
                "SELECT to_char(snapshot_date,'YYYY-MM-DD') AS date, currency, value, invested, gain_loss, "
                    + (broker ? "\(returnColumn), account_key, account_id, account_name" : returnColumn)
                    + " FROM \(table) WHERE currency = ? AND snapshot_date BETWEEN ? AND ?" + order
                    + " LIMIT \(MAX_ROWS + 1)",
                [.text(currency), .text(plan.from ?? "1900-01-01"), .text(plan.to ?? session.today())])
            return try bounded(rows).map({ row in
                    var pairs: [(String, WireValue)] = [
                        ("date", .string(try row.text("date"))),
                        ("currency", .string(try row.text("currency"))),
                        ("value", .string(try row.text("value"))),
                        ("invested", .string(try row.text("invested"))),
                        ("gain_loss", .string(try row.text("gain_loss"))),
                        ("return_pct", textOrNull(try row.optionalText("return_pct"))),
                    ]
                    if broker {
                        pairs.append(("account_key", .string(try row.text("account_key"))))
                        // Unassigned holdings have no account.
                        pairs.append(("account_id", try row.optionalInt64("account_id").map { .number(Double($0)) } ?? .null))
                        pairs.append(("account_name", .string(try row.text("account_name"))))
                    }
                    return rowObject(pairs)
                })
        }
        if plan.from != nil || plan.to != nil {
            throw Failure(message: "Current positions cannot be valued at a historical date")
        }
        let storedMethod = plan.costBasisMethod == nil
            ? try session.rows("SELECT value FROM user_settings WHERE key = ?", [.text("cost_basis_method")])
                .first?.optionalText("value")
            : nil
        let costBasisMethod = plan.costBasisMethod
            ?? (storedMethod.flatMap { PortfolioCore.isCostBasisMethod($0) ? $0 : nil } ?? "weighted_avg")
        if !PortfolioCore.isCostBasisMethod(costBasisMethod) {
            throw Failure(message: "Unsupported cost basis method")
        }
        let investments = try bounded(
            try session.rows(
                """
                SELECT id,name,symbol,asset_class,currency,current_price,interest_rate FROM investments \
                WHERE is_active = 1 ORDER BY id LIMIT \(MAX_ROWS + 1)
                """))
        // The summary's event stream: trades plus custody transfers and asset adjustments, with
        // each trade's income role, so a sale after a broker transfer and an in-kind dividend
        // replay as the summary replays them (Astra audit-102 #19, #30); events dated after
        // today are not in current positions (#34). Swift only.
        let today = session.today()
        let events = try bounded(
            try PortfolioSummaryService.mathRows(session, activeOnly: true)
                .filter { String($0.date.prefix(10)) <= today })
        // The valuation's rate history is bounded like every other read (Astra audit-102 #53).
        let rateRows = try bounded(try session.rows(
            """
            SELECT currency_code,to_char(rate_date,'YYYY-MM-DD') AS rate_date,rate_to_eur \
            FROM exchange_rates ORDER BY rate_date,currency_code LIMIT \(MAX_ROWS + 1)
            """))
        var rates: [String: [StoredRate]] = [:]
        for row in rateRows {
            rates[try row.text("currency_code"), default: []].append(
                StoredRate(date: try row.text("rate_date"), rate: try row.text("rate_to_eur")))
        }
        var eventsByInvestment: [Double: [PortfolioSummaryService.MathRow]] = [:]  // lint:allow raw-id investment ids
        for row in events {
            eventsByInvestment[Double(row.investmentId), default: []].append(row)
        }
        return try investments.map { inv in
            let id = Double(try inv.int64("id"))
            let native = try inv.optionalText("currency") ?? "EUR"
            let current = strictDatedConversion(.one, from: native, to: currency, date: today, rates: rates)
            // A trade without a dated rate leaves its cost unknown; a missing current rate only
            // hides what is still held (Astra audit-102 #33). Swift only.
            var tradeFxMissing = false
            var nativeFxMissing = false
            var txns: [PortfolioCore.Txn] = []
            for row in eventsByInvestment[id] ?? [] {
                let rowCurrency = row.currency
                let rowDate = String(row.date.prefix(10))
                let stamped = row.fxRateToEur.flatMap { try? PrecisionDecimal.from($0) }
                // A custody transfer or asset adjustment moves units only: no amount to convert.
                let unitsOnly = ["asset_transfer", "asset_adjustment"].contains(row.type)
                // The trade's amount in `target` on its date, as the summary's annotation reads it:
                // a euro amount is worth one euro whatever rate is stamped on it (#20), otherwise
                // the stamped rate to EUR is preferred over the stored dated rate.
                func dated(to target: String) -> String? {
                    if rowCurrency == target { return "1" }
                    if rowCurrency != "EUR", let stamped, stamped.gt(.zero) {  // lint:allow string-literal-compare the fixed base currency of the FX index
                        return strictDatedConversion(stamped, from: "EUR", to: target, date: rowDate, rates: rates).value
                    }
                    return strictDatedConversion(.one, from: rowCurrency, to: target, date: rowDate, rates: rates).value
                }
                let convertedValue = dated(to: currency)
                // A trade in another currency than the holding's: its native amount too (#29).
                let nativeValue = dated(to: native)
                if convertedValue == nil, !unitsOnly { tradeFxMissing = true }
                if nativeValue == nil, !unitsOnly { nativeFxMissing = true }
                var txn = PortfolioSummaryService.txn(row)
                txn.date = rowDate
                txn.fxMultiplier = (convertedValue ?? (unitsOnly ? "1" : nil)).map { PortfolioCore.Numeric.text($0) }
                txn.nativeFxMultiplier = PortfolioCore.Numeric.text(nativeValue ?? "1")
                txn.nativeCurrency = native
                txns.append(txn)
            }
            let assetClass = try inv.text("asset_class")
            let core: PortfolioCore.PartitionedCore
            do {
                core = try PortfolioCore.buildInvestmentSummaryCorePartitioned(
                    PortfolioCore.Investment(
                        assetClass: assetClass,
                        currentPrice: numeric(try inv.optionalText("current_price")),
                        interestRate: numeric(try inv.optionalText("interest_rate"))),
                    txns,
                    opts: PortfolioCore.Options(
                        costBasisMethod: costBasisMethod, todayYmd: today,
                        fxMultiplierNow: PortfolioCore.Numeric.text(current.value ?? "1")))
            } catch let failure as PortfolioCore.Failure {
                throw Failure(message: failure.message)
            } catch {
                throw Failure(message: String(describing: error))
            }
            let cv = core.core.converted
            let price = try inv.optionalText("current_price")
            let quoteMissing =
                PortfolioCore.unitBasedClasses.contains(assetClass)
                && core.core.totalUnits.gt(.zero)
                && (price == nil || price == "" || (try? PrecisionDecimal.from(price ?? "")) == nil)  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
            // Nothing held: no current rate is needed to value it (#33). A unit-based value is
            // units times the quote, so only the other classes read the native amounts.
            let currentFxMissing = !core.core.currentValue.isZero
                && (current.value == nil || (nativeFxMissing && !PortfolioCore.unitBasedClasses.contains(assetClass)))
            let missing = tradeFxMissing || currentFxMissing
            let valuationMissing = missing || quoteMissing
            return rowObject([
                ("investment_id", .number(id)),
                ("investment_name", .string(try inv.text("name"))),
                ("symbol", textOrNull(try inv.optionalText("symbol"))),
                ("asset_class", .string(assetClass)),
                ("currency", .string(currency)),
                ("original_currency", .string(native)),
                ("total_units", .string(core.core.totalUnits.description)),
                ("current_value", currentFxMissing || quoteMissing ? .null : .string(cv.currentValue.description)),
                ("total_invested", tradeFxMissing ? .null : .string(cv.totalInvested.description)),
                ("avg_cost_basis", tradeFxMissing ? .null : .string(cv.avgCostBasis.description)),
                ("realized_gain", tradeFxMissing ? .null : .string(cv.realizedGain.description)),
                ("unrealized_gain", valuationMissing ? .null : .string(cv.unrealizedGain.description)),
                ("gain_loss", valuationMissing ? .null : .string(cv.gainLoss.description)),
                ("return_pct", valuationMissing ? .null : .string(cv.gainLossPercent.description)),
                ("coverage", .string(valuationMissing ? "partial" : "complete")),
                ("missing_quote", .bool(quoteMissing)),
                ("missing_fx", .bool(missing)),
            ])
        }
    }

    /// `a.localeCompare(b)`: the English collation Bun sorts and compares text by, so mixed-case
    /// names order as there, not by code point (Astra audit-102 #54).
    static func localeCompare(_ a: String, _ b: String) -> Int {
        switch a.compare(b, locale: Locale(identifier: "en")) {
        case .orderedAscending: return -1
        case .orderedDescending: return 1
        case .orderedSame: return 0
        }
    }

    /// A NUMERIC cell the core reads: its text, or the 0 `toDecimal(null)` leaves.
    private static func numeric(_ text: String?) -> PortfolioCore.Numeric {
        text.map(PortfolioCore.Numeric.text) ?? .null
    }

    private static func textOrNull(_ text: String?) -> WireValue {
        text.map(WireValue.string) ?? .null
    }

    // MARK: - executeFinancialAnalysis

    /// `executeFinancialAnalysis`: validate the plan, read the source, filter, group and
    /// measure it, and shape the canonical result with coverage and provenance.
    ///
    /// `benchmark-history` reads the chart its caller fetched (`withBenchmarks`).
    /// The filtered source rows of one pivot, whose levels differ only in how they group them
    /// (consolidated-95 #3): the first level reads and filters, the others reuse the rows.
    final class SharedSource {
        fileprivate var filtered: [WireObject]?
    }

    /// - Parameter shared: the source of a run of plans with the same dataset, range, currency,
    ///   cost basis and filters.
    static func execute(
        _ session: BackendSession, plan object: WireObject, requestId: String?, offset: Double?, limit: Double?,  // lint:allow raw-id the TypeScript service's own dataset, field and request id names
        shared: SharedSource? = nil
    ) throws -> WireObject {
        let startedAt = Self.nowISO(session)
        if let requestId, !Self.matchesRequestId(requestId) {
            throw Failure(message: "A valid request ID is required")
        }
        if let offset, !(offset.isFinite && offset == offset.rounded(.towardZero) && abs(offset) <= 9_007_199_254_740_991 && offset >= 0) {
            throw Failure(message: "Financial offset must be a nonnegative integer")
        }
        let plan = Plan(object)
        for date in [plan.from, plan.to].compactMap({ $0 }) {
            if !Self.isValidDateText(date) { throw Failure(message: "Invalid financial date range") }
        }
        if let from = plan.from, let to = plan.to, from > to {
            throw Failure(message: "Invalid financial date range")
        }
        guard let definition = descriptor(plan.datasetId) else {
            throw Failure(message: "Unsupported financial analysis dataset")
        }
        var fields: [String] = []
        for field in plan.fields where !fields.contains(field) { fields.append(field) }
        var groups: [String] = []
        for group in plan.groups where !groups.contains(group) { groups.append(group) }
        var measures: [String] = []
        for measure in plan.measures where !measures.contains(measure) { measures.append(measure) }
        let fieldMap = [String: Field](definition.fields.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let measureMap = [String: Field](definition.measures.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        if fields.isEmpty && measures.isEmpty {
            throw Failure(message: "Select a financial field or measure")
        }
        if (object["joins"]?.arrayValue?.isEmpty ?? true) == false
            || fields.contains(where: { fieldMap[$0] == nil })
            || groups.contains(where: { !fields.contains($0) })
            || measures.contains(where: { measureMap[$0] == nil })
        {
            throw Failure(message: "Unsupported financial field, measure or join")
        }
        if !measures.isEmpty && fields.contains(where: { !groups.contains($0) }) {
            throw Failure(message: "Financial measure fields must be grouped")
        }
        let filters = plan.filters
        if filters.contains(where: { filter in
            !["is-null", "is-not-null"].contains(filter.operator)
                && (filter.value == nil || filter.value == .null || filter.value == .string(""))
        }) {
            throw Failure(message: "Financial filters require a value")
        }
        for filter in filters {
            let valueKind: String?
            switch filter.value {
            case .string: valueKind = "string"
            case .number: valueKind = "number"
            case .bool: valueKind = "boolean"
            default: valueKind = nil
            }
            if fieldMap[filter.fieldId] == nil
                || !["eq", "neq", "lt", "lte", "gt", "gte", "contains", "starts-with", "is-null", "is-not-null"]
                    .contains(filter.operator)
                || (filter.value != nil && filter.value != .null && valueKind == nil)
            {
                throw Failure(message: "Unsupported financial filter")
            }
        }
        if measures.contains(where: { $0.hasSuffix("total_units") })
            && !groups.contains("investment_id")
            && !filters.contains(where: { $0.fieldId == "investment_id" && $0.operator == "eq" })  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
        {
            throw Failure(message: "Units require one investment or investment grouping")
        }
        if plan.datasetId == "fx-history" && !measures.isEmpty && !groups.contains("currency")  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
            && !filters.contains(where: { $0.fieldId == "currency" && $0.operator == "eq" })  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
        {
            throw Failure(message: "Exchange rates require currency partitions")
        }
        var provider: String?
        var benchmarkCurrency: String?  // lint:allow raw-currency the provider's quote currency code, passed through unvalidated
        let source: [WireObject]
        if plan.datasetId == "benchmark-history" {  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
            guard let request = Self.benchmarkRequest(plan) else {
                if plan.symbol.map(Self.isBenchmarkSymbol) != true {
                    throw Failure(message: "A benchmark symbol is required")
                }
                throw Failure(message: "Unsupported benchmark range")
            }
            // The chart `researchAggregator.fetch("chart", …)` answered, fetched before the
            // database session opened (Astra audit-102 #51).
            guard let chart = Self.benchmarkCharts[request.key] else {
                throw Failure(message: "The benchmark chart was not fetched for this request")
            }
            provider = chart.provider
            let data = chart.data?.objectValue
            if case .string(let currency)? = data?["currency"], !currency.isEmpty { benchmarkCurrency = currency }
            source = try Self.benchmarkRows(
                data?["points"]?.arrayValue ?? [], plan: plan, currency: benchmarkCurrency)
        } else {
            let currency = plan.reportingCurrency ?? "EUR"
            if currency.range(of: "^[A-Z]{3}$", options: .regularExpression) == nil {
                throw Failure(message: "Reporting currency must be an uppercase currency code")
            }
            let from = plan.from ?? "1900-01-01"
            let to = plan.to ?? session.today()
            if !Self.isValidDateText(from) || !Self.isValidDateText(to) || from > to {
                throw Failure(message: "Invalid financial date range")
            }
            source = shared?.filtered == nil ? try localRows(session, plan, currency: currency) : []
        }
        if source.count > MAX_ROWS || WireValue.jsonByteCount(of: source) > 20 * 1024 * 1024 {
            throw Failure(message: "Financial source exceeds resource limit")
        }
        let filtered = try shared?.filtered ?? source.filter { row in
            try filters.allSatisfy { filter in
                let value = row[filter.fieldId] ?? .null
                let target = filter.value ?? .null
                if filter.operator == "is-null" { return value == .null }  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                if filter.operator == "is-not-null" { return value != .null }  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                if value == .null || target == .null { return false }
                if filter.operator == "contains" {  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                    return AnalysisExtensions.valueText(value).lowercased()
                        .contains(AnalysisExtensions.valueText(target).lowercased())
                }
                if filter.operator == "starts-with" {  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                    return AnalysisExtensions.valueText(value).lowercased()
                        .hasPrefix(AnalysisExtensions.valueText(target).lowercased())
                }
                let type = (try? present(fieldMap[filter.fieldId], "field \(filter.fieldId)"))?.type
                let compare: Int
                if type == "decimal" || type == "integer" {  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                    // An unreadable number refuses the query, as decimal.js throws in Bun; a
                    // silent 0 made `eq` match every row (Astra audit-102 #50).
                    do {
                        compare = try toDecimal(value).compared(to: toDecimal(target))
                    } catch {
                        throw Failure(message: "Invalid numeric filter value for \(filter.fieldId)")
                    }
                } else {
                    compare = Self.localeCompare(
                        AnalysisExtensions.valueText(value), AnalysisExtensions.valueText(target))
                }
                switch filter.operator {
                case "eq": return compare == 0  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                case "neq": return compare != 0  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                case "lt": return compare < 0  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                case "lte": return compare <= 0  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                case "gt": return compare > 0  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                case "gte": return compare >= 0  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                default: return false
                }
            }
        }
        // A benchmark also answers its provider and currency, so it is read per level.
        if plan.datasetId != "benchmark-history" { shared?.filtered = filtered }  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
        var rows: [WireObject]
        if !measures.isEmpty {
            // First-seen order with a key index: a linear search per row made grouping
            // quadratic in the number of groups (Astra audit-102 #7).
            var buckets: [(key: String, rows: [WireObject])] = []
            var bucketIndex: [String: Int] = [:]
            for row in filtered {
                let key = WireValue.array(groups.map { row[$0] ?? .null }).jsonText
                if let index = bucketIndex[key] {
                    buckets[index].rows.append(row)
                } else {
                    bucketIndex[key] = buckets.count
                    buckets.append((key, [row]))
                }
            }
            if groups.isEmpty && buckets.isEmpty { buckets.append(("[]", [])) }
            rows = try buckets.map { bucket in
                var out = WireObject()
                for field in fields { out[field] = bucket.rows.first?[field] ?? .null }
                for measure in measures {
                    if measure == "count" {  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                        out[measure] = .int(bucket.rows.count)
                        continue
                    }
                    let parts = measure.split(separator: "_", maxSplits: 1)
                    guard parts.count == 2 else {
                        out[measure] = .null
                        continue
                    }
                    let field = String(parts[1])
                    var contributors = bucket.rows
                    if fieldMap[field]?.stock == true {
                        var closing: [(key: String, row: WireObject)] = []
                        var closingIndex: [String: Int] = [:]
                        for row in bucket.rows {
                            var parts: [WireValue] = [row["currency"] ?? .null]
                            if plan.datasetId == "broker-history" { parts.append(row["account_key"] ?? .null) }  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                            if plan.datasetId == "benchmark-history" { parts.append(row["symbol"] ?? .null) }  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                            let key = WireValue.array(parts).jsonText
                            if let index = closingIndex[key] {
                                let previous = closing[index].row
                                if let rowDate = row["date"]?.stringValue,
                                    let previousDate = previous["date"]?.stringValue, rowDate >= previousDate
                                {
                                    closing[index].row = row
                                }
                            } else {
                                closingIndex[key] = closing.count
                                closing.append((key, row))
                            }
                        }
                        contributors = closing.map(\.row)
                    }
                    let values = contributors.map { $0[field] ?? .null }
                    if values.isEmpty || values.contains(.null) {
                        out[measure] = .null
                        continue
                    }
                    guard var value = try? toDecimal(values[0]) else {
                        out[measure] = .null
                        continue
                    }
                    let decimals = try values.map(toDecimal)
                    if measure.hasPrefix("sum_") || measure.hasPrefix("avg_") {
                        value = decimals.reduce(PrecisionDecimal.zero) { $0.plus($1) }
                    }
                    if measure.hasPrefix("avg_") { value = (try? value.dividedBy(PrecisionDecimal(decimals.count))) ?? value }
                    if measure.hasPrefix("min_") { value = decimals.reduce(decimals[0]) { $0.lt($1) ? $0 : $1 } }
                    if measure.hasPrefix("max_") { value = decimals.reduce(decimals[0]) { $0.gt($1) ? $0 : $1 } }
                    out[measure] = .string(value.description)
                }
                return out
            }
        } else {
            rows = filtered.map { row in
                var out = WireObject()
                for field in fields { out[field] = row[field] ?? .null }
                return out
            }
        }
        let columns: [WireObject] = (fields.compactMap { fieldMap[$0] }.map { columnJSON($0, accountKey: definition.accountKey) }
            + measures.compactMap { measureMap[$0] }.map { columnJSON($0, accountKey: definition.accountKey) })
            .map { column in
                var nullable = column
                nullable["nullable"] = .bool(true)
                return nullable
            }
        for sort in plan.orderBy {
            if !columns.contains(where: { $0["id"]?.stringValue == sort.id })
                || !["asc", "desc"].contains(sort.direction)
            {
                throw Failure(message: "Unsupported financial sort")
            }
        }
        let sortColumns: [(id: String, direction: String, type: String)] = plan.orderBy.map { sort in
            (
                sort.id, sort.direction,
                columns.first { $0["id"]?.stringValue == sort.id }?["type"]?.stringValue ?? "string")
        }
        let sorted = rows.enumerated().sorted { left, right in
            for sort in sortColumns {
                let x = left.element[sort.id] ?? .null
                let y = right.element[sort.id] ?? .null
                let cmp: Int
                if x == .null {
                    cmp = y == .null ? 0 : 1
                } else if y == .null {
                    cmp = -1
                } else if sort.type == "decimal" || sort.type == "integer" {  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                    cmp = (try? toDecimal(x).compared(to: toDecimal(y))) ?? 0
                } else {
                    cmp = Self.localeCompare(AnalysisExtensions.valueText(x), AnalysisExtensions.valueText(y))
                }
                if cmp != 0 { return sort.direction == "desc" ? cmp > 0 : cmp < 0 }  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
            }
            return left.offset < right.offset
        }.map(\.element)
        rows = sorted
        let limitValue = min(max(nonZeroOr(limit ?? plan.limit, 500), 1), 1000)
        let offsetValue = max(offset ?? 0, 0)
        let totalRows = rows.count
        rows = Array(rows.dropFirst(Int(offsetValue)).prefix(Int(limitValue)))
        let rowsJSON = WireValue.array(rows.map(WireValue.object))
        let byteLength = rowsJSON.jsonByteCount
        if byteLength > 2 * 1024 * 1024 {
            throw Failure(message: "Financial output exceeds 2 MiB; narrow the query")
        }
        var selectedNumericFields: Set<String> = []
        for field in fields where fieldMap[field]?.type == "decimal" { selectedNumericFields.insert(field) }  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
        for measure in measures where measure != "count" {
            let parts = measure.split(separator: "_", maxSplits: 1)
            if parts.count == 2 { selectedNumericFields.insert(String(parts[1])) }
        }
        if plan.datasetId == "benchmark-history" { selectedNumericFields.insert("close") }  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
        if plan.datasetId == "portfolio-history" || plan.datasetId == "broker-history" {  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
            selectedNumericFields.insert("value")
        }
        if plan.datasetId == "fx-history" { selectedNumericFields.insert("rate_to_eur") }  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
        func unavailable(_ row: WireObject) -> Bool {
            row["coverage"] == .string("partial")
                || selectedNumericFields.contains { row[$0] == nil || row[$0] == .null }
        }
        let partial =
            filtered.contains(where: unavailable)
            || (plan.datasetId.hasSuffix("history") && filtered.isEmpty)
            || (plan.datasetId == "benchmark-history" && (filtered.isEmpty || benchmarkCurrency == nil))  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
        let instrumentFilter = filters.first { $0.fieldId == "investment_id" && $0.operator == "eq" }  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
        let declaredColumns: [WireObject] = columns.map { column in
            var declared = column
            if column["type"]?.stringValue == "decimal" {  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                let id = column["id"]?.stringValue ?? ""
                let unit: WireObject
                if id.contains("units") {
                    var quantity = WireObject()
                    quantity["kind"] = .string("quantity")
                    if let filter = instrumentFilter {
                        quantity["instrumentId"] = .string(AnalysisExtensions.valueText(filter.value ?? .null))
                    } else {
                        quantity["instrumentColumn"] = .string("investment_id")
                    }
                    unit = quantity
                } else if id.contains("return_pct") {
                    unit = percentUnit
                } else if id.contains("rate_to_eur") {
                    unit = ratioUnit
                } else if plan.datasetId == "benchmark-history" && benchmarkCurrency == nil {  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                    unit = moneyColumnUnit
                } else {
                    unit = WireObject([
                        ("kind", .string("money")),
                        ("currency", .string(benchmarkCurrency ?? plan.reportingCurrency ?? "EUR")),
                    ])
                }
                declared["unit"] = .object(unit)
            }
            return declared
        }
        var coverageReasons: [String] = []
        // Coverage counts the rows the filters kept, as Bun reassigns `source` to them: an
        // excluded holding no longer makes a complete report partial (Astra audit-102 #52).
        for row in filtered {
            if row["missing_quote"] == .bool(true), !coverageReasons.contains("market-quote-missing") {
                coverageReasons.append("market-quote-missing")
            }
            if row["missing_fx"] == .bool(true), !coverageReasons.contains("dated-exchange-rate-missing") {
                coverageReasons.append("dated-exchange-rate-missing")
            }
            if unavailable(row) && row["coverage"] != .string("partial"),
                !coverageReasons.contains("financial-observation-missing")
            {
                coverageReasons.append("financial-observation-missing")
            }
        }
        var data = WireObject()
        if let requestId { data["requestId"] = .string(requestId) }
        data["startedAt"] = .string(startedAt)
        data["completedAt"] = .string(Self.nowISO(session))
        data["byteLength"] = .int(byteLength)
        data["executor"] = .string("canonical-financial-v1")
        data["columns"] = .array(columns.map(WireValue.object))
        data["declaredColumns"] = .array(declaredColumns.map(WireValue.object))
        data["rows"] = rowsJSON
        data["window"] = .object(
            WireObject([
                ("kind", .string("page")),
                ("offset", .int(Int(offsetValue))),
                ("limit", .int(Int(limitValue))),
                ("hasMore", .bool(Int(offsetValue) + rows.count < totalRows)),
                ("returnedRows", .int(rows.count)),
                ("totalRows", .int(totalRows)),
            ]))
        data["coverage"] = .object(
            WireObject([
                ("status", .string(partial ? "partial" : "complete")),
                ("sourceRows", .int(filtered.count)),
                ("unavailableRows", .int(filtered.filter(unavailable).count)),
                ("missingQuoteRows", .int(filtered.filter { $0["missing_quote"] == .bool(true) }.count)),
                ("missingRateRows", .int(filtered.filter { $0["missing_fx"] == .bool(true) }.count)),
            ]))
        var provenance = WireObject()
        provenance["datasetId"] = .string(plan.datasetId)
        provenance["schemaVersion"] = .int(1)
        provenance["engine"] = .string("canonical-portfolio-v1")
        provenance["reportingCurrency"] = plan.datasetId == "benchmark-history"  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
            ? (benchmarkCurrency.map(WireValue.string) ?? .null)
            : .string(plan.reportingCurrency ?? "EUR")
        provenance["methodology"] = .string(
            plan.datasetId == "benchmark-history"  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
                ? "price-return from first positive close in selected date range; excludes dividend reinvestment"
                : "gain divided by invested capital; not time-weighted return")
        if let provider { provenance["provider"] = .string(provider) }
        provenance["coverageReasons"] = .array(coverageReasons.map(WireValue.string))
        data["provenance"] = .object(provenance)
        return data
    }

    // MARK: - benchmark-history (Astra audit-102 #51)

    /// The chart `researchAggregator.fetch("chart", …)` answered for one symbol and range:
    /// the provider that served it and its normalized `{ points, currency }`.
    struct BenchmarkChart: Sendable {
        let provider: String?
        let data: WireValue?
    }

    /// The charts fetched for the current task before its database session opened. The
    /// executor runs inside a synchronous session and cannot await the provider fetch.
    @TaskLocal static var benchmarkCharts: [String: BenchmarkChart] = [:]

    /// `/^[A-Za-z0-9^=._-]{1,40}$/`.
    static func isBenchmarkSymbol(_ symbol: String) -> Bool {
        symbol.range(of: "^[A-Za-z0-9^=._-]{1,40}$", options: .regularExpression) != nil
    }

    /// The chart a plan reads: its benchmark-history symbol and range (default `1y`) when
    /// both pass the service's checks, nil otherwise.
    static func benchmarkRequest(_ plan: Plan) -> (symbol: String, range: String, key: String)? {
        guard plan.datasetId == "benchmark-history",  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
            let symbol = plan.symbol, isBenchmarkSymbol(symbol)
        else { return nil }
        let range = plan.range ?? "1y"
        guard ["1mo", "3mo", "6mo", "1y", "2y", "5y", "10y", "max"].contains(range) else { return nil }
        return (symbol, range, "\(symbol)\u{1F}\(range)")
    }

    /// `benchmarkRequest` of a plan object, nil for any other dataset.
    static func benchmarkRequest(_ object: WireObject?) -> (symbol: String, range: String, key: String)? {
        guard let object else { return nil }
        return benchmarkRequest(Plan(object))
    }

    /// Fetches the chart of every benchmark plan among `plans` once, through the research
    /// stack's cache and provider chain (`assetClass: "stock"`).
    static func fetchBenchmarks(_ plans: [WireObject?], research: ResearchStack) async -> [String: BenchmarkChart] {
        var charts: [String: BenchmarkChart] = [:]
        for request in plans.compactMap({ benchmarkRequest($0) }) where charts[request.key] == nil {
            let result: ResearchStack.FetchResult
            do {
                result = try await research.fetch(
                    .chart, symbol: request.symbol, assetClass: "stock", range: request.range)
            } catch {
                result = ResearchStack.FetchResult(provider: nil, data: nil, source: .unavailable)
            }
            charts[request.key] = BenchmarkChart(provider: result.provider, data: result.data)
        }
        return charts
    }

    /// Runs `body` with the charts of `plans` fetched beforehand.
    static func withBenchmarks<T: Sendable>(
        _ plans: [WireObject?], research: ResearchStack, _ body: () async throws -> T
    ) async throws -> T {
        let charts = await fetchBenchmarks(plans, research: research)
        if charts.isEmpty { return try await body() }
        return try await $benchmarkCharts.withValue(benchmarkCharts.merging(charts) { _, new in new }) {
            try await body()
        }
    }

    /// The benchmark source rows: the points in time order, those inside the plan's dates,
    /// each close and its price return from the first positive close.
    private static func benchmarkRows(_ points: [WireValue], plan: Plan, currency: String?) throws -> [WireObject] {
        var timed: [(time: Double, close: WireValue)] = []
        for point in points {
            let object = point.objectValue
            guard let time = object?["time"]?.numberValue, time.isFinite, abs(time) <= 8.64e15 else {
                throw Failure(message: "Invalid time value")
            }
            timed.append((time, object?["close"] ?? .null))
        }
        timed.sort { $0.time < $1.time }
        if timed.count > MAX_ROWS { throw Failure(message: "Benchmark exceeds source row limit") }
        // `new Date(time).toISOString().slice(0, 10)`: the UTC calendar day.
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.formatOptions = [.withFullDate]
        func day(_ time: Double) -> String {
            formatter.string(from: Date(timeIntervalSince1970: time / 1000))
        }
        let selected = timed.map { (date: day($0.time), close: $0.close) }.filter { point in
            (plan.from.map { point.date >= $0 } ?? true) && (plan.to.map { point.date <= $0 } ?? true)
        }
        var first: PrecisionDecimal?
        for point in selected where point.close != .null {
            let close = try toDecimal(point.close)
            if close.gt(.zero) {
                first = close
                break
            }
        }
        return try selected.map { point in
            var row = WireObject()
            row["date"] = .string(point.date)
            row["symbol"] = plan.symbol.map(WireValue.string) ?? .null
            row["currency"] = currency.map(WireValue.string) ?? .null
            if point.close == .null {
                row["close"] = .null
                row["return_pct"] = .null
            } else {
                let close = try toDecimal(point.close)
                row["close"] = .string(close.wireString)
                if let first {
                    row["return_pct"] = .string(
                        try close.dividedBy(first).minus(.one).times(PrecisionDecimal(100)).wireString)
                } else {
                    row["return_pct"] = .null
                }
            }
            return row
        }
    }

    /// `new Date().toISOString()`: the canonical instant cut to milliseconds.
    static func nowISO(_ session: BackendSession) -> String {
        let canonical = (try? SQLTimestamps.formatInstant(session.currentInstant())) ?? ""
        return SQLRow.isoMilliseconds(fromCanonical: canonical) ?? canonical
    }

    /// `/^[A-Za-z0-9_-]{8,128}$/`.
    static func matchesRequestId(_ value: String) -> Bool {
        value.count >= 8 && value.count <= 128
            && value.allSatisfy { ($0.isLetter && $0.isASCII) || ($0.isNumber && $0.isASCII) || $0 == "_" || $0 == "-" }  // lint:allow string-literal-compare the TypeScript service's own dataset, operator and field spellings
    }

    /// `^\d{4}-\d{2}-\d{2}$` plus the real calendar date it must name.
    private static func isValidDateText(_ date: String) -> Bool {
        guard date.count == 10, date.range(of: "^\\d{4}-\\d{2}-\\d{2}$", options: .regularExpression) != nil else {
            return false
        }
        guard let parsed = try? SQLTimestamps.parseDate(date) else { return false }
        return String(format: "%04lld-%02lld-%02lld", parsed.year, parsed.month, parsed.day) == date
    }

    /// `value || fallback` of a number: NaN, 0 (and absent) take the fallback.
    private static func nonZeroOr(_ value: Double?, _ fallback: Double) -> Double {
        guard let value, value.isFinite, value != 0 else { return fallback }
        return value
    }
}

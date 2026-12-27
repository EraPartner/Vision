import Foundation
import VisionNativeCore

/// `routes/belgianTax.ts`, `belgianTaxDashboard.ts`, `belgianPortfolioTax.ts` and the tax
/// services behind them (P22): the stateless household computation, the stored-settings
/// overview, the recorded-income dashboard and the portfolio tax dashboard. The pure
/// household engine, the settings hydration and the portfolio tax figures live in
/// `Tax/` (`BelgianTaxHousehold`, `BelgianTaxSettings`, `PortfolioTaxDashboard`,
/// `BelgianTaxDashboard`).
enum BelgianTaxArea {
    struct DashboardOptions {
        var year: Int?
        var currency: String
        var startDate: String?
        var endDate: String?
        var excludedCategoryIds: [Int]
        var excludedRecipientIds: [Int]
    }

    /// One portfolio transaction the tax figures convert, `DatedAmounts` of
    /// `transactionDateFx.ts`, with the investment the row belongs to.
    struct DatedTaxRow {
        var investmentId: Int  // lint:allow raw-id the transaction's investment target
        var type: String
        var date: String?
        // lint:allow double-money the TypeScript restates JavaScript numbers, not Money
        var amount: Double?
        // lint:allow double-money the TypeScript restates JavaScript numbers, not Money
        var taxes: Double?
        // lint:allow double-money the TypeScript restates JavaScript numbers, not Money
        var fees: Double?
        var currency: String?
        var rate: String?
        /// Whether a dividend's amount is before or after the withholding tax, when that is known.
        var dividendConvention: String?
        /// How the row's income reached the holding: `included_in_units` for income paid in units.
        var incomeRole: String?
    }

    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.GetBelgianTaxOverview.self) { request in
            let year = try overviewYear(request)
            return try await database.run { session in
                HandlerResult(data: try taxOverview(session, year: year))
            }
        }
        backend.serve(OpenAPIOperations.ComputeBelgianTax.self) { request in
            let household = try computeBody(try RequestBody.parseWire(request.body))
            return try compute(household)
        }
        backend.serve(OpenAPIOperations.GetBelgianTaxDashboard.self) { request in
            let options = try dashboardOptions(request)
            return try await database.run { session in
                HandlerResult(data: try taxDashboard(session, options: options))
            }
        }
        backend.serve(OpenAPIOperations.GetBelgianPortfolioTaxDashboard.self) { request in
            let (year, currency) = try portfolioOptions(request)
            return try await database.run { session in
                HandlerResult(
                    data: try portfolioTaxDashboard(session, year: year, currency: currency))
            }
        }
    }

    // MARK: - Query and body schemas

    /// `z.string().regex(/^\d{4}$/)`: the year field's pattern.
    private static func isYearText(_ text: String) -> Bool {
        text.utf8.count == 4 && text.utf8.allSatisfy { (48...57).contains($0) }
    }

    private static let yearPatternMessage = "Invalid string: must match pattern /^\\d{4}$/"

    /// The `year` query of the overview: absent or a four-digit string whose `Number` is an
    /// integer (always, for four digits), else the zod issues joined as `parseInput` answers.
    static func overviewYear(_ request: InProcessRequest) throws -> Int? {
        if let failure = yearFailure(request, bounds: false) {
            throw BackendHTTPError.validation(failure)
        }
        let values = AggregationsArea.queryValues(request, "year")
        guard let raw = values.first else { return nil }
        return Int(NumberText.fromString(raw))
    }

    /// The `year` field's issue text (the overview's plain pattern, the dashboard's bounds),
    /// nil when it parsed.
    private static func yearFailure(_ request: InProcessRequest, bounds: Bool) -> String? {
        let values = AggregationsArea.queryValues(request, "year")
        guard let raw = values.first else { return nil }
        guard values.count == 1 else {
            return "year: Invalid input: expected string, received array"
        }
        guard isYearText(raw) else { return "year: \(yearPatternMessage)" }
        if bounds {
            let year = NumberText.fromString(raw)
            if year < 1900 { return "year: Too small: expected number to be >=1900" }
            if year > 2200 { return "year: Too big: expected number to be <=2200" }
        }
        return nil
    }

    /// The dashboard's `currency`: absent defaults to EUR, three ASCII letters, upper-cased.
    private static func currencyValue(_ request: InProcessRequest, issues: inout [String]) -> String {
        let values = AggregationsArea.queryValues(request, "currency")
        guard let raw = values.first else { return "EUR" }
        guard values.count == 1 else {
            issues.append("currency: Invalid input: expected string, received array")
            return "EUR"
        }
        guard raw.utf8.count == 3,
            raw.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) })
        else {
            issues.append("currency: Invalid string: must match pattern /^[A-Za-z]{3}$/")
            return "EUR"
        }
        return raw.uppercased()
    }

    /// `ids(raw, name)` over the loose schema's passthrough: absent or empty is no exclusion,
    /// a scalar or an array of int4 ids, a bad element rejecting the whole request.
    private static func idList(_ request: InProcessRequest, _ name: String) throws -> [Int] {
        let values = AggregationsArea.queryValues(request, name)
        if values.isEmpty || values == [""] { return [] }
        var ids: [Int] = []
        for value in values {
            guard let id = RequestID.valid(.string(value)), let exact = Int(exactly: id) else {
                throw BackendHTTPError.validation("\(name) contains invalid value: \(value)")
            }
            ids.append(exact)
        }
        return ids
    }

    /// The dashboard's own date bounds: `validateDateString` (Bun's `new Date` rolls a
    /// day 1..31 of a real month) then `ymdToEpochDay`'s calendar check.
    private static func dateBound(_ values: [String], _ name: String, issues: inout [String]) -> String? {
        guard let raw = values.first else { return nil }
        guard values.count == 1, TransactionsArea.isYmdShape(raw) || raw.isEmpty else {
            if !raw.isEmpty || values.count > 1 { issues.append("\(name) must be in YYYY-MM-DD format") }
            return nil
        }
        guard !raw.isEmpty else { return nil }
        guard SavedChartsArea.dateIsValid(.string(raw)) else {
            issues.append("\(name) is not a valid date")
            return nil
        }
        guard (try? CalendarDays.epochDay(raw)) != nil else {
            issues.append("Date bounds must be valid calendar dates")
            return nil
        }
        return raw
    }

    /// `parseAggregationDateRange` plus the calendar check of the route, over the resolved
    /// bounds; the retired `start`/`end` aliases reject first.
    static func dashboardRange(
        _ request: InProcessRequest, issues: inout [String]
    ) -> (startDate: String?, endDate: String?) {
        if !AggregationsArea.queryValues(request, "start").isEmpty
            || !AggregationsArea.queryValues(request, "end").isEmpty
        {
            issues.append("Use \"start_date\" and \"end_date\"; \"start\" and \"end\" are no longer supported")
        }
        let startDate = dateBound(
            AggregationsArea.queryValues(request, "start_date"), "start_date", issues: &issues)
        let endDate = dateBound(
            AggregationsArea.queryValues(request, "end_date"), "end_date", issues: &issues)
        if let startDate, let endDate,
            endDate.utf16.lexicographicallyPrecedes(startDate.utf16)
        {
            issues.append("start_date must not be after end_date")
        }
        return (startDate, endDate)
    }

    /// `parseInput(schema, req.query)` of the dashboard route: the year and currency issues
    /// first (schema order), then the date range, then the excluded ids.
    static func dashboardOptions(_ request: InProcessRequest) throws -> DashboardOptions {
        var issues: [String] = []
        var year: Int?
        if let failure = yearFailure(request, bounds: true) {
            issues.append(failure)
        } else {
            year = AggregationsArea.queryValues(request, "year").first.map { Int(NumberText.fromString($0)) }
        }
        let currency = currencyValue(request, issues: &issues)
        // `parseInput` throws the schema's issues before the range and id checks run.
        guard issues.isEmpty else { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
        let (startDate, endDate) = dashboardRange(request, issues: &issues)
        guard issues.isEmpty else { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
        return DashboardOptions(
            year: year,
            currency: currency,
            startDate: startDate,
            endDate: endDate,
            excludedCategoryIds: try idList(request, "excluded_category_ids"),
            excludedRecipientIds: try idList(request, "excluded_recipient_ids"))
    }

    /// The portfolio dashboard's query: the same year bound and currency, no range or ids.
    static func portfolioOptions(_ request: InProcessRequest) throws -> (year: Int?, currency: String) {
        var issues: [String] = []
        var year: Int?
        if let failure = yearFailure(request, bounds: true) {
            issues.append(failure)
        } else {
            year = AggregationsArea.queryValues(request, "year").first.map { Int(NumberText.fromString($0)) }
        }
        let currency = currencyValue(request, issues: &issues)
        guard issues.isEmpty else { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
        return (year, currency)
    }

    /// `computationSchema`: `z.strictObject({ household })` around the settings value schema,
    /// with `parseInput`'s joined issue paths.
    static func computeBody(_ body: WireValue?) throws -> WireObject {
        guard let body else {
            throw BackendHTTPError.validation("household: Invalid input: expected object, received undefined")
        }
        switch ValidationSchema.strictObject([("household", SettingSchemas.belgianTaxHouseholdV2)]).parse(body) {
        case .success(let value):
            guard case .object(let outer)? = value, case .object(let household)? = outer["household"]
            else {
                throw BackendHTTPError.validation(
                    "household: Invalid input: expected object, received undefined")
            }
            return household
        case .failure(let failure):
            throw BackendHTTPError.validation(failure.message)
        }
    }

    // MARK: - The services

    /// A NUMERIC column's text as `Number` of the driver's string, with null/empty as 0.
    // lint:allow double-money `Number` of the driver's text, the TypeScript tax figures are numbers
    private static func number(_ text: String?) -> Double {
        guard let text, !text.isEmpty else { return 0 }
        return (try? PrecisionDecimal.from(text))?.toNumber ?? 0
    }

    /// An envelope's JSONValue as the WireObject the tax engine reads.
    private static func toWireObject(_ value: JSONValue) throws -> WireObject {
        guard let object = WireValue(from: value).objectValue else {
            throw BelgianTaxError.malformed("overview")
        }
        return object
    }

    typealias Settings = (settings: WireObject, expected: WireObject)

    /// The portfolio tax page's stored adjustments and classifications.
    private static let portfolioSettingKeys = ["portfolio_tax_adjustments_v1", "portfolio_tax_classifications_v1"]

    /// `settingsRepository.getAllWithBaselines`: the settings and their CAS baselines from
    /// one read, exactly as `GET /api/settings?with_baselines=true` answers them, for the keys
    /// the tax reads use.
    static func settingsWithBaselines(_ session: BackendSession) throws -> Settings {
        let keys = HouseholdTaxSettings.overviewKeys + portfolioSettingKeys
        guard let outer = try SettingsArea.list(session, withBaselines: true, keys: keys).objectValue,
            let settings = outer["settings"]?.objectValue, let expected = outer["expected"]?.objectValue
        else { throw BelgianTaxError.malformed("settings") }
        return (settings, expected)
    }

    /// `getTaxOverview`: `buildTaxOverview` over the stored settings.
    static func taxOverview(
        _ session: BackendSession, year: Int?, stored: Settings? = nil
    ) throws -> JSONValue {
        let (settings, expected) = try stored ?? settingsWithBaselines(session)
        return try HouseholdTaxSettings.overview(
            // lint:allow double-money a tax year, the engine's JavaScript number
            settings: settings, expected: expected, requestedYear: year.map(Double.init)
        ).envelopeValue
    }

    /// `POST /compute`: the stateless preview of an unsaved household.
    static func compute(_ household: WireObject) throws -> Answer<OpenAPI.BelgianTaxComputation> {
        let model = TaxHousehold(household)
        let result = try HouseholdTax.compute(model)
        let calculation = BelgianTaxCalculation(result, model)
        return Answer(
            value: OpenAPI.BelgianTaxComputation(
                result: try result.screenValue(), calculation: try calculation.screenValue()),
            data: WireValue.object(
                WireObject([("result", result.jsonValue), ("calculation", calculation.jsonValue)])
            ).envelopeValue)
    }

    /// `convertCodeAtLatestRates` over the latest stored rates, the two routes' converter.
    private static func latestRateConverter(
        _ session: BackendSession, target: String
    ) throws -> BelgianTaxDashboard.MaybeConvert {
        let latest = try AccountsArea.latestRatesToEur(session)
        return { amount, source in
            let from = AccountsArea.storedCurrencyCode(source)
            let to = AccountsArea.storedCurrencyCode(target)
            if from == to { return amount }
            guard let converted = (try? AccountsArea.convert(
                PrecisionDecimal(amount), from: from, to: to, rates: latest)) ?? nil
            else { return nil }
            return converted.toNumber
        }
    }

    /// `getTaxDashboard`: the overview, the monthly summary, the category pivot and the
    /// restated portfolio transactions in one read, through the pure dashboard builder.
    static func taxDashboard(_ session: BackendSession, options: DashboardOptions) throws -> JSONValue {
        let currency = options.currency
        let today = session.today()
        let overviewObject = try Self.toWireObject(taxOverview(session, year: options.year))
        // Every year on the charts is a whole year: from 1 January of the viewed year, or of the
        // year 23 months back when that is earlier.
        let firstYear = min(
            Int(overviewObject["year"]?.wireNumber ?? 9999), Int(firstOfMonthYmd(today, -23).prefix(4)) ?? 9999)
        let startDate = options.startDate ?? String(format: "%04d-01-01", firstYear)
        let endDate = options.endDate ?? today
        var queryItems: [URLQueryItem] = [
            URLQueryItem(name: "target_currency", value: currency),
            URLQueryItem(name: "start_date", value: startDate),
            URLQueryItem(name: "end_date", value: endDate),
        ]
        // One query item per id, as the aggregation reads parse them: a comma-joined value
        // refused two or more exclusions of the same kind (Astra audit-102 #43).
        for id in options.excludedCategoryIds {
            queryItems.append(URLQueryItem(name: "excluded_category_ids", value: String(id)))
        }
        for id in options.excludedRecipientIds {
            queryItems.append(URLQueryItem(name: "excluded_recipient_ids", value: String(id)))
        }
        let request = InProcessRequest(
            operationId: "getBelgianTaxDashboard", method: .get, pathParameters: [:],
            queryItems: queryItems, headers: [:], body: nil)

        let monthly = try AggregationsArea.monthlySummaryData(session, request: request).json
        // Without income sources the dashboard reads nothing from the pivot (consolidated-95 #90).
        let pivot =
            try BelgianTaxDashboard.readsPivot(overview: overviewObject)
            ? AggregationsArea.categoryPivotData(session, request: request, withUncategorised: false).json : WireObject()

        // One pseudo-investment over every portfolio transaction (`getRowsForPortfolioMath`
        // with `activeInvestmentsOnly: false`), restated at its own date's rate.
        var dated: [DatedTaxRow] = []
        for row in try PortfolioSummaryService.mathRows(session, activeOnly: false) {
            let rateText = row.fxRateToEur
            let stamped = rateText.map { NumberText.fromString($0) }
            dated.append(
                DatedTaxRow(
                    investmentId: 0, type: row.type, date: row.date.isEmpty ? nil : row.date,
                    amount: number(row.amount), taxes: number(row.taxes), fees: number(row.fees),
                    currency: row.currency,
                    rate: stamped?.isFinite == true ? rateText : nil))
        }
        let restated = try restateAtTransactionDateRates(session, dated, target: currency)
        var investment = WireObject()
        investment["id"] = .number(0)
        investment["assetClass"] = .string("recorded")
        investment["transactions"] = .array(
            restated.map { row in
                var json = WireObject()
                json["type"] = .string(row.type)
                json["date"] = row.date.map(WireValue.string) ?? .null
                json["amount"] = row.amount.map(TaxJSON.number) ?? .null
                json["taxes"] = TaxJSON.number(row.taxes ?? 0)
                json["fees"] = TaxJSON.number(row.fees ?? 0)
                json["currency"] = .string(row.currency ?? "EUR")
                return .object(json)
            })
        let monthlyUnconverted = (
            count: monthly["unconverted_count"]?.wireNumber ?? 0,
            currencies: (monthly["unconverted_currencies"]?.arrayValue ?? []).compactMap(\.stringValue)
        )
        return try BelgianTaxDashboard.build(
            overview: overviewObject,
            months: (monthly["months"]?.arrayValue ?? []).compactMap { $0.objectValue },
            pivot: pivot,
            investments: [investment],
            convert: try latestRateConverter(session, target: currency),
            currency: currency,
            monthlyUnconverted: monthlyUnconverted, endDate: endDate
        ).envelopeValue
    }

    /// `restateAtTransactionDateRates`: amount, taxes and fees at the rate of the
    /// transaction's own date — the row's stamped `fx_rate_to_eur`, else the stored rate on
    /// or before its date. A row without a dated rate keeps its own currency.
    static func restateAtTransactionDateRates(
        _ session: BackendSession, _ rows: [DatedTaxRow], target: String
    ) throws -> [DatedTaxRow] {
        let to = AccountsArea.storedCurrencyCode(target)
        func currencyOf(_ row: DatedTaxRow) -> String {
            AccountsArea.storedCurrencyCode(row.currency)
        }
        let foreign = rows.filter { currencyOf($0) != to }
        if foreign.isEmpty { return rows }
        var currencies = Set(foreign.map(currencyOf))
        currencies.insert(to)
        let index = try PricesArea.historicalRateIndex(session, currencies: Array(currencies))
        return try rows.map { row in
            let from = currencyOf(row)
            if from == to || row.date == nil { return row }
            let day = String(row.date?.prefix(10) ?? "")
            let stamped = row.rate.map { NumberText.fromString($0) }
            // lint:allow double-money an exchange rate, the TypeScript's `Number`
            let rateFrom: Double?
            if from == "EUR" {  // lint:allow string-literal-compare the fixed base currency of the FX index
                rateFrom = 1
            } else if let stamped, stamped.isFinite, stamped > 0 {
                rateFrom = stamped
            } else {
                rateFrom = PricesArea.findRate(index, from, day)
            }
            let rateTo = to == "EUR" ? 1 : PricesArea.findRate(index, to, day)  // lint:allow string-literal-compare the fixed base currency of the FX index
            guard let rateFrom, let rateTo, rateTo > 0 else { return row }
            let multiplier = try PrecisionDecimal(rateFrom).dividedBy(PrecisionDecimal(rateTo))
            // lint:allow double-money the TypeScript multiplies JavaScript numbers
            func restate(_ value: Double?) throws -> Double? {
                try value.map { try PrecisionDecimal($0).times(multiplier).toNumber }
            }
            var restated = row
            restated.amount = try restate(row.amount)
            restated.taxes = try restate(row.taxes)
            restated.fees = try restate(row.fees)
            restated.currency = to
            return restated
        }
    }

    /// `getPortfolioTaxDashboard`: the canonical summary's realized gains per tax year, the
    /// recorded costs restated at their transaction dates, and the stored adjustments.
    static func portfolioTaxDashboard(
        _ session: BackendSession, year: Int?, currency: String
    ) throws -> JSONValue {
        let target = AccountsArea.storedCurrencyCode(currency)
        let stored = try settingsWithBaselines(session)
        let overviewObject = try Self.toWireObject(taxOverview(session, year: year, stored: stored))
        let overviewYear = Int(overviewObject["year"]?.wireNumber ?? 0)

        // `getPortfolioSummary(target, { activeInvestmentsOnly: false, throughDate })` twice:
        // the tax year's realized gain is the lifetime figure through its end minus the one
        // through the previous year's end (ADR-240).
        // The replays share one read of the rows (consolidated-95 #4).
        let inputs = try PortfolioSummaryResponse.inputs(
            session, target: target, activeInvestmentsOnly: false, cutoff: nil)
        // Two dates that take the same rows replay to the same figures.
        let dates = inputs.txnRows.map { String($0.date.prefix(10)) }
        var replays: [Int: PortfolioSummaryResponse.Result] = [:]
        func summary(through: String?) throws -> PortfolioSummaryResponse.Result {
            let cutoff = through ?? session.today()
            let taken = dates.count { $0 <= cutoff }
            if let replay = replays[taken] { return replay }
            let replay = try PortfolioSummaryResponse.build(
                session, target: target, activeInvestmentsOnly: false, throughDate: cutoff, figuresOnly: true,
                inputs: inputs)
            replays[taken] = replay
            return replay
        }
        // `holdings`: the current summary, whatever the tax year; only its realized gain is
        // replaced by the year's.
        let holdings = try summary(through: nil)
        let through = try summary(through: "\(overviewYear)-12-31")
        let before = try summary(through: "\(overviewYear - 1)-12-31")
        // lint:allow double-money the summary's realized gain, a JavaScript number
        var earlier: [Int: Double] = [:]  // lint:allow raw-id investment ids
        for investment in before.summaries { earlier[investment.id] = investment.realizedGain }
        // lint:allow double-money the summary's realized gain, a JavaScript number
        var realizedInYear: [Int: Double] = [:]  // lint:allow raw-id investment ids
        for investment in through.summaries {
            let delta = try PrecisionDecimal(investment.realizedGain)
                .minus(PrecisionDecimal(earlier[investment.id] ?? 0))
                .toDecimalPlaces(2, .halfEven).toNumber
            realizedInYear[investment.id] = delta
        }
        var canonical: [Int: PortfolioSummaryResponse.Summary] = [:]  // lint:allow raw-id investment ids
        for investment in holdings.summaries { canonical[investment.id] = investment }

        // `investmentRepository.getAllWithCount({ limit: 500, offset: 0, active: false })`:
        // `active` is falsy, so the first 500 rows carry no activity filter at all.
        var metadata: [(id: Int, assetClass: String)] = []  // lint:allow raw-id investment ids
        for row in try session.rows(
            "SELECT i.id, i.asset_class FROM investments AS i ORDER BY i.name ASC LIMIT 500 OFFSET 0")
        {
            metadata.append((try row.integerId("id"), try row.optionalText("asset_class") ?? "unspecified"))
        }

        // The year's transaction rows of the listed investments, restated at their own dates'
        // rates; no figure of the page reads another year's.
        var dated: [DatedTaxRow] = []
        if !metadata.isEmpty {
            // lint:allow double-money the ids bound into json_each, not Money
        let ids = WireValue.array(metadata.map { .number(Double($0.id)) }).jsonText
            let rows = try session.rows(
                """
                SELECT pt.investment_id, pt.type, to_char(pt.date, 'YYYY-MM-DD') AS date, pt.amount,
                       pt.taxes, pt.fees, COALESCE(pt.currency, i.currency, 'EUR') AS currency,
                       pt.fx_rate_to_eur, pt.dividend_amount_convention, pt.income_recognition_role
                FROM portfolio_transactions AS pt
                JOIN investments AS i ON i.id = pt.investment_id
                WHERE pt.investment_id IN (SELECT value FROM json_each(?)) AND pt.date BETWEEN ? AND ?
                ORDER BY pt.date DESC, pt.id DESC
                """,
                [.text(ids), .text("\(overviewYear)-01-01"), .text("\(overviewYear)-12-31")])
            for row in rows {
                let rateText = try row.optionalText("fx_rate_to_eur")
                let stamped = rateText.map { NumberText.fromString($0) }
                dated.append(
                    DatedTaxRow(
                        investmentId: try row.integerId("investment_id"), type: try row.text("type"),
                        date: try row.optionalText("date"), amount: number(try row.optionalText("amount")),
                        taxes: number(try row.optionalText("taxes")), fees: number(try row.optionalText("fees")),
                        currency: try row.optionalText("currency"),
                        rate: stamped?.isFinite == true ? rateText : nil,
                        dividendConvention: try row.optionalText("dividend_amount_convention"),
                        incomeRole: try row.optionalText("income_recognition_role")))
            }
        }
        let restated = try restateAtTransactionDateRates(session, dated, target: target)
        var transactionsByInvestment: [Int: [DatedTaxRow]] = [:]  // lint:allow raw-id investment ids
        for row in restated { transactionsByInvestment[row.investmentId, default: []].append(row) }

        var summaries: [WireObject] = []
        for investment in metadata {
            guard let summary = canonical[investment.id] else {
                throw BackendHTTPError(
                    status: 500, code: "INTERNAL_ERROR",
                    message: "Portfolio tax summary missing for listed investment")
            }
            var json = WireObject()
            for (key, value) in try summary.json { json[key] = WireValue(from: value) }
            json["realizedGain"] = TaxJSON.number(realizedInYear[investment.id] ?? 0)
            json["assetClass"] = .string(investment.assetClass)
            json["transactions"] = .array(
                (transactionsByInvestment[investment.id] ?? []).map { row in
                    var transaction = WireObject()
                    transaction["type"] = .string(row.type)
                    transaction["date"] = row.date.map(WireValue.string) ?? .null
                    transaction["amount"] = row.amount.map(TaxJSON.number) ?? .null
                    transaction["taxes"] = TaxJSON.number(row.taxes ?? 0)
                    transaction["fees"] = TaxJSON.number(row.fees ?? 0)
                    transaction["currency"] = row.currency.map(WireValue.string) ?? .null
                    transaction["dividend_amount_convention"] = row.dividendConvention.map(WireValue.string)
                    transaction["income_recognition_role"] = row.incomeRole.map(WireValue.string)
                    return .object(transaction)
                })
            summaries.append(json)
        }

        guard let calculation = overviewObject["calculation"]?.objectValue,
            let totalPIT = calculation["totalPIT"]?.wireNumber, totalPIT.isFinite
        else {
            throw BackendHTTPError(
                status: 500, code: "INTERNAL_ERROR",
                message: "Portfolio tax overview has no valid PIT calculation")
        }
        let (settings, expected) = stored
        let projected = try HouseholdMigration.project(
            overviewObject["household"]?.objectValue ?? WireObject(),
            jointFiling: HouseholdTaxSettings.filesJointly)
        let filingStatus = projected["filingStatus"]?.stringValue ?? "single"
        let live = try HouseholdMigration.project(
            overviewObject["liveHousehold"]?.objectValue ?? WireObject(),
            jointFiling: HouseholdTaxSettings.filesJointly)
        let hasProfile =
            live.flag("profileConfigured")
            || (live["grossAnnualIncome"]?.wireNumber ?? 0) > 0
        let dashboard = try PortfolioTaxDashboard.build(
            // lint:allow double-money a tax year and the engine's PIT, JavaScript numbers
            summaries: summaries, year: Double(overviewYear), currency: target, totalPIT: totalPIT,
            filingStatus: filingStatus, hasProfile: hasProfile,
            adjustments: settings["portfolio_tax_adjustments_v1"],
            classifications: settings["portfolio_tax_classifications_v1"],
            convert: try latestRateConverter(session, target: target))
        guard let fields = dashboard.objectValue else {
            throw BelgianTaxError.malformed("portfolio dashboard")
        }
        var body = fields
        body["records"] = WireValue.array(
            portfolioSettingKeys.map { key -> WireValue in
                WireValue.object(
                    WireObject([
                        ("key", .string(key)),
                        ("value", settings[key] ?? .null),
                        ("expected", expected[key] ?? .object(WireObject([("exists", .bool(false))]))),
                    ]))
            })
        return WireValue.object(body).envelopeValue
    }

    /// `firstOfMonthYmd(today, -23)`: the first day of the month `months` back.
    static func firstOfMonthYmd(_ ymd: String, _ months: Int) -> String {
        guard ymd.count >= 7, let year = Int(ymd.prefix(4)), let month = Int(ymd.dropFirst(5).prefix(2))
        else { return ymd }
        let total = year * 12 + (month - 1) + months
        // lint:allow double-money month arithmetic, not Money
        let targetYear = Int((Double(total) / 12).rounded(.down))
        let targetMonth = total - targetYear * 12 + 1
        return String(format: "%04d-%02d-01", targetYear, targetMonth)
    }
}

extension WireValue {
    fileprivate init(from value: JSONValue) {
        switch value {
        case .null: self = .null
        case .bool(let flag): self = .bool(flag)
        case .int(let number):
            // lint:allow double-money the envelope's number, not Money
            self = .number(Double(number))
        case .double(let number): self = .number(number)
        case .string(let text): self = .string(text)
        case .array(let items): self = .array(items.map(WireValue.init(from:)))
        case .object(let object):
            var out = WireObject()
            for (key, item) in object { out[key] = WireValue(from: item) }
            self = .object(out)
        }
    }
}

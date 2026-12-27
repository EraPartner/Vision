import Foundation
import VisionNativeCore

/// The whole `getPortfolioSummary` response of `services/portfolio/portfolioSummaryService.ts`
/// (P19): every investment summary in the target currency, the totals, the per-account
/// partitions, the asset class and group totals (`portfolioAssetClassTotals.ts`), the archived
/// in-kind income, the brokerage cash fees and, for `active=false`, the archived presentation
/// (`archivedPortfolioPresentation.ts`). Money is summed in decimal.js and emitted as the
/// JavaScript number of its banker's-rounded value, as the TypeScript does.
enum PortfolioSummaryResponse {
    // MARK: - Number helpers

    /// `roundMoney(value, places)`: banker's rounding, then `toNumber()`.
    static func round(_ value: PrecisionDecimal, _ places: Int = 2) -> Double {
        value.toDecimalPlaces(places, .halfEven).toNumber
    }

    /// `toDecimal(number)`: decimal.js reads a number through its shortest JavaScript text.
    static func decimal(_ value: Double) -> PrecisionDecimal {
        guard value.isFinite else { return .zero }
        return (try? PrecisionDecimal(value)) ?? .zero
    }

    /// `toDecimal(text)` of a NUMERIC column (`null`/empty is 0).
    static func decimal(_ text: String?) -> PrecisionDecimal {
        guard let text, !text.isEmpty else { return .zero }
        return (try? PrecisionDecimal.from(text)) ?? .zero
    }

    /// `addAll(numbers)`.
    static func addAll(_ values: [Double]) -> PrecisionDecimal {
        values.reduce(PrecisionDecimal.zero) { $0.plus(decimal($1)) }
    }

    /// `nanToZero(Number(text))`.
    static func numberOrZero(_ text: String?) -> Double {
        guard let text else { return 0 }
        let value = NumberText.fromString(text)
        return value.isNaN ? 0 : value
    }

    static func json(_ value: Double) -> JSONValue { InfoArea.number(value) }

    static func optionalText(_ text: String?) -> JSONValue { text.map(JSONValue.string) ?? .null }

    /// A stable sort, as `Array.prototype.sort` is.
    static func stableSorted<T>(_ items: [T], by before: (T, T) -> Bool) -> [T] {
        items.enumerated().sorted { left, right in
            if before(left.element, right.element) { return true }
            if before(right.element, left.element) { return false }
            return left.offset < right.offset
        }.map(\.element)
    }

    // MARK: - Shapes

    /// One `AccountContribution`: unrounded decimals in the target currency.
    struct Contribution {
        var accountId: Double?
        var contributionKind: String
        var oversold: Bool
        var currentValue: PrecisionDecimal
        var totalInvested: PrecisionDecimal
        var realizedGain: PrecisionDecimal
        var unrealizedGain: PrecisionDecimal
        var gainLoss: PrecisionDecimal
    }

    /// The emitted figures of one investment summary the totals and other routes read.
    struct Summary {
        var id: Int  // lint:allow raw-id `investments.id`, the summary's identity field
        var isActive: Bool
        var assetClass: String
        var originalCurrency: String  // lint:allow raw-currency the stored investment code, emitted as is
        var currentValue: Double
        /// `unroundedCurrentValue`, zero without a valuation: what the broker split adds up to.
        var exactCurrentValue = PrecisionDecimal.zero
        var totalInvested: Double
        var totalBuyCost: Double
        var gainLoss: Double
        var gainLossPercent: Double
        var realizedGain: Double
        var unrealizedGain: Double
        var totalGain: Double
        /// A unit-based holding with units but no stored quote: its value and returns are
        /// unknown, so totals leave it out (Astra audit-102 #31; Tor, 2026-12-13). Swift only.
        var valuationUnavailable = false
        var totalIncome: Double
        var totalDividends: Double
        var totalInKindIncome: Double
        var totalFees: Double
        var totalTaxes: Double
        var assetGain: Double
        var fxGain: Double
        var nativeCurrentValue: Double
        var feesAndTaxes: Double
        var totalAppreciation: Double
        var propertyReturn: Double
        var accruedInterest: Double
        var projectedAnnualInterest: Double
        var interestRate: Double
        var monthlyRent: Double?
        var usedFallbackRate: Bool
        var json: [String: JSONValue]
    }

    struct Result {
        var currency: String
        var summaries: [Summary]
        var totals: [String: JSONValue]
        var totalPortfolioValue: Double
        var byAccount: [[String: JSONValue]]
        /// `brokerSnapshotParity`: the unrounded value of the holdings, and of their account parts.
        var exactValue: PrecisionDecimal
        var exactAccountValue: PrecisionDecimal
        var json: [String: JSONValue]
    }

    // MARK: - getPortfolioSummary

    /// The rows one or more replays read, the transactions annotated with their FX.
    struct Inputs {
        let target: String
        let activeInvestmentsOnly: Bool
        let investmentRows: [SQLRow]
        let txnRows: [PortfolioSummaryService.MathRow]
        let multipliers: [String: Double]
        let unavailable: Set<String>
        let latestRates: [String: PrecisionDecimal]
    }

    /// The replay's rows. A `cutoff` leaves out the later transactions; without one the inputs
    /// serve a replay through any date, as each row's annotation reads only its own date.
    static func inputs(
        _ session: BackendSession, target targetCurrency: String,  // lint:allow raw-currency the normalized query currency of the route
        activeInvestmentsOnly: Bool, cutoff: String?
    ) throws -> Inputs {
        let target = (targetCurrency.isEmpty ? "EUR" : targetCurrency).uppercased()
        let investmentRows = try PortfolioSummaryService.investments(session, activeOnly: activeInvestmentsOnly)
        var txnRows = try PortfolioSummaryService.mathRows(session, activeOnly: activeInvestmentsOnly)
        if let cutoff { txnRows = txnRows.filter { String($0.date.prefix(10)) <= cutoff } }

        var investmentCurrency: [Int: String] = [:]  // lint:allow raw-id investment ids
        var currencies: [String] = []
        for row in investmentRows {
            let code = AccountsArea.storedCurrencyCode(try row.optionalText("currency"))
            investmentCurrency[try row.integerId("id")] = code
            if !currencies.contains(code) { currencies.append(code) }
        }
        for row in txnRows {
            let code = AccountsArea.storedCurrencyCode(row.currency)
            if !currencies.contains(code) { currencies.append(code) }
        }
        let latestRates = try AccountsArea.latestRatesToEur(session)
        let (multipliers, unavailable) = latestMultipliers(currencies, target, latestRates)
        let index = try PricesArea.historicalRateIndex(session, currencies: currencies + [target])
        PortfolioSummaryService.annotate(
            &txnRows, investmentCurrency: investmentCurrency, target: target, index: index,
            multipliers: multipliers)
        return Inputs(
            target: target, activeInvestmentsOnly: activeInvestmentsOnly, investmentRows: investmentRows,
            txnRows: txnRows, multipliers: multipliers, unavailable: unavailable, latestRates: latestRates)
    }

    /// The current summary of the active holdings, which the summary, performance, net-worth and
    /// account-total reads of one screen share while nothing is written (consolidated-95 #2).
    /// Without caches, only the figures.
    static func active(
        _ session: BackendSession, target: String, caches: BackendResponseCaches?  // lint:allow raw-currency the normalized query currency of the route
    ) throws -> Result {
        guard let caches else { return try build(session, target: target, figuresOnly: true) }
        return try caches.activePortfolio.resolve(
            key: "\(target):\(session.today())", ttlMs: 60_000,
            nowMs: session.currentInstant().ms, stamp: session.changeStamp()
        ) { try build(session, target: target) }
    }

    /// `figuresOnly` leaves out what only the summary route shows: the response body, the
    /// account and group totals, the archived income and the brokerage cash fees
    /// (consolidated-95 #70). `inputs` are rows a caller already read for several replays.
    static func build(
        _ session: BackendSession, target targetCurrency: String = "EUR",  // lint:allow raw-currency the normalized query currency of the route
        activeInvestmentsOnly: Bool = true, includeArchivedPresentation: Bool = false,
        throughDate: String? = nil, figuresOnly: Bool = false, inputs shared: Inputs? = nil
    ) throws -> Result {
        let method = try PortfolioSummaryService.costBasisMethod(session)
        let todayYmd = session.today()
        // `throughDate`: only transactions on or before this day replay (the tax dashboard's
        // realized-gain-per-year reads use it); the filter runs before anything derives from
        // the rows, as the TypeScript's `includedTxnRows` does.
        // Without one, today: a purchase dated in the future is not in today's holdings (Astra
        // audit-102 #34). Swift only.
        let cutoff = throughDate ?? todayYmd
        let inputs = try shared ?? Self.inputs(
            session, target: targetCurrency, activeInvestmentsOnly: activeInvestmentsOnly, cutoff: cutoff)
        let target = inputs.target
        let investmentRows = inputs.investmentRows
        let txnRows = shared == nil
            ? inputs.txnRows : inputs.txnRows.filter { String($0.date.prefix(10)) <= cutoff }
        let (multipliers, unavailable, latestRates) = (inputs.multipliers, inputs.unavailable, inputs.latestRates)

        var byInvestment: [Int: [PortfolioSummaryService.MathRow]] = [:]  // lint:allow raw-id investment ids
        for row in txnRows { byInvestment[row.investmentId, default: []].append(row) }

        var summaries: [Summary] = []
        var contributions: [Contribution] = []
        for row in investmentRows {
            let id = try row.integerId("id")
            let built = try summary(
                session, row, byInvestment[id] ?? [], target: target, multipliers: multipliers,
                method: method, todayYmd: todayYmd, latestRates: latestRates, unavailable: unavailable)
            summaries.append(built.summary)
            contributions.append(contentsOf: built.contributions)
        }

        let totals = aggregateTotals(summaries)
        let byAccount = aggregateByAccount(contributions)
        let exactValue = summaries.reduce(PrecisionDecimal.zero) { $0.plus($1.exactCurrentValue) }
        let exactAccountValue = contributions.reduce(PrecisionDecimal.zero) { $0.plus($1.currentValue) }
        if figuresOnly {
            return Result(
                currency: target, summaries: summaries, totals: totals,
                totalPortfolioValue: totals["totalPortfolioValue"].flatMap(numberOf) ?? 0,
                byAccount: byAccount, exactValue: exactValue, exactAccountValue: exactAccountValue, json: [:])
        }

        var activeIds = Set<Int>()  // lint:allow raw-id investment ids
        for summary in summaries where summary.isActive { activeIds.insert(summary.id) }
        let firstInvestmentDate = txnRows
            .filter {
                activeIds.contains($0.investmentId) && $0.type != "asset_transfer"  // lint:allow string-literal-compare the event types of the TypeScript filter
                    && $0.type != "asset_adjustment"  // lint:allow string-literal-compare the event types of the TypeScript filter
            }
            .map { String($0.date.prefix(10)) }
            .min()
        let accountTotals = aggregateAccountTotals(contributions)

        var archivedInKindIncome: [JSONValue] = []
        if activeInvestmentsOnly {
            archivedInKindIncome = try archivedIncome(session, target: target, latestRates: latestRates)
        } else {
            for summary in summaries where !summary.isActive {
                archivedInKindIncome.append(.object([
                    "id": .int(summary.id), "totalInKindIncome": json(summary.totalInKindIncome),
                ]))
            }
        }

        let totalGainLoss = totals["totalGainLoss"].flatMap(numberOf) ?? 0
        let fees = try brokerageCashFees(
            session, target: target, throughDate: throughDate ?? todayYmd, investmentGain: totalGainLoss)

        let canonicalNow = try SQLTimestamps.formatInstant(session.currentInstant())
        var body: [String: JSONValue] = [
            "currency": .string(target),
            "computed_at": .string(SQLRow.isoMilliseconds(fromCanonical: canonicalNow) ?? canonicalNow),
            "totals": .object(totals),
            "summaries": .array(summaries.map { .object($0.json) }),
            "byAccount": .array(byAccount.map(JSONValue.object)),
            "accountTotals": .array(accountTotals.map(JSONValue.object)),
            "byAssetClass": .array(assetClassTotals(summaries).map(JSONValue.object)),
            "byAssetGroup": .array(assetGroupTotals(summaries).map(JSONValue.object)),
            "archivedInKindIncome": .array(archivedInKindIncome),
            "brokerageCashFees": .object(fees),
        ]
        if let firstInvestmentDate { body["firstInvestmentDate"] = .string(firstInvestmentDate) }
        if includeArchivedPresentation {
            let archivedOrdinaryRows = txnRows.filter {
                $0.type != "asset_transfer" && $0.type != "asset_adjustment"  // lint:allow string-literal-compare the event types of the TypeScript filter
            }
            body["archivedPresentation"] = .array(
                try archivedPresentation(
                    investmentRows, archivedOrdinaryRows, summaries, multipliers: multipliers,
                    unavailable: unavailable, method: method, todayYmd: todayYmd
                ).map(JSONValue.object))
        }
        return Result(
            currency: target, summaries: summaries, totals: totals,
            totalPortfolioValue: totals["totalPortfolioValue"].flatMap(numberOf) ?? 0,
            byAccount: byAccount, exactValue: exactValue, exactAccountValue: exactAccountValue, json: body)
    }

    /// A JSON number's value.
    static func numberOf(_ value: JSONValue) -> Double? {
        switch value {
        case .int(let number): return Double(number)
        case .double(let number): return number
        default: return nil
        }
    }

    /// `latestMultipliers`: currency → target at the latest stored rates; a currency without
    /// one keeps 1 and is listed as unavailable.
    static func latestMultipliers(
        _ currencies: [String], _ target: String, _ rates: [String: PrecisionDecimal]
    ) -> ([String: Double], Set<String>) {
        var multipliers: [String: Double] = [:]
        var unavailable = Set<String>()
        for currency in currencies {
            let multiplier = convertCode(.one, currency, target, rates)
            if multiplier == nil { unavailable.insert(currency.uppercased()) }
            multipliers[currency] = multiplier?.toNumber ?? 1
        }
        return (multipliers, unavailable)
    }

    /// `convertCodeAtLatestRates`: same code 1:1, a non-ISO code has no rate.
    static func convertCode(
        _ amount: PrecisionDecimal, _ from: String, _ to: String, _ rates: [String: PrecisionDecimal]
    ) -> PrecisionDecimal? {
        let source = from.uppercased()
        let target = to.uppercased()
        if source == target { return amount }
        guard AccountsArea.isCurrencyCode(source), AccountsArea.isCurrencyCode(target) else { return nil }
        return (try? AccountsArea.convert(amount, from: source, to: target, rates: rates)) ?? nil
    }

    // MARK: - buildInvestmentSummary

    static func investmentIdentity(
        _ session: BackendSession, _ row: SQLRow
    ) throws -> [String: JSONValue] {
        var maturity: JSONValue = .null
        if let text = try row.optionalText("maturity_date"), !text.isEmpty {
            // A DATE is a local-midnight `Date`, which JSON prints as its UTC instant.
            let day = try SQLTimestamps.parseDate(String(text.prefix(10)))
            let canonical = try SQLTimestamps.formatInstant(
                SQLTimestamps.Instant(ms: session.time.localMidnight(day)))
            maturity = .string(SQLRow.isoMilliseconds(fromCanonical: canonical) ?? canonical)
        }
        return [
            "id": .int(try row.integerId("id")),
            "name": .string(try row.text("name")),
            "symbol": optionalText(try row.optionalText("symbol")),
            "asset_class": .string(try row.text("asset_class")),
            "assetClass": .string(try row.text("asset_class")),
            "is_active": .bool(try row.bool("is_active")),
            "created_at": .string(try row.instant("created_at").text),
            "updated_at": .string(try row.instant("updated_at").text),
            "notes": optionalText(try row.optionalText("notes")),
            "location": optionalText(try row.optionalText("location")),
            "municipality": optionalText(try row.optionalText("municipality")),
            "cadastral_income": optionalText(try row.optionalText("cadastral_income")),
            "municipality_tax_rate": optionalText(try row.optionalText("municipality_tax_rate")),
            "maturity_date": maturity,
            "maturityDate": maturity,
            "price_provider": .string(try row.text("price_provider")),
            "price_provider_id": optionalText(try row.optionalText("price_provider_id")),
            "price_provider_url": optionalText(try row.optionalText("price_provider_url")),
            "price_provider_latest_url": optionalText(try row.optionalText("price_provider_latest_url")),
            "price_provider_latest_path": optionalText(try row.optionalText("price_provider_latest_path")),
            "price_provider_history_url": optionalText(try row.optionalText("price_provider_history_url")),
            "price_provider_history_path": optionalText(try row.optionalText("price_provider_history_path")),
            "price_provider_history_ts_path": optionalText(try row.optionalText("price_provider_history_ts_path")),
            "price_provider_history_price_path": optionalText(
                try row.optionalText("price_provider_history_price_path")),
            "price_updated_at": try row.instantOrNil("price_updated_at").map { .string($0.text) } ?? .null,
        ]
    }

    static func coreInvestment(_ row: SQLRow) throws -> PortfolioCore.Investment {
        PortfolioCore.Investment(
            assetClass: try row.text("asset_class"),
            currentPrice: .text(try row.optionalText("current_price") ?? "0"),
            interestRate: .text(try row.optionalText("interest_rate") ?? "0"))
    }

    /// The summary fields in the reporting currency, which a holding without an exchange rate lacks.
    private static let convertedFields = [
        "currentPrice", "current_price", "totalInvested", "totalBuyCost", "totalSellProceeds", "currentValue",
        "totalFees", "totalTaxes", "totalDividends", "totalIncome", "totalInKindIncome", "avgCostBasis",
        "realizedGain", "unrealizedGain", "totalGain", "gainLoss", "gainLossPercent", "assetGain", "fxGain",
        "accruedInterest", "projectedAnnualInterest", "totalAppreciation", "feesAndTaxes", "propertyReturn",
    ]

    static func summary(
        _ session: BackendSession, _ row: SQLRow, _ txns: [PortfolioSummaryService.MathRow],
        target: String, multipliers: [String: Double], method: String, todayYmd: String,
        latestRates: [String: PrecisionDecimal], unavailable: Set<String>
    ) throws -> (summary: Summary, contributions: [Contribution]) {
        let invCurrency = AccountsArea.storedCurrencyCode(try row.optionalText("currency"))
        let multiplier = multipliers[invCurrency] ?? 1
        let currentPriceText = try row.optionalText("current_price") ?? "0"
        let interestRateText = try row.optionalText("interest_rate") ?? "0"
        let partitioned = try PortfolioCore.buildInvestmentSummaryCorePartitioned(
            try coreInvestment(row), txns.map(PortfolioSummaryService.txn),
            opts: PortfolioCore.Options(
                costBasisMethod: method, todayYmd: todayYmd, fxMultiplierNow: .number(multiplier)))
        let core = partitioned.core
        let cv = core.converted
        let m = decimal(multiplier)
        func conv(_ value: PrecisionDecimal) -> PrecisionDecimal { value.times(m) }

        let nativeCurrentPrice = numberOrZero(currentPriceText)
        let interestRate = numberOrZero(interestRateText)
        let usedFallbackRate = unavailable.contains(invCurrency) || txns.contains { $0.fellBack }
        let latestRent = txns.last(where: { $0.type == "rent_income" })  // lint:allow string-literal-compare the event type of the TypeScript filter
        let rentCurrency = (latestRent.map { $0.currency.isEmpty ? invCurrency : $0.currency } ?? invCurrency)
            .uppercased()
        var monthlyRent: PrecisionDecimal?
        if let latestRent {
            if rentCurrency == target {
                monthlyRent = decimal(latestRent.amount)
            } else if AccountsArea.isCurrencyCode(rentCurrency), AccountsArea.isCurrencyCode(target) {
                monthlyRent = (try? AccountsArea.convert(
                    decimal(latestRent.amount), from: rentCurrency, to: target, rates: latestRates)) ?? nil
            }
        } else {
            monthlyRent = .zero
        }
        let roundedFees = round(cv.totalFees)
        let roundedTaxes = round(cv.totalTaxes)
        let roundedIncome = round(cv.totalIncome)
        let roundedAppreciation = round(conv(core.totalAppreciation))
        // A property that was sold also returns what the sale brought above its cost.
        let isProperty = try row.text("asset_class") == PortfolioCore.realEstateClass
        let propertyGain = isProperty ? round(conv(core.totalGain)) : roundedAppreciation
        let totalUnits = round(core.totalUnits, 8)
        let avgCost = round(cv.avgCostBasis)
        let unrealized = round(cv.unrealizedGain)
        // The unrounded cost of the held units: a sub-cent unit cost rounded to 0 made a doubled
        // holding read 0% (Astra audit-102 #32). Swift only.
        let basis = cv.avgCostBasis.times(core.totalUnits)
        let unrealizedPercent = basis.gt(.zero)
            ? ((try? cv.unrealizedGain.dividedBy(basis))?.times(PrecisionDecimal(100)).toNumber ?? 0)
            : 0

        var contributions = partitioned.partitions.map { partition in
            Contribution(
                accountId: partition.accountId, contributionKind: partition.contributionKind,
                oversold: partition.core.oversold,
                currentValue: partition.core.converted.currentValue,
                totalInvested: partition.core.converted.totalBuyCost,
                realizedGain: partition.core.converted.realizedGain,
                unrealizedGain: partition.core.converted.unrealizedGain,
                gainLoss: partition.core.converted.gainLoss)
        }

        var out = Summary(
            id: try row.integerId("id"), isActive: try row.bool("is_active"),
            assetClass: try row.text("asset_class"), originalCurrency: invCurrency,
            currentValue: round(cv.currentValue), exactCurrentValue: cv.currentValue,
            totalInvested: round(cv.totalInvested),
            totalBuyCost: round(cv.totalBuyCost), gainLoss: round(cv.gainLoss),
            gainLossPercent: round(cv.gainLossPercent), realizedGain: round(cv.realizedGain),
            unrealizedGain: unrealized, totalGain: round(cv.totalGain), totalIncome: roundedIncome,
            totalDividends: round(cv.totalDividends), totalInKindIncome: round(cv.totalInKindIncome),
            totalFees: roundedFees, totalTaxes: roundedTaxes, assetGain: round(cv.assetGain),
            fxGain: round(cv.fxGain), nativeCurrentValue: round(core.currentValue),
            feesAndTaxes: round(addAll([roundedFees, roundedTaxes])),
            totalAppreciation: roundedAppreciation,
            propertyReturn: round(
                addAll([propertyGain, roundedIncome]).minus(addAll([roundedFees, roundedTaxes]))),
            accruedInterest: round(conv(core.accruedInterest)),
            projectedAnnualInterest: round(conv(core.projectedAnnualInterest)),
            interestRate: interestRate, monthlyRent: monthlyRent.map { round($0) },
            usedFallbackRate: usedFallbackRate, json: [:])

        var body = try investmentIdentity(session, row)
        let currentPrice = round(conv(decimal(nativeCurrentPrice)))
        let fields: [String: JSONValue] = [
            "currency": .string(target),
            "originalCurrency": .string(invCurrency),
            "nativeCurrentPrice": json(nativeCurrentPrice),
            "nativeAvgCostBasis": json(core.avgCostBasis.toNumber),
            "unrealizedGainPercent": json(unrealizedPercent),
            // In the summary currency, as `monthlyRent` is; nil when the rent cannot be
            // converted (Astra audit-102 #35). Swift only.
            "estimatedMonthlyRent": monthlyRent.map { json(round($0)) } ?? .null,
            "totalUnits": json(totalUnits),
            "currentPrice": json(currentPrice),
            "current_price": json(currentPrice),
            "interestRate": json(interestRate),
            "interest_rate": json(interestRate),
            "totalInvested": json(out.totalInvested),
            "totalBuyCost": json(out.totalBuyCost),
            "totalSellProceeds": json(round(cv.totalSellProceeds)),
            "currentValue": json(out.currentValue),
            "totalFees": json(roundedFees),
            "totalTaxes": json(roundedTaxes),
            "totalDividends": json(out.totalDividends),
            "totalIncome": json(roundedIncome),
            "totalInKindIncome": json(out.totalInKindIncome),
            "avgCostBasis": json(avgCost),
            "realizedGain": json(out.realizedGain),
            "unrealizedGain": json(unrealized),
            "totalGain": json(out.totalGain),
            "gainLoss": json(out.gainLoss),
            "gainLossPercent": json(out.gainLossPercent),
            "assetGain": json(out.assetGain),
            "fxGain": json(out.fxGain),
            "nativeCurrentValue": json(out.nativeCurrentValue),
            "usedFallbackRate": .bool(usedFallbackRate),
            "accruedInterest": json(out.accruedInterest),
            "projectedAnnualInterest": json(out.projectedAnnualInterest),
            "totalAppreciation": json(roundedAppreciation),
            "feesAndTaxes": json(out.feesAndTaxes),
            "propertyReturn": json(out.propertyReturn),
            "monthlyRent": out.monthlyRent.map(json) ?? .null,
            "fullyAssigned": .bool(partitioned.fullyAssigned),
            "oversold": .bool(core.oversold),
            "byAccount": .array(aggregateByAccount(contributions).map(JSONValue.object)),
            "accountTotals": .array(aggregateAccountTotals(contributions).map(JSONValue.object)),
        ]
        for (key, value) in fields { body[key] = value }
        /// Marks the holding as not valued: the totals leave it out, the named figures are 0,
        /// also for the readers of this struct (report, rebalancing, forecast, tax).
        func leaveOut(_ keys: [String]) {
            out.valuationUnavailable = true
            out.exactCurrentValue = .zero
            out.currentValue = 0
            out.unrealizedGain = 0
            out.gainLoss = 0
            out.gainLossPercent = 0
            out.totalGain = 0
            for key in keys { body[key] = json(0) }
            body["unrealizedGainPercent"] = .null
            body["valuationUnavailable"] = .bool(true)
            // Its account rows carry no figures either, so broker subtotals and the summary's
            // account totals leave it out too, while its accounts stay listed.
            contributions = contributions.map {
                Contribution(
                    accountId: $0.accountId, contributionKind: $0.contributionKind, oversold: $0.oversold,
                    currentValue: .zero, totalInvested: .zero, realizedGain: .zero, unrealizedGain: .zero,
                    gainLoss: .zero)
            }
            body["byAccount"] = .array(aggregateByAccount(contributions).map(JSONValue.object))
            body["accountTotals"] = .array(aggregateAccountTotals(contributions).map(JSONValue.object))
        }
        // No quote: no value or return for the holding instead of a -100% loss (Astra
        // audit-102 #31; Tor, 2026-12-13). The figures stay numbers the client decodes.
        let rawPrice = try row.optionalText("current_price")
        if PortfolioCore.unitBasedClasses.contains(out.assetClass), core.totalUnits.gt(.zero),
            rawPrice == nil || (try? PrecisionDecimal.from(rawPrice ?? "")) == nil
        {
            leaveOut(["currentValue", "unrealizedGain", "gainLoss", "gainLossPercent", "totalGain"])
            out.nativeCurrentValue = 0
            body["nativeCurrentValue"] = .null
        }
        // No exchange rate: counting the amounts 1:1 would be wrong by any factor (ADR-127), so
        // every converted figure is left out, and the holding says why. Swift only.
        if unavailable.contains(invCurrency), !core.currentValue.isZero || txns.contains(where: \.fellBack) {
            leaveOut(convertedFields)
            out.totalInvested = 0
            out.totalBuyCost = 0
            out.realizedGain = 0
            out.totalIncome = 0
            out.totalDividends = 0
            out.totalInKindIncome = 0
            out.totalFees = 0
            out.totalTaxes = 0
            out.assetGain = 0
            out.fxGain = 0
            out.feesAndTaxes = 0
            out.totalAppreciation = 0
            out.propertyReturn = 0
            out.accruedInterest = 0
            out.projectedAnnualInterest = 0
            out.usedFallbackRate = false
            body["usedFallbackRate"] = .bool(false)
            body["rateUnavailable"] = .bool(true)
        }
        out.json = body
        return (out, contributions)
    }

    // MARK: - Aggregates

    static func accountIdJSON(_ id: Double?) -> JSONValue { id.map { json($0) } ?? .null }

    /// `String(c.account_id ?? "null")`.
    static func accountKey(_ id: Double?) -> String {
        id.map { SQLArguments.wireText($0) } ?? "null"
    }

    static func aggregate(
        _ contributions: [Contribution], key: (Contribution) -> String
    ) -> [Contribution] {
        var order: [String] = []
        var acc: [String: Contribution] = [:]
        for c in contributions {
            let k = key(c)
            var cur = acc[k] ?? Contribution(
                accountId: c.accountId, contributionKind: c.contributionKind, oversold: false,
                currentValue: .zero, totalInvested: .zero, realizedGain: .zero, unrealizedGain: .zero,
                gainLoss: .zero)
            if acc[k] == nil { order.append(k) }
            cur.currentValue = cur.currentValue.plus(c.currentValue)
            cur.totalInvested = cur.totalInvested.plus(c.totalInvested)
            cur.realizedGain = cur.realizedGain.plus(c.realizedGain)
            cur.unrealizedGain = cur.unrealizedGain.plus(c.unrealizedGain)
            cur.gainLoss = cur.gainLoss.plus(c.gainLoss)
            cur.oversold = cur.oversold || c.oversold
            acc[k] = cur
        }
        let rows = order.compactMap { acc[$0] }
        return stableSorted(rows) { round($0.currentValue) > round($1.currentValue) }
    }

    static func rowJSON(_ a: Contribution, withKind: Bool) -> [String: JSONValue] {
        var row: [String: JSONValue] = [
            "account_id": accountIdJSON(a.accountId),
            "assignment": .string(a.accountId == nil ? "unassigned" : "account"),
            "oversold": .bool(a.oversold),
            "currentValue": json(round(a.currentValue)),
            "totalInvested": json(round(a.totalInvested)),
            "realizedGain": json(round(a.realizedGain)),
            "unrealizedGain": json(round(a.unrealizedGain)),
            "gainLoss": json(round(a.gainLoss)),
        ]
        if withKind { row["contribution_kind"] = .string(a.contributionKind) }
        return row
    }

    /// `aggregateByAccount`: per (account, contribution kind), rounded once, by value.
    static func aggregateByAccount(_ contributions: [Contribution]) -> [[String: JSONValue]] {
        aggregate(contributions) { "\(accountKey($0.accountId)):\($0.contributionKind)" }
            .map { rowJSON($0, withKind: true) }
    }

    /// `aggregateAccountTotals`: per account, every contribution kind merged.
    static func aggregateAccountTotals(_ contributions: [Contribution]) -> [[String: JSONValue]] {
        aggregate(contributions) { accountKey($0.accountId) }.map { rowJSON($0, withKind: false) }
    }

    /// `aggregateTotals`.
    static func aggregateTotals(_ all: [Summary]) -> [String: JSONValue] {
        let summaries = all.filter { !$0.valuationUnavailable }
        func sum(_ pick: (Summary) -> Double) -> PrecisionDecimal { addAll(summaries.map(pick)) }
        let invested = sum(\.totalBuyCost)
        let gainLoss = sum(\.gainLoss)
        let returnPct = invested.gt(.zero)
            ? ((try? gainLoss.dividedBy(invested))?.times(PrecisionDecimal(100)) ?? .zero) : .zero
        var totals: [String: JSONValue] = [
            "totalPortfolioValue": json(round(sum(\.currentValue))),
            "totalInvested": json(round(invested)),
            "totalGainLoss": json(round(gainLoss)),
            "totalRealizedGain": json(round(sum(\.realizedGain))),
            "totalUnrealizedGain": json(round(sum(\.unrealizedGain))),
            "totalGain": json(round(sum(\.totalGain))),
            "totalIncome": json(round(sum(\.totalIncome))),
            "totalDividends": json(round(sum(\.totalDividends))),
            "totalInKindIncome": json(round(sum(\.totalInKindIncome))),
            "totalFees": json(round(sum(\.totalFees))),
            "totalTaxes": json(round(sum(\.totalTaxes))),
            "totalAssetGain": json(round(sum(\.assetGain))),
            "totalFxGain": json(round(sum(\.fxGain))),
            "totalReturnPct": json(round(returnPct)),
            "usedFallbackRate": .bool(summaries.contains { $0.usedFallbackRate }),
        ]
        if all.count > summaries.count { totals["valuationUnavailableCount"] = .int(all.count - summaries.count) }
        return totals
    }

    /// `ASSET_GROUPS` of `portfolioAssetClassTotals.ts`, in display order.
    static let assetGroups: [(group: String, classes: [String])] = [
        ("stocks_etfs", ["stock", "etf"]),
        ("crypto", ["crypto"]),
        ("metals", ["metals"]),
        ("real_estate", ["real_estate"]),
        ("savings_bonds", ["savings", "bond"]),
    ]

    /// `buildHoldingTotals`.
    static func holdingTotals(_ all: [Summary]) -> [String: JSONValue] {
        let rows = all.filter { !$0.valuationUnavailable }
        func sum(_ pick: (Summary) -> Double) -> Double { round(addAll(rows.map(pick))) }
        let value = addAll(rows.map(\.currentValue))
        var weighted = PrecisionDecimal.zero
        if value.gt(.zero) {
            let numerator = rows.reduce(PrecisionDecimal.zero) {
                $0.plus(decimal($1.interestRate).times(decimal($1.currentValue)))
            }
            weighted = (try? numerator.dividedBy(value)) ?? .zero
        }
        var totals: [String: JSONValue] = [
            "holdingCount": .int(all.count),
            "totalPortfolioValue": json(round(value)),
            "totalInvested": json(sum(\.totalBuyCost)),
            "totalGainLoss": json(sum(\.gainLoss)),
            "totalRealizedGain": json(sum(\.realizedGain)),
            "totalUnrealizedGain": json(sum(\.unrealizedGain)),
            "totalIncome": json(sum(\.totalIncome)),
            "totalDividends": json(sum(\.totalDividends)),
            "totalInKindIncome": json(sum(\.totalInKindIncome)),
            "totalFees": json(sum(\.totalFees)),
            "totalTaxes": json(sum(\.totalTaxes)),
            "totalFeesAndTaxes": json(sum(\.feesAndTaxes)),
            "netReturnExcludingIncome": json(round(
                rows.reduce(PrecisionDecimal.zero) { $0.plus(decimal($1.gainLoss).minus(decimal($1.totalIncome))) })),
            "netReturnWithDividends": json(round(
                rows.reduce(PrecisionDecimal.zero) {
                    $0.plus(decimal($1.gainLoss).minus(decimal($1.totalIncome)).plus(decimal($1.totalDividends)))
                })),
            "totalAppreciation": json(sum(\.totalAppreciation)),
            "totalPropertyReturn": json(sum(\.propertyReturn)),
            "totalAccruedInterest": json(sum(\.accruedInterest)),
            "totalProjectedAnnualInterest": json(sum(\.projectedAnnualInterest)),
            "valueWeightedInterestRate": json(round(weighted, 8)),
            "estimatedMonthlyRent": json(sum { $0.monthlyRent ?? 0 }),
            "monthlyRentRateMissing": .bool(rows.contains { $0.monthlyRent == nil }),
            "usedFallbackRate": .bool(rows.contains { $0.usedFallbackRate }),
        ]
        if all.count > rows.count { totals["valuationUnavailableCount"] = .int(all.count - rows.count) }
        return totals
    }

    /// `buildAssetClassTotals`: canonical class order, then the class name.
    static func assetClassTotals(_ summaries: [Summary]) -> [[String: JSONValue]] {
        var order: [String] = []
        var byClass: [String: [Summary]] = [:]
        for summary in summaries {
            if byClass[summary.assetClass] == nil { order.append(summary.assetClass) }
            byClass[summary.assetClass, default: []].append(summary)
        }
        let canonical = assetGroups.flatMap(\.classes)
        func rank(_ assetClass: String) -> Int { canonical.firstIndex(of: assetClass) ?? canonical.count }
        let sorted = stableSorted(order) { a, b in
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            return a.localizedCompare(b) == .orderedAscending
        }
        return sorted.map { assetClass in
            var row = holdingTotals(byClass[assetClass] ?? [])
            row["assetClass"] = .string(assetClass)
            return row
        }
    }

    /// `buildAssetGroupTotals`: every group, zero totals included.
    static func assetGroupTotals(_ summaries: [Summary]) -> [[String: JSONValue]] {
        assetGroups.map { group in
            var row = holdingTotals(summaries.filter { group.classes.contains($0.assetClass) })
            row["group"] = .string(group.group)
            row["assetClasses"] = .array(group.classes.map(JSONValue.string))
            return row
        }
    }

    // MARK: - Archived in-kind income

    /// The archived `included_in_units` income at its transaction-date FX.
    static func archivedIncome(
        _ session: BackendSession, target: String, latestRates: [String: PrecisionDecimal]
    ) throws -> [JSONValue] {
        let rows = try session.rows(
            """
            SELECT pt.investment_id, pt.amount, pt.currency,
                   to_char(pt.date, 'YYYY-MM-DD') AS date, pt.fx_rate_to_eur
              FROM portfolio_transactions pt
              JOIN investments i ON i.id = pt.investment_id
             WHERE i.is_active = 0 AND pt.income_recognition_role = 'included_in_units'
             ORDER BY pt.investment_id, pt.date, pt.id
            """)
        var mathRows: [PortfolioSummaryService.MathRow] = []
        var currencies: [String] = []
        for row in rows {
            var math = PortfolioSummaryService.MathRow(
                investmentId: try row.integerId("investment_id"), type: "income")
            math.date = try row.text("date")
            math.amount = try row.optionalText("amount") ?? "0"
            math.currency = try row.optionalText("currency") ?? "EUR"
            math.fxRateToEur = try row.optionalText("fx_rate_to_eur")
            let code = AccountsArea.storedCurrencyCode(math.currency)
            if !currencies.contains(code) { currencies.append(code) }
            mathRows.append(math)
        }
        guard !mathRows.isEmpty else { return [] }
        let (multipliers, _) = latestMultipliers(currencies, target, latestRates)
        let index = try PricesArea.historicalRateIndex(session, currencies: currencies + [target])
        PortfolioSummaryService.annotate(
            &mathRows, investmentCurrency: [:], target: target, index: index, multipliers: multipliers)
        var order: [Int] = []  // lint:allow raw-id investment ids
        var totals: [Int: PrecisionDecimal] = [:]  // lint:allow raw-id investment ids
        for row in mathRows {
            if totals[row.investmentId] == nil { order.append(row.investmentId) }
            totals[row.investmentId] = (totals[row.investmentId] ?? .zero)
                .plus(decimal(row.amount).times(decimal(row.fxMultiplier ?? 1)))
        }
        return order.map { id in
            .object(["id": .int(id), "totalInKindIncome": json(round(totals[id] ?? .zero))])
        }
    }

    // MARK: - Brokerage cash fees

    /// `jsonbText`: PostgreSQL's `jsonb ->> path` of canonical jsonb text.
    static func jsonbText(_ json: String, _ path: String) -> String {
        let at = "\(json), '\(path)'"
        return "(CASE json_type(\(at)) WHEN 'text' THEN json_extract(\(at)) WHEN 'true' THEN 'true'"
            + " WHEN 'false' THEN 'false' WHEN 'null' THEN NULL ELSE \(json) -> '\(path)' END)"
    }

    /// `getBrokerageCashFees`: source-owned brokerage fees left in the cash ledger. The joins start
    /// at the import rows (`CROSS JOIN` keeps SQLite to that order): there are none or few of
    /// them, where a plan that starts at the ledger probes every transaction.
    static func brokerageCashFees(
        _ session: BackendSession, target: String, throughDate: String, investmentGain: Double
    ) throws -> [String: JSONValue] {
        func receipt(_ path: String) -> String { jsonbText("r.receipt", path) }
        let rows = try session.rows(
            """
            WITH receipts AS MATERIALIZED (
                SELECT s.id AS staging_row_id, portfolio_cash_receipt(s.raw_data) AS receipt
                FROM portfolio_import_staging_rows s
                WHERE s.status = 'committed'
                  AND s.route = 'cash'
                  AND s.type IS NULL
              ),
              owned_fee_ids AS (
                SELECT t.id
                FROM portfolio_import_staging_rows s
                CROSS JOIN portfolio_import_batches b ON b.id = s.batch_id
                CROSS JOIN transactions t ON t.id = s.committed_txn_id
                WHERE s.status = 'committed'
                  AND s.route = 'cash'
                  AND s.type = 'fee'
                  AND b.is_brokerage = true
                  AND b.status <> 'aborted'
                  AND b.account_id = t.account_id
                  AND s.resolved_investment_id IS NULL
                  AND s.user_override_investment_id IS NULL
                  AND NULLIF(btrim(COALESCE(s.symbol_raw, '')), '') IS NULL
                  AND NULLIF(btrim(COALESCE(s.name_raw, '')), '') IS NULL
                  AND dec_eq(COALESCE(s.units, 0), 0)
                  AND dec_eq(COALESCE(s.price_per_unit, 0), 0)
                  AND dec_eq(COALESCE(s.fees, 0), 0)
                  AND dec_eq(COALESCE(s.taxes, 0), 0)
                  AND s.tx_date = t.date
                  AND s.currency = t.currency
                  AND dec_eq(t.amount, dec_neg(dec_abs(s.amount)))
                  AND NULLIF(s.source_record_hash, '') IS NOT NULL
                  AND s.source_record_hash = t.source_record_hash
                  AND NULLIF(s.dedup_fingerprint, '') IS NOT NULL
                  AND s.dedup_fingerprint = t.dedup_fingerprint
                  AND s.dedup_fingerprint_version = t.dedup_fingerprint_version
                UNION
                SELECT fee.id
                FROM portfolio_import_staging_rows s
                JOIN portfolio_import_batches b ON b.id = s.batch_id
                JOIN receipts r ON r.staging_row_id = s.id
                JOIN transactions main
                  ON main.id = s.committed_txn_id
                 AND CAST(main.id AS TEXT) = \(receipt("$.after.id"))
                JOIN transactions fee
                  ON fee.id = \(receipt("$.feeAfter.id"))
                 AND CAST(fee.id AS TEXT) = \(receipt("$.feeAfter.id"))
                WHERE s.status = 'committed'
                  AND s.route = 'cash'
                  AND s.type IS NULL
                  AND b.is_brokerage = true
                  AND b.status <> 'aborted'
                  AND b.custom_config ->> 'format' = 'kinesis_transaction_history'
                  AND \(receipt("$.version")) = '1'
                  AND \(receipt("$.proof.kind")) = 'closed_kinesis_cash'
                  AND \(receipt("$.proof.eventKind")) = 'own_account_funding'
                  AND \(receipt("$.proof.componentCount")) = '2'
                  AND \(receipt("$.feeValues.isTransfer")) = 'false'
                  AND main.id <> fee.id
                  AND main.is_active = true
                  AND main.is_transfer = true
                  AND main.transfer_source = 'brokerage'
                  AND main.account_id = b.account_id
                  AND main.source_record_hash = s.source_record_hash
                  AND main.dedup_fingerprint = s.dedup_fingerprint
                  AND main.dedup_fingerprint_version = s.dedup_fingerprint_version
                  AND fee.account_id = b.account_id
                  AND CAST(fee.account_id AS TEXT) = \(receipt("$.feeAfter.account_id"))
                  AND to_char(fee.date, 'YYYY-MM-DD') = \(receipt("$.feeAfter.date"))
                  AND fee.currency = \(receipt("$.feeAfter.currency"))
                  AND CAST(fee.amount AS TEXT) = \(receipt("$.feeAfter.amount"))
                  AND fee.source_record_hash = s.source_record_hash
                  AND fee.source_record_hash = \(receipt("$.feeAfter.source_record_hash"))
                  AND fee.dedup_fingerprint = \(receipt("$.feeAfter.dedup_fingerprint"))
                  AND CAST(fee.dedup_fingerprint_version AS TEXT) = \(receipt("$.feeAfter.dedup_fingerprint_version"))
                  AND fee.transfer_source = 'brokerage'
              )
              SELECT t.id, t.account_id, to_char(t.date, 'YYYY-MM-DD') AS date,
                     t.currency, dec_neg(t.amount) AS amount
              FROM owned_fee_ids owned
              CROSS JOIN transactions t ON t.id = owned.id
              WHERE t.is_active = true
                AND dec_lt(t.amount, 0)
                AND t.is_transfer = false
                AND t.balance IS NULL
                AND COALESCE(t.transfer_source, '') IN ('', 'brokerage')
                AND t.date <= ?
                AND (t.source_record_hash IS NULL OR t.source_record_hash NOT IN (
                  SELECT pt.source_record_hash FROM portfolio_transactions pt
                  WHERE pt.source_record_hash IS NOT NULL
                    AND (dec_ne(COALESCE(pt.fees, 0), 0) OR pt.type = 'fee')
                ))
              ORDER BY t.date, t.id
            """,
            [.text(throughDate)])
        var currencies: [String] = []
        for row in rows {
            let code = try row.text("currency")
            if !currencies.contains(code) { currencies.append(code) }
        }
        let index = try PricesArea.historicalRateIndex(session, currencies: currencies + [target])
        let latest = try AccountsArea.latestRatesToEur(session)
        var usedFallbackRate = false
        var order: [Int] = []  // lint:allow raw-id account ids of the fee rows
        var accounts: [Int: PrecisionDecimal] = [:]  // lint:allow raw-id account ids of the fee rows
        for row in rows {
            let currency = try row.text("currency")
            let day = try row.text("date")
            var multiplier: Double? = 1
            if currency != target {
                if let from = PricesArea.findRate(index, currency, day),
                    let to = PricesArea.findRate(index, target, day), to > 0
                {
                    multiplier = from / to
                } else {
                    usedFallbackRate = true
                    multiplier = PricesArea.latestConvert(1, currency, target, latest)
                }
            }
            guard let multiplier else { continue }
            let account = try row.integerId("account_id")
            if accounts[account] == nil { order.append(account) }
            accounts[account] = (accounts[account] ?? .zero)
                .plus(decimal(try row.optionalText("amount")).times(decimal(multiplier)))
        }
        let total = round(order.reduce(PrecisionDecimal.zero) { $0.plus(accounts[$1] ?? .zero) })
        return [
            "total": json(total),
            "gainAfterFees": json(round(decimal(investmentGain).minus(decimal(total)))),
            "usedFallbackRate": .bool(usedFallbackRate),
            "byAccount": .array(order.map { id in
                .object(["account_id": .int(id), "total": json(round(accounts[id] ?? .zero))])
            }),
        ]
    }

    // MARK: - Archived presentation

    /// `No canonical summary for investment …`: the archived presentation's invariant.
    struct MissingCanonicalSummary: Error {
        let investmentId: Int  // lint:allow raw-id the investment the error names
    }

    /// `buildArchivedPortfolioPresentation`: the archived holdings replayed at the latest
    /// quote FX, over the canonical summary.
    static func archivedPresentation(
        _ investments: [SQLRow], _ transactions: [PortfolioSummaryService.MathRow], _ canonical: [Summary],
        multipliers: [String: Double], unavailable: Set<String>, method: String, todayYmd: String
    ) throws -> [[String: JSONValue]] {
        var out: [[String: JSONValue]] = []
        let transactionsById = Dictionary(grouping: transactions, by: \.investmentId)
        let canonicalById = Dictionary(canonical.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for inv in investments {
            if try inv.bool("is_active") { continue }
            let id = try inv.integerId("id")
            let own = transactionsById[id] ?? []
            let ordered = stableSorted(own) { a, b in
                if a.date != b.date { return a.date > b.date }
                return NumberText.fromString(a.id) > NumberText.fromString(b.id)
            }
            let txns = Array(ordered.prefix(1000))
            let partitioned = try PortfolioCore.buildInvestmentSummaryCorePartitioned(
                try coreInvestment(inv), txns.map(PortfolioSummaryService.txn),
                opts: PortfolioCore.Options(costBasisMethod: method, todayYmd: todayYmd))
            let core = partitioned.core
            guard let current = canonicalById[id] else {
                throw MissingCanonicalSummary(investmentId: id)
            }
            let invCurrency = AccountsArea.storedCurrencyCode(try inv.optionalText("currency"))
            let m = decimal(multipliers[invCurrency] ?? 1)
            func conv(_ value: PrecisionDecimal) -> JSONValue { json(value.times(m).toNumber) }
            let nativePrice = numberOrZero(try inv.optionalText("current_price"))
            let basis = core.avgCostBasis.times(core.totalUnits)
            let unrealizedPercent = basis.gt(.zero)
                ? ((try? core.unrealizedGain.dividedBy(basis))?.times(PrecisionDecimal(100)).toNumber ?? 0) : 0
            var row = current.json
            let fields: [String: JSONValue] = [
                "totalUnits": json(core.totalUnits.toNumber),
                "totalInvested": conv(core.totalInvested),
                "totalFees": conv(core.totalFees),
                "totalTaxes": conv(core.totalTaxes),
                "feeTransactions": conv(core.feeTxnAmount),
                "taxTransactions": conv(core.taxTxnAmount),
                "totalDividends": conv(core.totalDividends),
                "totalIncome": conv(core.totalIncome),
                "currentValue": conv(core.currentValue),
                "currentPrice": conv(decimal(nativePrice)),
                "current_price": json(nativePrice),
                "nativeCurrentPrice": json(nativePrice),
                "nativeAvgCostBasis": json(core.avgCostBasis.toNumber),
                "unrealizedGainPercent": json(unrealizedPercent),
                // The latest rent, converted like the other figures (Astra audit-102 #35).
                "estimatedMonthlyRent": conv(decimal(numberOrZero(
                    txns.last(where: { $0.type == "rent_income" })?.amount))),  // lint:allow string-literal-compare the event type of the TypeScript filter
                "avgCostBasis": conv(core.avgCostBasis),
                "realizedGain": conv(core.realizedGain),
                "unrealizedGain": conv(core.unrealizedGain),
                "totalGain": conv(core.totalGain),
                "gainLoss": conv(core.gainLoss),
                "gainLossPercent": json(core.gainLossPercent.toNumber),
                "accruedInterest": conv(core.accruedInterest),
                "projectedAnnualInterest": conv(core.projectedAnnualInterest),
                "totalAppreciation": conv(core.totalAppreciation),
                "totalBuyCost": conv(core.totalBuyCost),
                "totalSellProceeds": conv(core.totalSellProceeds),
                "fullyAssigned": .bool(partitioned.fullyAssigned),
                "oversold": .bool(core.oversold),
                "summarySource": .string("local"),
                "transactionCount": .int(txns.count),
                "totalInKindIncome": json(current.totalInKindIncome),
            ]
            for (key, value) in fields { row[key] = value }
            // `undefined` fields are left out of the JSON.
            row["assetGain"] = nil
            row["fxGain"] = nil
            row["nativeCurrentValue"] = nil
            row["usedFallbackRate"] = unavailable.contains(invCurrency) ? .bool(true) : nil
            out.append(row)
        }
        return out
    }
}

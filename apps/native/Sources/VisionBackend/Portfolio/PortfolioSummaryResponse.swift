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
        var id: Int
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
        /// The missing part is the exchange rate of the holding's currency.
        var rateUnavailable = false
        /// It has a value, but a trade in a currency without a rate leaves its cost and gain unknown.
        var gainUnavailable = false
        var totalIncome: Double
        var totalDividends: Double
        var totalInKindIncome: Double
        var totalFees: Double
        var totalTaxes: Double
        var assetGain: Double
        var fxGain: Double
        /// Nil without a quote.
        var nativeCurrentValue: Double?
        var feesAndTaxes: Double
        var totalAppreciation: Double
        var propertyReturn: Double
        var accruedInterest: Double
        var projectedAnnualInterest: Double
        var interestRate: Double
        var monthlyRent: Double?
        var usedFallbackRate: Bool
        let identity: Identity
        /// The summary's currency, which every figure but the native ones is in.
        let currency: String
        let nativeCurrentPrice: Double
        /// Nil when the cost is unknown.
        var nativeAvgCostBasis: Double?
        /// Nil without a quote.
        var unrealizedGainPercent: Double?
        let totalUnits: Double
        var currentPrice: Double
        var totalSellProceeds: Double
        var avgCostBasis: Double
        let fullyAssigned: Bool
        let oversold: Bool
        /// What the holding's account rows add up.
        var contributions: [Contribution]

        /// The figures a holding without a quote lacks.
        static var quotedFigures: [WritableKeyPath<Summary, Double>] {
            [\.currentValue, \.unrealizedGain, \.gainLoss, \.gainLossPercent, \.totalGain]
        }

        /// The figures in the reporting currency, which a holding without an exchange rate lacks.
        static var convertedFigures: [WritableKeyPath<Summary, Double>] {
            [
                \.currentPrice, \.totalInvested, \.totalBuyCost, \.totalSellProceeds, \.currentValue,
                \.totalFees, \.totalTaxes, \.totalDividends, \.totalIncome, \.totalInKindIncome,
                \.avgCostBasis, \.realizedGain, \.unrealizedGain, \.totalGain, \.gainLoss,
                \.gainLossPercent, \.assetGain, \.fxGain, \.accruedInterest, \.projectedAnnualInterest,
                \.totalAppreciation, \.feesAndTaxes, \.propertyReturn,
            ]
        }

        /// The figures that rest on what the trades cost, which a holding with a trade in a currency
        /// without a rate lacks: all converted ones but its price and value.
        static var costFigures: [WritableKeyPath<Summary, Double>] {
            convertedFigures.filter { $0 != \.currentPrice && $0 != \.currentValue }
        }
    }

    /// The stored fields of one investment the summary shows beside its figures.
    struct Identity: Equatable {
        let id: InvestmentID
        let name: String
        let symbol: String?
        let assetClass: String
        let isActive: Bool
        let createdAt: String
        let updatedAt: String
        let notes: String?
        let location: String?
        let municipality: String?
        let cadastralIncome: String?
        let municipalityTaxRate: String?
        let maturityDate: String?
        let priceProvider: String
        let priceProviderId: String?  // lint:allow raw-id provider symbol, not a Vision entity (UNTYPED_IDS)
        let priceProviderUrl: String?
        let priceProviderLatestUrl: String?
        let priceProviderLatestPath: String?
        let priceProviderHistoryUrl: String?
        let priceProviderHistoryPath: String?
        let priceProviderHistoryTsPath: String?
        let priceProviderHistoryPricePath: String?
        let priceUpdatedAt: String?
    }

    /// `aggregateTotals`: the portfolio's figures, each rounded once.
    struct Totals: Equatable {
        let totalPortfolioValue: Double
        let totalInvested: Double
        let totalGainLoss: Double
        let totalRealizedGain: Double
        let totalUnrealizedGain: Double
        let totalGain: Double
        let totalIncome: Double
        let totalDividends: Double
        let totalInKindIncome: Double
        let totalFees: Double
        let totalTaxes: Double
        let totalAssetGain: Double
        let totalFxGain: Double
        let totalReturnPct: Double
        let usedFallbackRate: Bool
        /// The holdings without a quote, which the totals leave out.
        let valuationUnavailableCount: Int
        /// The holdings with a value but an unknown gain.
        let gainUnavailableCount: Int
    }

    /// The totals of some holdings and how many of them have no quote.
    struct GroupTotals<Model: Codable & Equatable & Sendable>: Equatable, Sendable {
        let model: Model
        let valuationUnavailableCount: Int

        func json() throws -> JSONValue {
            guard case .object(var row) = try JSONValue.wire(model) else { return .null }
            if valuationUnavailableCount > 0 { row["valuationUnavailableCount"] = .int(valuationUnavailableCount) }
            return .object(row)
        }
    }

    /// What only the summary route shows.
    struct Presentation {
        let computedAt: String
        let accountTotals: [OpenAPI.PortfolioSummaryAccountTotals]
        let byAssetClass: [GroupTotals<OpenAPI.PortfolioAssetClassTotals>]
        let byAssetGroup: [GroupTotals<OpenAPI.PortfolioAssetGroupTotals>]
        let archivedInKindIncome: [(id: InvestmentID, amount: Double)]
        let brokerageCashFees: PortfolioCashFees
        let firstInvestmentDate: String?
        /// The archived holdings replayed on their own, which only the wire form shows.
        let archived: ArchivedReplay?
    }

    struct ArchivedReplay {
        let investments: [SQLRow]
        let transactions: [PortfolioSummaryService.MathRow]
        let multipliers: [String: Double]
        let unavailable: Set<String>
        let method: String
        let todayYmd: String
    }

    struct Result {
        var currency: String
        var summaries: [Summary]
        var totals: Totals
        var byAccount: [PortfolioPartition]
        /// `brokerSnapshotParity`: the unrounded value of the holdings, and of their account parts.
        var exactValue: PrecisionDecimal
        var exactAccountValue: PrecisionDecimal
        /// Nil for a build of the figures alone.
        var presentation: Presentation?
        var totalPortfolioValue: Double { totals.totalPortfolioValue }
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

        var investmentCurrency: [Int: String] = [:]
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
            multipliers: multipliers, unavailable: unavailable)
        return Inputs(
            target: target, activeInvestmentsOnly: activeInvestmentsOnly, investmentRows: investmentRows,
            txnRows: txnRows, multipliers: multipliers, unavailable: unavailable, latestRates: latestRates)
    }

    /// The current summary of the active holdings, which the summary, performance, net-worth and
    /// account-total reads of one screen share while nothing is written (consolidated-95 #2).
    /// Without caches, only the figures.
    static func active(
        _ session: BackendSession, target: String, caches: BackendResponseCaches?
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

        var byInvestment: [Int: [PortfolioSummaryService.MathRow]] = [:]
        for row in txnRows { byInvestment[row.investmentId, default: []].append(row) }

        var summaries: [Summary] = []
        var contributions: [Contribution] = []
        for row in investmentRows {
            let id = try row.integerId("id")
            let built = try summary(
                session, row, byInvestment[id] ?? [], target: target, multipliers: multipliers,
                method: method, todayYmd: todayYmd, latestRates: latestRates, unavailable: unavailable)
            summaries.append(built)
            contributions.append(contentsOf: built.contributions)
        }

        let totals = aggregateTotals(summaries)
        let byAccount = try aggregateByAccount(contributions)
        let exactValue = summaries.reduce(PrecisionDecimal.zero) { $0.plus($1.exactCurrentValue) }
        let exactAccountValue = contributions.reduce(PrecisionDecimal.zero) { $0.plus($1.currentValue) }
        if figuresOnly {
            return Result(
                currency: target, summaries: summaries, totals: totals, byAccount: byAccount,
                exactValue: exactValue, exactAccountValue: exactAccountValue)
        }

        var activeIds = Set<Int>()
        for summary in summaries where summary.isActive { activeIds.insert(summary.id) }
        let firstInvestmentDate = txnRows
            .filter {
                activeIds.contains($0.investmentId) && $0.type != "asset_transfer"
                    && $0.type != "asset_adjustment"
            }
            .map { String($0.date.prefix(10)) }
            .min()
        let accountTotals = try aggregateAccountTotals(contributions)

        var archivedInKindIncome: [(id: InvestmentID, amount: Double)] = []
        if activeInvestmentsOnly {
            archivedInKindIncome = try archivedIncome(session, target: target, latestRates: latestRates)
        } else {
            for summary in summaries where !summary.isActive {
                archivedInKindIncome.append((InvestmentID(summary.id), summary.totalInKindIncome))
            }
        }

        let fees = try brokerageCashFees(
            session, target: target, throughDate: throughDate ?? todayYmd, investmentGain: totals.totalGainLoss)

        let canonicalNow = try SQLTimestamps.formatInstant(session.currentInstant())
        let presentation = Presentation(
            computedAt: SQLRow.isoMilliseconds(fromCanonical: canonicalNow) ?? canonicalNow,
            accountTotals: accountTotals, byAssetClass: try assetClassTotals(summaries),
            byAssetGroup: try assetGroupTotals(summaries), archivedInKindIncome: archivedInKindIncome,
            brokerageCashFees: fees, firstInvestmentDate: firstInvestmentDate,
            archived: includeArchivedPresentation
                ? ArchivedReplay(
                    investments: investmentRows,
                    transactions: txnRows.filter {
                        $0.type != "asset_transfer" && $0.type != "asset_adjustment"
                    },
                    multipliers: multipliers, unavailable: unavailable, method: method, todayYmd: todayYmd)
                : nil)
        return Result(
            currency: target, summaries: summaries, totals: totals, byAccount: byAccount,
            exactValue: exactValue, exactAccountValue: exactAccountValue,
            presentation: presentation)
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
    ) throws -> Identity {
        var maturity: String?
        if let text = try row.optionalText("maturity_date"), !text.isEmpty {
            // A DATE is a local-midnight `Date`, which JSON prints as its UTC instant.
            let day = try SQLTimestamps.parseDate(String(text.prefix(10)))
            let canonical = try SQLTimestamps.formatInstant(
                SQLTimestamps.Instant(ms: session.time.localMidnight(day)))
            maturity = SQLRow.isoMilliseconds(fromCanonical: canonical) ?? canonical
        }
        return Identity(
            id: InvestmentID(try row.integerId("id")), name: try row.text("name"),
            symbol: try row.optionalText("symbol"), assetClass: try row.text("asset_class"),
            isActive: try row.bool("is_active"), createdAt: try row.instant("created_at").text,
            updatedAt: try row.instant("updated_at").text, notes: try row.optionalText("notes"),
            location: try row.optionalText("location"), municipality: try row.optionalText("municipality"),
            cadastralIncome: try row.optionalText("cadastral_income"),
            municipalityTaxRate: try row.optionalText("municipality_tax_rate"), maturityDate: maturity,
            priceProvider: try row.text("price_provider"),
            priceProviderId: try row.optionalText("price_provider_id"),
            priceProviderUrl: try row.optionalText("price_provider_url"),
            priceProviderLatestUrl: try row.optionalText("price_provider_latest_url"),
            priceProviderLatestPath: try row.optionalText("price_provider_latest_path"),
            priceProviderHistoryUrl: try row.optionalText("price_provider_history_url"),
            priceProviderHistoryPath: try row.optionalText("price_provider_history_path"),
            priceProviderHistoryTsPath: try row.optionalText("price_provider_history_ts_path"),
            priceProviderHistoryPricePath: try row.optionalText("price_provider_history_price_path"),
            priceUpdatedAt: try row.instantOrNil("price_updated_at")?.text)
    }

    static func coreInvestment(_ row: SQLRow) throws -> PortfolioCore.Investment {
        PortfolioCore.Investment(
            assetClass: try row.text("asset_class"),
            currentPrice: .text(try row.optionalText("current_price") ?? "0"),
            interestRate: .text(try row.optionalText("interest_rate") ?? "0"))
    }

    static func summary(
        _ session: BackendSession, _ row: SQLRow, _ txns: [PortfolioSummaryService.MathRow],
        target: String, multipliers: [String: Double], method: String, todayYmd: String,
        latestRates: [String: PrecisionDecimal], unavailable: Set<String>
    ) throws -> Summary {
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

        let contributions = partitioned.partitions.map { partition in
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
            usedFallbackRate: usedFallbackRate,
            identity: try investmentIdentity(session, row), currency: target,
            nativeCurrentPrice: nativeCurrentPrice, nativeAvgCostBasis: core.avgCostBasis.toNumber,
            unrealizedGainPercent: unrealizedPercent, totalUnits: totalUnits,
            currentPrice: round(conv(decimal(nativeCurrentPrice))), totalSellProceeds: round(cv.totalSellProceeds),
            avgCostBasis: avgCost, fullyAssigned: partitioned.fullyAssigned, oversold: core.oversold,
            contributions: contributions)
        /// Marks the holding as not valued: the totals leave it out, and its figures are 0,
        /// also for the readers of this struct (report, rebalancing, forecast, tax).
        func leaveOut(_ figures: [WritableKeyPath<Summary, Double>]) {
            out.valuationUnavailable = true
            out.exactCurrentValue = .zero
            out.unrealizedGainPercent = nil
            for figure in figures { out[keyPath: figure] = 0 }
            // Its account rows carry no figures either, so broker subtotals and the summary's
            // account totals leave it out too, while its accounts stay listed.
            out.contributions = contributions.map {
                Contribution(
                    accountId: $0.accountId, contributionKind: $0.contributionKind, oversold: $0.oversold,
                    currentValue: .zero, totalInvested: .zero, realizedGain: .zero, unrealizedGain: .zero,
                    gainLoss: .zero)
            }
        }
        // No quote: no value or return for the holding instead of a -100% loss (Astra
        // audit-102 #31; Tor, 2026-12-13). The figures stay numbers the client decodes.
        let rawPrice = try row.optionalText("current_price")
        if PortfolioCore.unitBasedClasses.contains(out.assetClass), core.totalUnits.gt(.zero),
            rawPrice == nil || (try? PrecisionDecimal.from(rawPrice ?? "")) == nil
        {
            leaveOut(Summary.quotedFigures)
            out.nativeCurrentValue = nil
        }
        // No exchange rate: counting the amounts 1:1 would be wrong by any factor (ADR-127), so
        // every converted figure is left out, and the holding says why. Swift only.
        let isUnrated = txns.contains(where: \.movesUnratedMoney)
        let isUnitBased = PortfolioCore.unitBasedClasses.contains(out.assetClass)
        if (unavailable.contains(invCurrency) && (!core.currentValue.isZero || txns.contains(where: \.fellBack)))
            // Without units the money put in is the value, which has no rate here.
            || (isUnrated && !isUnitBased)
        {
            leaveOut(Summary.convertedFigures)
            out.usedFallbackRate = false
            out.rateUnavailable = true
        } else if isUnrated, !out.valuationUnavailable {
            // The quote gives the value, but a trade was paid in a currency without a rate.
            for figure in Summary.costFigures { out[keyPath: figure] = 0 }
            out.nativeAvgCostBasis = nil
            out.unrealizedGainPercent = nil
            out.usedFallbackRate = false
            out.gainUnavailable = true
            out.contributions = contributions.map {
                Contribution(
                    accountId: $0.accountId, contributionKind: $0.contributionKind, oversold: $0.oversold,
                    currentValue: $0.currentValue, totalInvested: .zero, realizedGain: .zero, unrealizedGain: .zero,
                    gainLoss: .zero)
            }
        }
        return out
    }

    // MARK: - Aggregates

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

    /// `aggregateByAccount`: per (account, contribution kind), rounded once, by value.
    static func aggregateByAccount(_ contributions: [Contribution]) throws -> [PortfolioPartition] {
        try aggregate(contributions) { "\(accountKey($0.accountId)):\($0.contributionKind)" }.map { row in
            PortfolioPartition(
                accountId: try accountId(row), assignment: row.accountId == nil ? .unassigned : .account,
                contributionKind: .init(rawValue: row.contributionKind), oversold: row.oversold,
                currentValue: try shown(row.currentValue), totalInvested: try shown(row.totalInvested),
                realizedGain: try shown(row.realizedGain), unrealizedGain: try shown(row.unrealizedGain),
                gainLoss: try shown(row.gainLoss))
        }
    }

    /// `aggregateAccountTotals`: per account, every contribution kind merged.
    static func aggregateAccountTotals(
        _ contributions: [Contribution]
    ) throws -> [OpenAPI.PortfolioSummaryAccountTotals] {
        try aggregate(contributions) { accountKey($0.accountId) }.map { row in
            .init(
                accountId: try accountId(row), assignment: row.accountId == nil ? .unassigned : .account,
                oversold: row.oversold, currentValue: try shown(row.currentValue),
                totalInvested: try shown(row.totalInvested), realizedGain: try shown(row.realizedGain),
                unrealizedGain: try shown(row.unrealizedGain), gainLoss: try shown(row.gainLoss))
        }
    }

    private static func accountId(_ row: Contribution) throws -> AccountID? {
        try row.accountId.map { AccountID(try ScreenValue.integer($0)) }
    }

    /// A figure in cents, as the screens hold it.
    private static func shown(_ value: PrecisionDecimal) throws -> Decimal { try ScreenValue.decimal(round(value)) }

    /// `aggregateTotals`.
    static func aggregateTotals(_ all: [Summary]) -> Totals {
        let summaries = all.filter { !$0.valuationUnavailable }
        func sum(_ pick: (Summary) -> Double) -> PrecisionDecimal { addAll(summaries.map(pick)) }
        let invested = sum(\.totalBuyCost)
        let gainLoss = sum(\.gainLoss)
        let returnPct = invested.gt(.zero)
            ? ((try? gainLoss.dividedBy(invested))?.times(PrecisionDecimal(100)) ?? .zero) : .zero
        return Totals(
            totalPortfolioValue: round(sum(\.currentValue)),
            totalInvested: round(invested),
            totalGainLoss: round(gainLoss),
            totalRealizedGain: round(sum(\.realizedGain)),
            totalUnrealizedGain: round(sum(\.unrealizedGain)),
            totalGain: round(sum(\.totalGain)),
            totalIncome: round(sum(\.totalIncome)),
            totalDividends: round(sum(\.totalDividends)),
            totalInKindIncome: round(sum(\.totalInKindIncome)),
            totalFees: round(sum(\.totalFees)),
            totalTaxes: round(sum(\.totalTaxes)),
            totalAssetGain: round(sum(\.assetGain)),
            totalFxGain: round(sum(\.fxGain)),
            totalReturnPct: round(returnPct),
            usedFallbackRate: summaries.contains { $0.usedFallbackRate },
            valuationUnavailableCount: all.count - summaries.count,
            gainUnavailableCount: summaries.count(where: \.gainUnavailable))
    }

    /// `ASSET_GROUPS` of `portfolioAssetClassTotals.ts`, in display order.
    static let assetGroups: [(group: String, classes: [String])] = [
        ("stocks_etfs", ["stock", "etf"]),
        ("crypto", ["crypto"]),
        ("metals", ["metals"]),
        ("real_estate", ["real_estate"]),
        ("savings_bonds", ["savings", "bond"]),
    ]

    /// `buildHoldingTotals`, and how many of the holdings have no quote.
    static func holdingTotals(
        _ all: [Summary], assetClass: String
    ) throws -> GroupTotals<OpenAPI.PortfolioAssetClassTotals> {
        let rows = all.filter { !$0.valuationUnavailable }
        func sum(_ pick: (Summary) -> Double) throws -> Decimal { try shown(addAll(rows.map(pick))) }
        let value = addAll(rows.map(\.currentValue))
        var weighted = PrecisionDecimal.zero
        if value.gt(.zero) {
            let numerator = rows.reduce(PrecisionDecimal.zero) {
                $0.plus(decimal($1.interestRate).times(decimal($1.currentValue)))
            }
            weighted = (try? numerator.dividedBy(value)) ?? .zero
        }
        // The return without any income, and with the dividends as its only income.
        let excludingIncome = rows.reduce(PrecisionDecimal.zero) {
            $0.plus(decimal($1.gainLoss).minus(decimal($1.totalIncome)))
        }
        let withDividends = rows.reduce(PrecisionDecimal.zero) {
            $0.plus(decimal($1.gainLoss).minus(decimal($1.totalIncome)).plus(decimal($1.totalDividends)))
        }
        let totals = OpenAPI.PortfolioAssetClassTotals(
            assetClass: assetClass,
            holdingCount: all.count,
            totalPortfolioValue: try shown(value),
            totalInvested: try sum(\.totalBuyCost),
            totalGainLoss: try sum(\.gainLoss),
            totalRealizedGain: try sum(\.realizedGain),
            totalUnrealizedGain: try sum(\.unrealizedGain),
            totalIncome: try sum(\.totalIncome),
            totalDividends: try sum(\.totalDividends),
            totalInKindIncome: try sum(\.totalInKindIncome),
            totalFees: try sum(\.totalFees),
            totalTaxes: try sum(\.totalTaxes),
            totalFeesAndTaxes: try sum(\.feesAndTaxes),
            netReturnExcludingIncome: try shown(excludingIncome),
            netReturnWithDividends: try shown(withDividends),
            totalAppreciation: try sum(\.totalAppreciation),
            totalPropertyReturn: try sum(\.propertyReturn),
            totalAccruedInterest: try sum(\.accruedInterest),
            totalProjectedAnnualInterest: try sum(\.projectedAnnualInterest),
            valueWeightedInterestRate: try ScreenValue.decimal(round(weighted, 8)),
            estimatedMonthlyRent: try sum { $0.monthlyRent ?? 0 },
            monthlyRentRateMissing: rows.contains { $0.monthlyRent == nil },
            usedFallbackRate: rows.contains { $0.usedFallbackRate })
        return GroupTotals(model: totals, valuationUnavailableCount: all.count - rows.count)
    }

    /// `buildAssetClassTotals`: canonical class order, then the class name.
    static func assetClassTotals(
        _ summaries: [Summary]
    ) throws -> [GroupTotals<OpenAPI.PortfolioAssetClassTotals>] {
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
        return try sorted.map { try holdingTotals(byClass[$0] ?? [], assetClass: $0) }
    }

    /// `buildAssetGroupTotals`: every group, zero totals included.
    static func assetGroupTotals(
        _ summaries: [Summary]
    ) throws -> [GroupTotals<OpenAPI.PortfolioAssetGroupTotals>] {
        try assetGroups.map { group in
            let totals = try holdingTotals(
                summaries.filter { group.classes.contains($0.assetClass) }, assetClass: group.group)
            let model = totals.model
            return GroupTotals(
                model: .init(
                    group: .init(rawValue: group.group), assetClasses: group.classes,
                    holdingCount: model.holdingCount,
                    totalPortfolioValue: model.totalPortfolioValue,
                    totalInvested: model.totalInvested,
                    totalGainLoss: model.totalGainLoss,
                    totalRealizedGain: model.totalRealizedGain,
                    totalUnrealizedGain: model.totalUnrealizedGain,
                    totalIncome: model.totalIncome,
                    totalDividends: model.totalDividends,
                    totalInKindIncome: model.totalInKindIncome,
                    totalFees: model.totalFees,
                    totalTaxes: model.totalTaxes,
                    totalFeesAndTaxes: model.totalFeesAndTaxes,
                    netReturnExcludingIncome: model.netReturnExcludingIncome,
                    netReturnWithDividends: model.netReturnWithDividends,
                    totalAppreciation: model.totalAppreciation,
                    totalPropertyReturn: model.totalPropertyReturn,
                    totalAccruedInterest: model.totalAccruedInterest,
                    totalProjectedAnnualInterest: model.totalProjectedAnnualInterest,
                    valueWeightedInterestRate: model.valueWeightedInterestRate,
                    estimatedMonthlyRent: model.estimatedMonthlyRent,
                    monthlyRentRateMissing: model.monthlyRentRateMissing,
                    usedFallbackRate: model.usedFallbackRate),
                valuationUnavailableCount: totals.valuationUnavailableCount)
        }
    }

    // MARK: - Archived in-kind income

    /// The archived `included_in_units` income at its transaction-date FX.
    static func archivedIncome(
        _ session: BackendSession, target: String, latestRates: [String: PrecisionDecimal]
    ) throws -> [(id: InvestmentID, amount: Double)] {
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
        var order: [Int] = []
        var totals: [Int: PrecisionDecimal] = [:]
        for row in mathRows {
            if totals[row.investmentId] == nil { order.append(row.investmentId) }
            totals[row.investmentId] = (totals[row.investmentId] ?? .zero)
                .plus(decimal(row.amount).times(decimal(row.fxMultiplier ?? 1)))
        }
        return order.map { (InvestmentID($0), round(totals[$0] ?? .zero)) }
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
    ) throws -> PortfolioCashFees {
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
        var order: [Int] = []
        var accounts: [Int: PrecisionDecimal] = [:]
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
        return PortfolioCashFees(
            total: try ScreenValue.decimal(total),
            gainAfterFees: try shown(decimal(investmentGain).minus(decimal(total))),
            usedFallbackRate: usedFallbackRate,
            byAccount: try order.map {
                PortfolioCashFeeAccount(accountId: AccountID($0), total: try shown(accounts[$0] ?? .zero))
            })
    }

    // MARK: - Archived presentation

    /// `No canonical summary for investment …`: the archived presentation's invariant.
    struct MissingCanonicalSummary: Error {
        let investmentId: Int  // lint:allow raw-id the investment the error names
    }

    /// `buildArchivedPortfolioPresentation`: the archived holdings replayed at the latest
    /// quote FX, over the canonical summary.
    static func archivedPresentation(
        _ replay: ArchivedReplay, _ canonical: [Summary]
    ) throws -> [[String: JSONValue]] {
        var out: [[String: JSONValue]] = []
        let transactionsById = Dictionary(grouping: replay.transactions, by: \.investmentId)
        let canonicalById = Dictionary(canonical.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for inv in replay.investments {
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
                opts: PortfolioCore.Options(costBasisMethod: replay.method, todayYmd: replay.todayYmd))
            let core = partitioned.core
            guard let current = canonicalById[id] else {
                throw MissingCanonicalSummary(investmentId: id)
            }
            let invCurrency = AccountsArea.storedCurrencyCode(try inv.optionalText("currency"))
            let m = decimal(replay.multipliers[invCurrency] ?? 1)
            func conv(_ value: PrecisionDecimal) -> JSONValue { json(value.times(m).toNumber) }
            let nativePrice = numberOrZero(try inv.optionalText("current_price"))
            let basis = core.avgCostBasis.times(core.totalUnits)
            let unrealizedPercent = basis.gt(.zero)
                ? ((try? core.unrealizedGain.dividedBy(basis))?.times(PrecisionDecimal(100)).toNumber ?? 0) : 0
            var row = try current.json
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
            row["usedFallbackRate"] = replay.unavailable.contains(invCurrency) ? .bool(true) : nil
            out.append(row)
        }
        return out
    }
}

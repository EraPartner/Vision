import Foundation
import VisionNativeCore

/// `portfolioTax.ts`, `costBreakdown.ts` and `portfolioDashboard.ts`: the taxes and fees a
/// portfolio recorded in a year and the estimates the tax dashboard shows beside them. Sums go
/// through the decimal type, as the TypeScript does; an amount that is not finite throws
/// `DecimalError`, where decimal.js carries NaN through.
enum PortfolioTaxDashboard {
    /// `MaybeConvertFn`: the amount in the dashboard currency, `nil` when no rate is known.
    typealias Convert = (Double, String?) -> Double?
    typealias Converted = (Double, String?) -> Double

    /// `UnconvertedFigures`.
    private final class Missing {
        var currencies: Set<String> = []
        var figures: Set<String> = []
    }

    /// `numberOrZero(value)`.
    private static func number(_ value: WireValue?) -> Double { TaxMath.orZero(value.map(\.wireNumber)) }

    /// `Number.parseInt(text.slice(0, 4), 10)`; `nil` is NaN.
    private static func leadingYear(_ date: String?) -> Double? {
        guard let date else { return nil }
        var scalars = Array(date.unicodeScalars.prefix(4))[...]
        while let first = scalars.first, TextWhitespace.contains(first) { scalars = scalars.dropFirst() }
        var sign = 1.0
        if let first = scalars.first, first == "-" || first == "+" {
            if first == "-" { sign = -1 }
            scalars = scalars.dropFirst()
        }
        var value = 0.0
        var digits = 0
        for scalar in scalars {
            guard scalar.value >= 48, scalar.value <= 57 else { break }
            value = value * 10 + Double(scalar.value - 48)
            digits += 1
        }
        return digits == 0 ? nil : sign * value
    }

    private static func isYear(_ transaction: WireObject, _ year: Double) -> Bool {
        leadingYear(transaction.text("date")) == year
    }

    private static func transactions(_ investment: WireObject) throws -> [WireObject] {
        guard case .array(let items)? = investment["transactions"] else {
            throw BelgianTaxError.malformed("transactions")
        }
        return items.map { $0.objectValue ?? WireObject() }
    }

    private static func sum(_ terms: [Double]) throws -> PrecisionDecimal {
        try terms.reduce(PrecisionDecimal.zero) { try $0.plus(PrecisionDecimal($1)) }
    }

    private static func isType(_ transaction: WireObject, _ type: String) -> Bool { transaction["type"] == .string(type) }

    /// `recordedForYear(inv, txYear, convert, txnType, field)`.
    private static func recorded(
        _ investment: WireObject, _ year: Double, _ convert: Converted, type: String, field: String
    ) throws -> Double {
        var terms: [Double] = []
        for transaction in try transactions(investment) where isYear(transaction, year) {
            let currency = transaction.text("currency")
            if isType(transaction, type) { terms.append(convert(number(transaction["amount"]), currency)) }
            terms.append(convert(number(transaction[field]), currency))
        }
        return try sum(terms).toNumber
    }

    private static func exchangeTaxRate(_ investment: WireObject, _ table: BelgianTaxTable) -> BelgianTaxTable.RateAndCap? {
        switch investment.text("assetClass").map(OpenAPI.AssetClass.init(rawValue:)) {
        case .bond: return table.tob.bonds
        case .stock: return table.tob.sharesAndOther
        case .etf:
            return investment["etfStructure"] == .string("distributing")
                ? table.tob.distributingFunds : table.tob.accumulatingFunds
        case .crypto, .metals, .realEstate, .savings, .unknown, nil: return nil
        }
    }

    /// `statutoryTob(params, txn, convert)`.
    private static func statutoryExchangeTax(
        _ parameters: BelgianTaxTable.RateAndCap, _ transaction: WireObject, _ convert: Converted, euro: Double
    ) throws -> PrecisionDecimal {
        let amount = convert(number(transaction["amount"]).magnitude, transaction.text("currency"))
        // The cap is a euro amount; `amount` is in the dashboard currency.
        return PrecisionDecimal.min(
            try PrecisionDecimal(amount).times(PrecisionDecimal(parameters.rate)), try PrecisionDecimal(parameters.cap * euro))
    }

    /// `recordedSellTob(inv, txn, taxTable, convert, cgtActive)`: the exchange tax in the taxes
    /// recorded on a sale. `investment` holds the asset class and the `etfStructure` chosen for
    /// it; the tax report splits a sale by the same rule.
    static func recordedSellExchangeTax(
        _ investment: WireObject, _ transaction: WireObject, _ table: BelgianTaxTable, _ convert: Converted,
        gainsTaxActive: Bool, euro: Double
    ) throws -> Double {
        guard isType(transaction, "sell"), let parameters = exchangeTaxRate(investment, table) else { return 0 }
        let taxes = convert(number(transaction["taxes"]), transaction.text("currency"))
        if taxes <= 0 { return 0 }
        if !gainsTaxActive { return taxes }
        return PrecisionDecimal.min(try PrecisionDecimal(taxes), try statutoryExchangeTax(parameters, transaction, convert, euro: euro)).toNumber
    }

    private static func entries(_ values: [(String, Double)]) -> WireValue {
        .array(
            values.filter { $0.1 > 0 }.map {
                .object(WireObject([("nameKey", .string($0.0)), ("value", TaxJSON.number($0.1))]))
            })
    }

    /// A stable sort, as JavaScript's `sort` is.
    private static func stableSorted<Item>(_ items: [Item], by precedes: (Item, Item) -> Bool) -> [Item] {
        items.enumerated().sorted { a, b in
            if precedes(a.element, b.element) { return true }
            if precedes(b.element, a.element) { return false }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// `buildPortfolioTaxDashboard(input)`.
    static func build(
        summaries input: [WireObject], year: Double, currency: String, totalPIT: Double, filingStatus: String,
        hasProfile: Bool, adjustments: WireValue?, classifications: WireValue?, convert: @escaping Convert
    ) throws -> WireValue {
        let number = TaxJSON.number
        let missing = Missing()
        func converter(_ figures: String...) -> Converted {
            { amount, currency in
                if let value = convert(amount, currency) { return value }
                if amount != 0 {
                    missing.currencies.insert((currency ?? "EUR").uppercased())
                    missing.figures.formUnion(figures)
                }
                return 0
            }
        }
        let convertCosts = converter("totals", "taxByAssetClass", "investmentBreakdown")
        // Belgian thresholds and caps, and the manual adjustments, are euro amounts; every other
        // figure here is in `currency`. One euro in `currency` scales them (Astra report 1,
        // findings 5 and 34).
        let euro: Double
        if let rate = convert(1, "EUR") {
            euro = rate
        } else {
            missing.currencies.insert("EUR")
            missing.figures.formUnion(["estimates", "dividend", "totals"])
            euro = 1
        }
        // The income tax is a euro amount too; without a rate it is left out, not shown 1:1.
        let incomeTax = convert(totalPIT, "EUR") ?? 0
        let adjustments = adjustments?.objectValue ?? WireObject()
        let classifications = classifications?.objectValue ?? WireObject()
        let yearText = NumberText.text(year)
        let summaries = input.map { investment -> WireObject in
            var merged = investment
            let id = investment["id"]?.wireString ?? "undefined"
            for (key, value) in classifications[id]?.objectValue?.entries ?? [] { merged[key] = value }
            return merged
        }

        /// `InvestmentCosts`.
        struct Costs {
            var recordedTaxes: Double
            var recordedFees: Double
            var manualTaxes: Double
            var manualFees: Double
            var taxes: Double
            var fees: Double
            var total: Double
        }
        let costs = try summaries.map { investment -> Costs in
            let id = investment["id"]?.wireString ?? "undefined"
            let manual = adjustments[yearText + ":" + id]?.objectValue ?? WireObject()
            let manualTaxes = Self.number(manual["taxes"]) * euro
            let manualFees = Self.number(manual["fees"]) * euro
            let recordedTaxes = try recorded(investment, year, convertCosts, type: "tax", field: "taxes")
            let recordedFees = try recorded(investment, year, convertCosts, type: "fee", field: "fees")
            let taxes = try PrecisionDecimal(recordedTaxes).plus(PrecisionDecimal(manualTaxes)).toNumber
            let fees = try PrecisionDecimal(recordedFees).plus(PrecisionDecimal(manualFees)).toNumber
            return Costs(
                recordedTaxes: recordedTaxes, recordedFees: recordedFees, manualTaxes: manualTaxes,
                manualFees: manualFees, taxes: taxes, fees: fees,
                total: try PrecisionDecimal(taxes).plus(PrecisionDecimal(fees)).toNumber)
        }
        let totalTaxes = TaxMath.sum(costs, \.taxes)
        let totalFees = TaxMath.sum(costs, \.fees)
        let totalManualTaxes = TaxMath.sum(costs, \.manualTaxes)
        let totalManualFees = TaxMath.sum(costs, \.manualFees)
        let convertTotals = converter("totals")
        func gain(_ key: String) -> Double {
            TaxMath.sum(summaries) { convertTotals(TaxMath.orZero($0.number(key)), $0.text("currency")) }
        }
        let totalRealizedGain = gain("realizedGain")
        let totalUnrealizedGain = gain("unrealizedGain")
        let table = BelgianTaxTable.table(for: year)
        let gainsTaxActive = table.capitalGainsTaxRate > 0

        // `buildPortfolioCostBreakdowns`
        let convertBreakdowns = converter("taxBreakdown", "feeBreakdown")
        var gainsTax = 0.0
        var withholding = 0.0
        var transactionTax = 0.0
        var otherTaxes = 0.0
        var brokerFees = 0.0
        var managementFees = 0.0
        var otherFees = 0.0
        // The taxes on a tax row and the fees on a fee row count in the totals as well as the
        // row's amount; the breakdown adds them after the loop (Astra report 1, finding 19).
        var taxRowTaxes = 0.0
        var feeRowFees = 0.0
        for investment in summaries {
            for transaction in try transactions(investment) where isYear(transaction, year) {
                let currency = transaction.text("currency")
                let taxes = convertBreakdowns(Self.number(transaction["taxes"]), currency)
                if isType(transaction, "sell"), taxes > 0 {
                    let exchangeTax = try recordedSellExchangeTax(
                        investment, transaction, table, convertBreakdowns, gainsTaxActive: gainsTaxActive, euro: euro)
                    if exchangeTax > 0 { transactionTax += exchangeTax }
                    if taxes - exchangeTax > 0 {
                        if gainsTaxActive { gainsTax += taxes - exchangeTax } else { otherTaxes += taxes - exchangeTax }
                    }
                } else if isType(transaction, "dividend"), taxes > 0 {
                    withholding += taxes
                } else if isType(transaction, "buy"), taxes > 0 {
                    transactionTax += taxes
                } else if isType(transaction, "tax") {
                    otherTaxes += convertBreakdowns(Self.number(transaction["amount"]), currency)
                    if taxes > 0 { taxRowTaxes += taxes }
                } else if taxes > 0 {
                    otherTaxes += taxes
                }
                let fees = convertBreakdowns(Self.number(transaction["fees"]), currency)
                if isType(transaction, "buy") || isType(transaction, "sell"), fees > 0 {
                    brokerFees += fees
                } else if isType(transaction, "fee") {
                    managementFees += convertBreakdowns(Self.number(transaction["amount"]), currency)
                    if fees > 0 { feeRowFees += fees }
                } else if fees > 0 {
                    otherFees += fees
                }
            }
        }
        otherTaxes += taxRowTaxes
        managementFees += feeRowFees

        var assetClasses: [String] = []
        var byAsset: [String: (taxes: Double, fees: Double)] = [:]
        for (investment, cost) in zip(summaries, costs) {
            let assetClass = investment["assetClass"]?.wireString ?? "undefined"
            if byAsset[assetClass] == nil { assetClasses.append(assetClass) }
            var bucket = byAsset[assetClass] ?? (0, 0)
            bucket.taxes += cost.taxes
            bucket.fees += cost.fees
            byAsset[assetClass] = bucket
        }
        var periods: [String] = []
        var months: [String: (taxes: Double, fees: Double)] = [:]
        let convertTrend = converter("yearlyCostTrend")
        for investment in summaries {
            for transaction in try transactions(investment) where isYear(transaction, year) {
                guard let date = transaction.text("date"), !date.isEmpty else { continue }
                let period = String(decoding: Array(date.utf16.prefix(7)), as: UTF16.self)
                if months[period] == nil { periods.append(period) }
                var month = months[period] ?? (0, 0)
                let currency = transaction.text("currency")
                if isType(transaction, "tax") { month.taxes += convertTrend(Self.number(transaction["amount"]), currency) }
                month.taxes += convertTrend(Self.number(transaction["taxes"]), currency)
                if isType(transaction, "fee") { month.fees += convertTrend(Self.number(transaction["amount"]), currency) }
                month.fees += convertTrend(Self.number(transaction["fees"]), currency)
                months[period] = month
            }
        }

        // `computeRealizedGainSplit`
        let convertSplit = converter("estimates.reyndersEstimate", "estimates.cgtEstimate")
        var reyndersInterest = PrecisionDecimal.zero
        var taxedGains = PrecisionDecimal.zero
        let untaxed: Set<String> = [PortfolioCore.realEstateClass, PortfolioCore.savingsClass]
        for investment in summaries {
            let amount = convertSplit(Self.number(investment["realizedGain"]), investment.text("currency"))
            // The tax is on financial assets: the profit of a property or a savings account has none.
            if amount <= 0 || untaxed.contains(investment.text("assetClass") ?? "") { continue }
            let gain = try PrecisionDecimal(amount)
            let isBond = investment["assetClass"] == .string("bond")
            let override = investment["subjectToReynders"]
            let subject = override == nil || override == .null ? isBond : override.isTruthy
            if subject {
                var portion = 1.0
                if let raw = investment.number("reyndersInterestPortion"), raw >= 0, raw <= 1 { portion = raw }
                reyndersInterest = reyndersInterest.plus(gain.times(try PrecisionDecimal(portion)))
                if gainsTaxActive { taxedGains = taxedGains.plus(gain.times(try PrecisionDecimal(1 - portion))) }
            } else if !isBond || gainsTaxActive {
                taxedGains = taxedGains.plus(gain)
            }
        }
        let split = (reyndersInterest: reyndersInterest.toNumber, gains: taxedGains.toNumber)

        // `computeDividendWht`
        let convertDividend = converter("dividend")
        var incomeTerms: [Double] = []
        var withheldTerms: [Double] = []
        var grossTerms: [Double] = []
        var unknownConventions = 0
        for investment in summaries {
            for transaction in try transactions(investment)
            where isYear(transaction, year) && isType(transaction, "dividend")
                && transaction["income_recognition_role"] != .string("included_in_units")
            {
                let currency = transaction.text("currency")
                let amount = convertDividend(Self.number(transaction["amount"]), currency)
                let taxes = convertDividend(Self.number(transaction["taxes"]), currency)
                incomeTerms.append(amount)
                withheldTerms.append(taxes)
                switch transaction.text("dividend_amount_convention").map(OpenAPI.PortfolioTransaction.DividendAmountConvention.init(rawValue:)) {
                case .gross: grossTerms.append(amount)
                case .net: grossTerms.append(amount + taxes)
                case .unknownValue, .unknown, nil: unknownConventions += 1
                }
            }
        }
        // lint:allow string-literal-compare the filing status as the tax profile stores it
        let married = filingStatus == "married_joint"
        let withheld = try sum(withheldTerms)
        let grossBase = unknownConventions > 0 ? nil : try sum(grossTerms)
        let dividendExemption = try PrecisionDecimal(table.dividendExemption * euro)
        let exemption = married ? dividendExemption.times(PrecisionDecimal(2)) : dividendExemption
        let withholdingRate = try PrecisionDecimal(table.dividendWHTRate)
        let reclaim = grossBase.map { PrecisionDecimal.min(withheld, PrecisionDecimal.min($0, exemption).times(withholdingRate)) }
        let netCost = reclaim.map { PrecisionDecimal.max(withheld.minus($0), .zero) }
        func optional(_ value: PrecisionDecimal?) -> WireValue { value.map { number($0.toNumber) } ?? .null }
        let dividend = TaxJSON.object([
            ("totalDividendIncome", number(try sum(incomeTerms).toNumber)),
            ("dividendWhtRecorded", number(withheld.toNumber)), ("grossDividendBase", optional(grossBase)),
            ("grossDividendWht", number(withheld.toNumber)), ("dividendWhtReclaim", optional(reclaim)),
            ("dividendWhtNetCost", optional(netCost)), ("unknownDividendConventionCount", .int(unknownConventions)),
            ("dividendExemption", number(table.dividendExemption * euro)),
        ])

        // Estimates
        let convertRecorded = converter("estimates.tobRecorded")
        var recordedTerms: [Double] = []
        let convertAuto = converter("estimates.tobAutoEstimate")
        var autoLegs: [PrecisionDecimal] = []
        for investment in summaries {
            for transaction in try transactions(investment) where isYear(transaction, year) {
                if isType(transaction, "buy") {
                    recordedTerms.append(
                        convertRecorded(Self.number(transaction["taxes"]), transaction.text("currency")))
                } else if isType(transaction, "sell") {
                    recordedTerms.append(
                        try recordedSellExchangeTax(
                            investment, transaction, table, convertRecorded, gainsTaxActive: gainsTaxActive, euro: euro))
                }
            }
        }
        for investment in summaries {
            guard let parameters = exchangeTaxRate(investment, table) else { continue }
            for transaction in try transactions(investment)
            where (isType(transaction, "buy") || isType(transaction, "sell")) && isYear(transaction, year) {
                autoLegs.append(try statutoryExchangeTax(parameters, transaction, convertAuto, euro: euro))
            }
        }
        let convertAccount = converter("estimates.tacrEstimate")
        // A property or a savings account is not in a securities account.
        let accountValue = try sum(
            summaries.filter { !untaxed.contains($0.text("assetClass") ?? "") }
                .map { convertAccount(Self.number($0["currentValue"]), $0.text("currency")) })
        let accountTax =
            accountValue.lt(try PrecisionDecimal(table.securitiesAccountTaxThreshold * euro))
            ? 0 : accountValue.times(try PrecisionDecimal(table.securitiesAccountTaxRate)).toNumber
        var reyndersEstimate = 0.0
        if TaxMath.isNonZero(table.reyndersTaxRate), split.reyndersInterest > 0 {
            reyndersEstimate = try PrecisionDecimal(split.reyndersInterest).times(PrecisionDecimal(table.reyndersTaxRate)).toNumber
        }
        var gainsEstimate = 0.0
        if gainsTaxActive, split.gains > 0 {
            let exempt = (married ? table.capitalGainsTaxExemptionMarried : table.capitalGainsTaxExemptionSingle) * euro
            gainsEstimate =
                PrecisionDecimal.max(try PrecisionDecimal(split.gains).minus(PrecisionDecimal(exempt)), .zero)
                .times(try PrecisionDecimal(table.capitalGainsTaxRate)).toNumber
        }
        let estimates = TaxJSON.object([
            ("tobRecorded", number(try sum(recordedTerms).toNumber)),
            ("tobAutoEstimate", number(autoLegs.reduce(PrecisionDecimal.zero) { $0.plus($1) }.toNumber)),
            ("tacrEstimate", number(accountTax)), ("reyndersEstimate", number(reyndersEstimate)),
            ("cgtEstimate", number(gainsEstimate)),
        ])

        let convertRealized = converter("investmentBreakdown")
        let yearPrefix = yearText + "-"
        let hasInKindIncome = try summaries.contains { investment in
            try transactions(investment).contains {
                $0["income_recognition_role"] == .string("included_in_units")
                    && ($0.text("date")?.hasPrefix(yearPrefix) ?? false)
            }
        }
        func symbol(_ investment: WireObject) -> WireValue { investment["symbol"] ?? .null }
        typealias AssetRow = (assetClass: String, taxes: Double, fees: Double, total: Double)
        var unsortedAssetRows: [AssetRow] = []
        for assetClass in assetClasses {
            let bucket: (taxes: Double, fees: Double) = byAsset[assetClass] ?? (0, 0)
            let total: Double = bucket.taxes + bucket.fees
            if total > 0 { unsortedAssetRows.append((assetClass, bucket.taxes, bucket.fees, total)) }
        }
        let assetRows: [AssetRow] = stableSorted(unsortedAssetRows) { $0.total > $1.total }
        // Every investment's gain is converted, also those the breakdown then leaves out.
        let realizedGains = summaries.map {
            convertRealized(TaxMath.orZero($0.number("realizedGain")), $0.text("currency"))
        }
        typealias InvestmentRow = (investment: WireObject, cost: Costs, realizedGain: Double)
        var unsortedInvestmentRows: [InvestmentRow] = []
        for index in summaries.indices where costs[index].total > 0 {
            unsortedInvestmentRows.append((summaries[index], costs[index], realizedGains[index]))
        }
        let investmentRows: [InvestmentRow] = stableSorted(unsortedInvestmentRows) { $0.cost.total > $1.cost.total }
        let percent = TaxJSON.object([
            ("securitiesAccountTaxRate", number(table.securitiesAccountTaxRate * 100)),
            ("capitalGainsTaxRate", number(table.capitalGainsTaxRate * 100)),
            ("reyndersTaxRate", number(table.reyndersTaxRate * 100)),
            ("dividendWHTRate", number(table.dividendWHTRate * 100)),
        ])
        func texts(_ values: Set<String>) -> WireValue {
            .array(values.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }.map(WireValue.string))
        }
        return TaxJSON.object([
            ("year", number(year)), ("currency", .string(currency)), ("isEmpty", .bool(summaries.isEmpty)),
            ("hasProfile", .bool(hasProfile)), ("hasInKindIncomeUnclassified", .bool(hasInKindIncome)),
            (
                "totals",
                TaxJSON.object([
                    ("totalTaxes", number(totalTaxes)), ("totalFees", number(totalFees)),
                    ("totalTaxesAndFees", number(totalTaxes + totalFees)),
                    ("totalRecordedTaxes", number(TaxMath.sum(costs, \.recordedTaxes))),
                    ("totalRecordedFees", number(TaxMath.sum(costs, \.recordedFees))),
                    ("totalManualTaxes", number(totalManualTaxes)), ("totalManualFees", number(totalManualFees)),
                    ("totalManualCosts", number(totalManualTaxes + totalManualFees)),
                    ("totalRealizedGain", number(totalRealizedGain)),
                    ("totalUnrealizedGain", number(totalUnrealizedGain)),
                    ("effectiveTaxRate", number(totalRealizedGain > 0 ? (totalTaxes / totalRealizedGain) * 100 : 0)),
                    ("totalPIT", number(incomeTax)), ("portfolioTaxesPlusPIT", number(incomeTax + totalTaxes)),
                ])
            ),
            (
                "taxBreakdown",
                entries([
                    ("tax.capitalGainsTax", gainsTax), ("tax.dividendWithholding", withholding),
                    ("tax.transactionTax", transactionTax), ("tax.otherTaxes", otherTaxes),
                    ("tax.manualTaxAdjustments", totalManualTaxes),
                ])
            ),
            (
                "feeBreakdown",
                entries([
                    ("tax.brokerFees", brokerFees), ("tax.managementFees", managementFees), ("tax.otherFees", otherFees),
                    ("tax.manualFeeAdjustments", totalManualFees),
                ])
            ),
            (
                "taxByAssetClass",
                .array(
                    assetRows.map {
                        TaxJSON.object([
                            ("assetClass", .string($0.0)), ("taxes", number($0.1)), ("fees", number($0.2)),
                            ("total", number($0.3)),
                        ])
                    })
            ),
            (
                "investmentBreakdown",
                .array(
                    investmentRows.map { investment, cost, realizedGain in
                        TaxJSON.object([
                            ("id", investment["id"]), ("name", investment["name"]), ("symbol", symbol(investment)),
                            ("assetClass", investment["assetClass"]), ("recordedTaxes", number(cost.recordedTaxes)),
                            ("recordedFees", number(cost.recordedFees)), ("manualTaxes", number(cost.manualTaxes)),
                            ("manualFees", number(cost.manualFees)), ("taxes", number(cost.taxes)),
                            ("fees", number(cost.fees)), ("total", number(cost.total)),
                            ("realizedGain", number(realizedGain)), ("currency", .string(currency)),
                        ])
                    })
            ),
            (
                "yearlyCostTrend",
                .array(
                    periods.sorted(by: TaxMath.precedes).map { period in
                        let month = months[period] ?? (0, 0)
                        return TaxJSON.object([
                            ("period", .string(period)), ("taxes", number(month.taxes)), ("fees", number(month.fees)),
                        ])
                    })
            ),
            ("dividend", dividend), ("estimates", estimates),
            (
                "taxTable",
                TaxJSON.object([
                    ("securitiesAccountTaxRate", number(table.securitiesAccountTaxRate)),
                    ("capitalGainsTaxRate", number(table.capitalGainsTaxRate)),
                    ("reyndersTaxRate", number(table.reyndersTaxRate)), ("dividendWHTRate", number(table.dividendWHTRate)),
                    ("securitiesAccountTaxThreshold", number(table.securitiesAccountTaxThreshold * euro)),
                    ("badgePercent", percent),
                ])
            ),
            (
                "summaries",
                .array(
                    summaries.map {
                        TaxJSON.object([
                            ("id", $0["id"]), ("name", $0["name"]), ("symbol", symbol($0)),
                            ("assetClass", $0["assetClass"]), ("currency", $0["currency"] ?? .string("EUR")),
                        ])
                    })
            ),
            ("unconvertedCurrencies", texts(missing.currencies)), ("incompleteFigures", texts(missing.figures)),
        ])
    }
}

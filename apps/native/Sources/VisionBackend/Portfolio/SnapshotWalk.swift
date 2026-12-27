import Foundation
import VisionNativeCore

extension SnapshotBuilder {
    /// Everything the day walk reads, so that the walk itself needs no connection.
    struct Source: Sendable {
        fileprivate let firstDateYmd: String
        fileprivate let todayYmd: String
        fileprivate let unitRows: [SQLRow]
        fileprivate let allTxRows: [UnionRow]
        fileprivate let fixedIncomeRows: [SQLRow]
        fileprivate let priceHistoryRows: [SQLRow]
        fileprivate let inflationRows: [SQLRow]
        fileprivate let fxRows: [SQLRow]
        fileprivate let fxHistoryRows: [SQLRow]

        /// The tables the rows come from.
        static let tables = [
            "investments", "portfolio_transactions", "portfolio_asset_transfers", "portfolio_asset_adjustments",
            "asset_price_history", "belgian_inflation_rates", "exchange_rates",
        ]
    }

    /// The rows of the walk, or nil without any portfolio data.
    static func source(_ session: BackendSession) throws -> Source? {
        guard let firstDateYmd = try firstDataDate(session) else { return nil }

        // The walk and the queries both end on the app-zone calendar day (ADR-009).
        let todayYmd = session.today()

        let unitRows = try session.rows(
            """
            SELECT i.id, COALESCE(i.currency, 'EUR') AS currency, \
            COALESCE(i.current_price, '0') AS current_price, i.current_price IS NULL AS has_no_quote, i.asset_class \
            FROM investments AS i \
            WHERE i.is_active = 1 AND i.asset_class IN ('stock', 'etf', 'crypto', 'metals')
            """)
        let allTxRows = try unionRows(session, from: firstDateYmd, to: todayYmd)
        let fixedIncomeRows = try session.rows(
            """
            SELECT id, COALESCE(currency, 'EUR') AS currency, \
            COALESCE(current_price, '0') AS current_price, \
            COALESCE(interest_rate, '0') AS interest_rate, asset_class, \
            COALESCE(ts_date(created_at), ?) AS active_from \
            FROM investments \
            WHERE is_active = 1 AND asset_class IN ('savings', 'bond', 'real_estate')
            """,
            [.text(firstDateYmd)])
        let priceHistoryRows = try session.rows(
            """
            SELECT investment_id, price_date AS day, close_price \
            FROM asset_price_history \
            WHERE price_date >= ? AND price_date <= ? ORDER BY investment_id, price_date
            """,
            [.text(firstDateYmd), .text(todayYmd)])
        let inflationRows = try session.rows(
            """
            SELECT to_char(month_date, 'YYYY-MM') AS month, monthly_rate \
            FROM belgian_inflation_rates WHERE month_date >= ? ORDER BY month_date
            """,
            [.text(firstDateYmd)])
        let fxRows = try session.rows(
            "SELECT currency_code, rate_to_eur FROM exchange_rates WHERE is_latest = 1")
        // From the last rate before the first day on: a first trade in a weekend converts at
        // Friday's rate, not at today's.
        let fxHistoryRows = try session.rows(
            """
            SELECT currency_code, to_char(rate_date, 'YYYY-MM-DD') AS day, rate_to_eur FROM ( \
            SELECT currency_code, rate_date, rate_to_eur FROM exchange_rates WHERE rate_date >= ?1 \
            UNION ALL \
            SELECT currency_code, max(rate_date), rate_to_eur FROM exchange_rates WHERE rate_date < ?1 \
            GROUP BY currency_code) ORDER BY currency_code, rate_date
            """,
            [.text(firstDateYmd)])
        return Source(
            firstDateYmd: firstDateYmd, todayYmd: todayYmd, unitRows: unitRows, allTxRows: allTxRows,
            fixedIncomeRows: fixedIncomeRows, priceHistoryRows: priceHistoryRows, inflationRows: inflationRows,
            fxRows: fxRows, fxHistoryRows: fxHistoryRows)
    }

    /// The walk over the rows `session` holds now; none without any portfolio data.
    static func computeDailySnapshots(
        _ targetCurrency: String, _ session: BackendSession  // lint:allow raw-currency the target currency the walk converts to, from the service's parameter
    ) throws -> [Row] {
        try source(session).map { try computeDailySnapshots(targetCurrency, $0) } ?? []
    }

    /// `computeDailySnapshots`: the day walk from the first data date to today, over the
    /// loaded rows. Pure data computation — no writes. The money accumulators stay exact
    /// decimals, as float drift compounds across a multi-year walk and is persisted into
    /// `portfolio_performance_snapshots`.
    static func computeDailySnapshots(
        _ targetCurrency: String, _ source: Source, leavingOut: Set<Double> = []  // lint:allow raw-currency the target currency the walk converts to, from the service's parameter
    ) throws -> [Row] {
        let (firstDateYmd, todayYmd) = (source.firstDateYmd, source.todayYmd)

        // --- Build lookup maps ---

        var fxRates: [String: Double] = ["EUR": 1]
        for row in source.fxRows {
            let rate = nanToZero(number(text: try row.optionalText("rate_to_eur")))
            if rate > 0 { fxRates[try row.text("currency_code").uppercased()] = rate }
        }
        /// Whether amounts in `currency` have a value here. A holding without a stored rate is left
        /// out of the history, as the live summary leaves it out: 1:1 would be wrong by any factor.
        func hasRate(_ currency: String) -> Bool {
            let from = currency.isEmpty ? "EUR" : currency.uppercased()
            let to = targetCurrency.uppercased()
            return from == to || (fxRates[from] != nil && fxRates[to] != nil)
        }

        var unitInvestments: [UnitInvestment] = []
        var investmentsById: [Double: UnitInvestment] = [:]
        var withoutQuote: Set<Double> = []
        for row in source.unitRows {
            let investment = UnitInvestment(
                id: Double(try row.optionalInt64("id") ?? 0),
                currency: try row.text("currency"),
                currentPrice: nanToZero(number(text: try row.optionalText("current_price"))),
                assetClass: try row.text("asset_class"))
            guard hasRate(investment.currency), !leavingOut.contains(investment.id) else { continue }
            if try row.bool("has_no_quote") { withoutQuote.insert(investment.id) }
            unitInvestments.append(investment)
            investmentsById[investment.id] = investment
        }

        var nonUnitInvestments: [NonUnitInvestment] = []
        var nonUnitInvestmentsById: [Double: NonUnitInvestment] = [:]
        for row in source.fixedIncomeRows {
            let investment = NonUnitInvestment(
                id: Double(try row.optionalInt64("id") ?? 0),
                currency: try row.text("currency"),
                currentPrice: nanToZero(number(text: try row.optionalText("current_price"))),
                interestRate: nanToZero(number(text: try row.optionalText("interest_rate"))),
                assetClass: try row.text("asset_class"),
                activeFrom: dayPart(try row.text("active_from")))
            guard hasRate(investment.currency) else { continue }
            nonUnitInvestments.append(investment)
            nonUnitInvestmentsById[investment.id] = investment
        }
        /// Money in a currency without a stored rate, and none noted on the trade itself.
        func isUnrated(_ row: UnionRow) -> Bool {
            let currency = investmentsById[row.investmentId]?.currency ?? nonUnitInvestmentsById[row.investmentId]?.currency
            return !hasRate(row.currency) && row.currency.uppercased() != (currency ?? "EUR").uppercased()
                && !((row.fxRateToEur ?? 0) > 0)
                && [row.amount, row.fees, row.taxes].contains { !decimalFrom($0).isZero }
        }
        // Such a trade leaves the cost of the holding unknown. A share still has the value of its
        // quote, which then counts as put in, so it shows no gain; savings, bonds and property are
        // worth what was put in, so nothing is known of them, as in the live summary.
        let unrated = Set(source.allTxRows.filter(isUnrated).map(\.investmentId))
        nonUnitInvestments.removeAll { unrated.contains($0.id) }
        for id in unrated { nonUnitInvestmentsById[id] = nil }
        let allTxRows = source.allTxRows.filter {
            investmentsById[$0.investmentId] != nil || nonUnitInvestmentsById[$0.investmentId] != nil
        }

        var priceHistoryByInvestment: [Double: [String: Double]] = [:]
        var priceHistorySortedDays: [Double: [String]] = [:]
        for row in source.priceHistoryRows {
            let invId = Double(try row.optionalInt64("investment_id") ?? 0)
            let day = try row.text("day")
            priceHistoryByInvestment[invId, default: [:]][day] =
                nanToZero(number(text: try row.optionalText("close_price")))
            priceHistorySortedDays[invId, default: []].append(day)
        }
        for (id, days) in priceHistorySortedDays {
            priceHistorySortedDays[id] = days.sorted()
        }

        var inflationByMonth: [String: Double] = [:]
        for row in source.inflationRows {
            inflationByMonth[try row.text("month")] =
                nanToZero(number(text: try row.optionalText("monthly_rate")))
        }

        var fxHistoryByCurrency: [String: [String: Double]] = [:]
        var fxHistorySortedDays: [String: [String]] = [:]
        for row in source.fxHistoryRows {
            guard let cur = try row.optionalText("currency_code"), !cur.isEmpty else { continue }
            let rate = nanToZero(number(text: try row.optionalText("rate_to_eur")))
            guard rate > 0 else { continue }
            let day = try row.text("day")
            fxHistoryByCurrency[cur, default: [:]][day] = rate
            fxHistorySortedDays[cur, default: []].append(day)
        }
        for (currency, days) in fxHistorySortedDays {
            fxHistorySortedDays[currency] = days.sorted()
        }

        // { day: tx[] }. Histories without custody replay same-day acquisitions before
        // sells, so legacy oversells cannot leave phantom units after a later buy; custody
        // histories retain the shared event-ID order the lot replay requires.
        var txByDay: [String: [TxEntry]] = [:]
        var custodyInvestments: [Double] = []
        for row in allTxRows {
            if row.type == "asset_transfer" || row.type == "asset_adjustment" {  // lint:allow string-literal-compare the union row types the walk dispatches on
                if !custodyInvestments.contains(row.investmentId) {
                    custodyInvestments.append(row.investmentId)
                }
            }
        }
        for row in allTxRows {
            txByDay[row.day, default: []].append(
                TxEntry(
                    investmentId: row.investmentId,
                    id: number(text: row.id),
                    type: row.type,
                    amount: decimalFrom(row.amount),
                    units: decimalFrom(row.units),
                    accountId: row.accountId,
                    sourceAccountId: row.sourceAccountId,
                    destinationAccountId: row.destinationAccountId,
                    feeUnits: decimalFrom(row.feeUnits),
                    fees: decimalFrom(row.fees),
                    taxes: decimalFrom(row.taxes),
                    incomeRecognitionRole: row.incomeRecognitionRole,
                    currency: row.currency,
                    fxRateToEur: row.fxRateToEur,
                    closesPosition: row.closesPosition))
        }
        for (day, dayTxs) in txByDay {
            // A split counts units before and after it, so a day with one keeps the entry order
            // that the live summary replays.
            let splitToday = Set(dayTxs.filter { $0.type == "split" }.map(\.investmentId))  // lint:allow string-literal-compare the walk's unit-event types
            // Array.prototype.sort is stable: equal keys keep the union's input order.
            txByDay[day] = indexedSort(dayTxs.enumerated().map { ($0.element, $0.offset) }) {
                left, right in
                let (a, ai) = left
                let (b, bi) = right
                if a.investmentId != b.investmentId {
                    return a.investmentId < b.investmentId
                }
                if custodyInvestments.contains(a.investmentId) || splitToday.contains(a.investmentId) {
                    if a.id != b.id { return a.id < b.id }
                } else if (a.type == "sell") != (b.type == "sell") {  // lint:allow string-literal-compare the replay's sell-last rule
                    return a.type != "sell"
                }
                return ai < bi
            }
        }

        var txnsByInvestment: [Double: [PortfolioCore.Txn]] = [:]
        for dayTxs in txByDay.values {
            for tx in dayTxs {
                txnsByInvestment[tx.investmentId, default: []].append(
                    PortfolioCore.Txn(type: tx.type, date: "", accountId: tx.accountId))
            }
        }
        var fullyAssignedUnitInvestments: Set<Double> = []
        for (investmentId, rows) in txnsByInvestment {
            if investmentsById[investmentId] != nil,
                PortfolioCore.areLotsFullyAssigned(rows)
            {
                fullyAssignedUnitInvestments.insert(investmentId)
            }
        }

        // --- Day walk helpers ---

        /// `rateToEurOnOrBefore`.
        func rateToEurOnOrBefore(_ currency: String, _ day: String?) -> Double {
            let cur = currency.isEmpty ? "EUR" : currency.uppercased()
            if cur == "EUR" { return 1 }  // lint:allow string-literal-compare the currency code the walk dispatches on
            let latestRate = fxRates[cur]
            let latest = latestRate.map { $0 > 0 ? $0 : 1 } ?? 1
            guard let day, day != todayYmd else { return latest }

            if let byDay = fxHistoryByCurrency[cur] {
                if let exactRate = byDay[day], exactRate > 0 { return exactRate }
                if let bestDay = latestDayOnOrBefore(fxHistorySortedDays[cur] ?? [], day),
                    let bestRate = byDay[bestDay], bestRate > 0
                {
                    return bestRate
                }
            }
            return latest
        }

        /// `convertAmount`, into the target currency unless `toCurrency` names another.
        func convertAmount(
            _ amount: PrecisionDecimal, _ fromCurrency: String, _ fxRateToEur: Double?,  // lint:allow raw-currency the transaction's raw wire currency, as the TypeScript service reads it
            _ asOfDay: String?, to toCurrency: String? = nil  // lint:allow raw-currency the investment's raw wire currency, as above
        ) -> PrecisionDecimal {
            let from = fromCurrency.isEmpty ? "EUR" : fromCurrency.uppercased()
            let to = (toCurrency ?? targetCurrency).uppercased()
            if from == to { return amount }
            let rateTo = to == "EUR" ? PrecisionDecimal.one : decimal(rateToEurOnOrBefore(to, asOfDay))  // lint:allow string-literal-compare the currency code the conversion dispatches on
            let storedRate = fxRateToEur.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let rateFrom = storedRate.map(decimal) ?? decimal(rateToEurOnOrBefore(from, asOfDay))
            return (try? amount.times(rateFrom).dividedBy(rateTo)) ?? .zero
        }

        /// `txFallbackPrice`.
        func txFallbackPrice(
            _ tx: TxEntry, _ invCurrency: String?, _ asOfDay: String  // lint:allow raw-currency the investment's raw wire currency, as the TypeScript service reads it
        ) -> Double {
            let from = tx.currency.isEmpty ? "EUR" : tx.currency.uppercased()
            let to = (invCurrency ?? "EUR").isEmpty ? "EUR" : (invCurrency ?? "EUR").uppercased()
            let perUnit = (try? tx.amount.dividedBy(tx.units)) ?? .zero
            if from == to { return perUnit.toNumber }
            let storedRate = tx.fxRateToEur.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
            let rateFrom = storedRate ?? rateToEurOnOrBefore(from, asOfDay)
            let rateTo = to == "EUR" ? 1 : rateToEurOnOrBefore(to, asOfDay)  // lint:allow string-literal-compare the currency code the fallback price dispatches on
            return ((try? perUnit.times(decimal(rateFrom)).dividedBy(decimal(rateTo))) ?? .zero)
                .toNumber
        }

        /// `resolvePrice`.
        func resolvePrice(
            _ inv: UnitInvestment, _ day: String, _ lastKnownPrice: [Double: Double]
        ) -> Double {
            let histPrices = priceHistoryByInvestment[inv.id]
            let lastKnown = lastKnownPrice[inv.id].flatMap { $0 > 0 ? $0 : nil }
            guard let histPrices else {
                return lastKnown ?? inv.currentPrice
            }
            if let exactPrice = histPrices[day], exactPrice != 0 { return exactPrice }
            if let bestDay = latestDayOnOrBefore(priceHistorySortedDays[inv.id] ?? [], day),
                let bestPrice = histPrices[bestDay]
            {
                return bestPrice
            }
            return lastKnown ?? inv.currentPrice
        }

        // --- Main day loop ---

        var allDays: [String] = []
        let firstDayNumber = dayNumber(firstDateYmd)
        let todayDayNumber = dayNumber(todayYmd)
        if firstDayNumber <= todayDayNumber {
            for dayOffset in firstDayNumber...todayDayNumber {
                allDays.append(civilDay(dayOffset))
            }
        }

        var unitsByInvestment: [Double: PrecisionDecimal] = [:]
        var unitsByInvestmentPartition: [Double: OrderedPartitions<PrecisionDecimal>] = [:]
        var fxNeutralState: [Double: OrderedPartitions<FxNeutral>] = [:]

        func partitionKey(_ tx: TxEntry) -> Double? {
            fullyAssignedUnitInvestments.contains(tx.investmentId) ? tx.accountId : nil
        }
        func partitionUnits(_ investmentId: Double) -> OrderedPartitions<PrecisionDecimal> {
            if unitsByInvestmentPartition[investmentId] == nil {
                unitsByInvestmentPartition[investmentId] = OrderedPartitions()
            }
            return unitsByInvestmentPartition[investmentId] ?? OrderedPartitions()
        }
        func refreshTotalUnits(_ investmentId: Double) {
            unitsByInvestment[investmentId] = partitionUnits(investmentId).entries.reduce(
                PrecisionDecimal.zero) { $0.plus($1.value ?? .zero) }
        }
        func neutralPartitions(_ investmentId: Double) -> OrderedPartitions<FxNeutral> {
            if fxNeutralState[investmentId] == nil {
                fxNeutralState[investmentId] = OrderedPartitions()
            }
            return fxNeutralState[investmentId] ?? OrderedPartitions()
        }

        /// `adjustmentLegs`: the projected `asset_fee` / `unit_reversal` legs of every
        /// custody investment, keyed `investmentId:legId`.
        var adjustmentLegs: [String: PortfolioCore.Txn] = [:]
        // Only a consumed lot reads this, so a history without custody events skips it.
        var acquisitionsById: [Double: UnionRow] = [:]
        if !custodyInvestments.isEmpty {
            for row in allTxRows {
                let id = number(text: row.id)
                if acquisitionsById[id] == nil { acquisitionsById[id] = row }
            }
        }
        for investmentId in custodyInvestments {
            guard fullyAssignedUnitInvestments.contains(investmentId) else {
                throw SnapshotError("Asset custody snapshot history is not fully assigned")
            }
            let originalRows = allTxRows
                .filter { $0.investmentId == investmentId }
                .map { row -> PortfolioCore.Txn in
                    PortfolioCore.Txn(
                        id: number(text: row.id),
                        type: row.type,
                        date: row.day,
                        fxMultiplier: PortfolioCore.Numeric.text(
                            convertAmount(
                                PrecisionDecimal.one, row.currency, row.fxRateToEur, row.day).toFixed),
                        nativeCurrency: row.currency,
                        units: .text(row.units),
                        amount: .text(row.amount),
                        fees: .text(row.fees),
                        taxes: .text(row.taxes),
                        incomeRecognitionRole: row.incomeRecognitionRole,
                        accountId: row.accountId,
                        sourceAccountId: row.sourceAccountId,
                        destinationAccountId: row.destinationAccountId,
                        feeUnits: .text(row.feeUnits),
                        adjustmentKind: row.adjustmentKind,
                        basisPolicy: row.basisPolicy,
                        eligibleSourceRecordHashes: row.eligibleSourceRecordHashes,
                        sourceRecordHash: row.sourceRecordHash,
                        currency: row.currency)
                }
            let streams = try PortfolioCustody.projectAssetTransferPartitions(originalRows)
            for (_, legs) in streams.entries {
                for leg in legs
                where leg.type == "asset_fee" || leg.type == "unit_reversal" {  // lint:allow string-literal-compare the projected leg types the walk collects
                    adjustmentLegs["\(Int(investmentId)):\(Int(leg.id ?? 0))"] = leg
                }
            }
        }

        var cumulativeInvested = PrecisionDecimal.zero
        var netIncome = PrecisionDecimal.zero
        var investedBySleeve: [String: PrecisionDecimal] = sleeveAccumulator()
        var cumulativeInflation = PrecisionDecimal.one
        var lastInflationMonth = ""
        var lastKnownPrice: [Double: Double] = [:]
        var snapshots: [Row] = []

        var nonUnitState: [Double: NonUnitState] = [:]
        for inv in nonUnitInvestments { nonUnitState[inv.id] = NonUnitState(assetClass: inv.assetClass) }
        // A gift is principal for savings and bonds only, as in the live summary: a property that was
        // only a gift keeps its current_price.
        let fixedIncomeIds = Set(nonUnitInvestments.filter { fixedIncomeClasses.contains($0.assetClass) }.map(\.id))
        let investmentsWithPrincipal = Set(
            allTxRows.filter {
                (fixedIncomeIds.contains($0.investmentId) ? ["buy", "gift", "sell"] : ["buy", "sell"]).contains($0.type)
            }.map(\.investmentId))

        for day in allDays {
            for tx in txByDay[day] ?? [] {
                // An unknown cost adds nothing; the value counts as put in below.
                let hasCost = !unrated.contains(tx.investmentId)
                let converted = hasCost ? convertAmount(tx.amount, tx.currency, tx.fxRateToEur, day) : .zero
                if hasCost {
                    let costs = convertAmount(tx.fees.plus(tx.taxes), tx.currency, tx.fxRateToEur, day)
                    netIncome = netIncome.minus(costs)
                    if tx.type == "fee" || tx.type == "tax" {  // lint:allow string-literal-compare the walk's income types
                        netIncome = netIncome.minus(converted)
                    } else if ["interest", "rent_income"].contains(tx.type)
                        || (tx.type == "dividend"  // lint:allow string-literal-compare the walk's income types
                            && tx.incomeRecognitionRole != PortfolioCore.includedInUnitsRole)
                    {
                        netIncome = netIncome.plus(converted)
                    }
                }
                let inv = investmentsById[tx.investmentId]
                let nonUnitInv = nonUnitInvestmentsById[tx.investmentId]
                nonUnitState[tx.investmentId]?.closePrincipalSegment(day)
                // The amount in the non-unit investment's own currency.
                let native = nonUnitInv.map {
                    convertAmount(tx.amount, tx.currency, tx.fxRateToEur, day, to: $0.currency)
                } ?? .zero

                if tx.type == "buy" || tx.type == "gift" {  // lint:allow string-literal-compare the walk's invested-capital types
                    cumulativeInvested = cumulativeInvested.plus(converted)
                    addToSleeve(&investedBySleeve, inv?.assetClass, converted)
                    let key = partitionKey(tx)
                    var partitions = partitionUnits(tx.investmentId)
                    partitions[key] = (partitions[key] ?? .zero).plus(tx.units)
                    unitsByInvestmentPartition[tx.investmentId] = partitions
                    refreshTotalUnits(tx.investmentId)
                    if hasCost, tx.units.gt(.zero), tx.amount.gt(.zero) {
                        lastKnownPrice[tx.investmentId] = txFallbackPrice(tx, inv?.currency, day)
                    }

                    if inv != nil, hasCost, tx.amount.gt(.zero) {
                        var states = neutralPartitions(tx.investmentId)
                        var fxs = states[key] ?? FxNeutral(weight: .zero, weightedRate: .zero)
                        fxs.weight = fxs.weight.plus(tx.amount)
                        fxs.weightedRate = fxs.weightedRate.plus(converted)  // amount × m_i
                        states[key] = fxs
                        fxNeutralState[tx.investmentId] = states
                    }

                    if nonUnitInv != nil {
                        // Live summary: fixed-income uses buy+gift; real_estate uses buy only.
                        let includeForInvested =
                            nonUnitInv?.assetClass != realEstateClass || tx.type == "buy"  // lint:allow string-literal-compare the walk's invested-capital types
                        if includeForInvested {
                            nonUnitState[tx.investmentId]?.add(native, converted: converted)
                        }
                        if tx.type == "buy", nonUnitState[tx.investmentId]?.firstBuyDate == nil {  // lint:allow string-literal-compare the walk's invested-capital types
                            nonUnitState[tx.investmentId]?.firstBuyDate = day
                            if nonUnitState[tx.investmentId]?.segmentStart == nil {
                                nonUnitState[tx.investmentId]?.segmentStart = day
                            }
                        }
                    }
                } else if tx.type == "asset_transfer" {  // lint:allow string-literal-compare the walk's custody types
                    guard fullyAssignedUnitInvestments.contains(tx.investmentId) else {
                        throw SnapshotError("Asset transfer snapshot history is not fully assigned")
                    }
                    var partitions = partitionUnits(tx.investmentId)
                    let sourceUnits = partitions[tx.sourceAccountId] ?? .zero
                    if tx.units.gt(sourceUnits) {
                        throw SnapshotError(
                            "Asset transfer exceeds source holdings during snapshot replay")
                    }
                    let received = tx.units.minus(tx.feeUnits)
                    partitions[tx.sourceAccountId] = sourceUnits.minus(tx.units)
                    partitions[tx.destinationAccountId] =
                        (partitions[tx.destinationAccountId] ?? .zero).plus(received)
                    unitsByInvestmentPartition[tx.investmentId] = partitions
                    var neutral = neutralPartitions(tx.investmentId)
                    if let source = neutral[tx.sourceAccountId], sourceUnits.gt(.zero) {
                        let grossRatio = (try? tx.units.dividedBy(sourceUnits)) ?? .zero
                        let netRatio = (try? received.dividedBy(tx.units)) ?? .zero
                        let movedWeight = source.weight.times(grossRatio)
                        let movedRate = source.weightedRate.times(grossRatio)
                        var updated = source
                        updated.weight = source.weight.minus(movedWeight)
                        updated.weightedRate = source.weightedRate.minus(movedRate)
                        neutral[tx.sourceAccountId] = updated
                        var destination =
                            neutral[tx.destinationAccountId]
                            ?? FxNeutral(weight: .zero, weightedRate: .zero)
                        destination.weight = destination.weight.plus(movedWeight.times(netRatio))
                        destination.weightedRate =
                            destination.weightedRate.plus(movedRate.times(netRatio))
                        neutral[tx.destinationAccountId] = destination
                    }
                    fxNeutralState[tx.investmentId] = neutral
                    refreshTotalUnits(tx.investmentId)
                } else if tx.type == "asset_adjustment" {  // lint:allow string-literal-compare the walk's custody types
                    guard let leg = adjustmentLegs["\(Int(tx.investmentId)):\(Int(tx.id))"] else {
                        throw SnapshotError("Asset adjustment allocation is unavailable")
                    }
                    let key = partitionKey(tx)
                    var partitions = partitionUnits(tx.investmentId)
                    let held = partitions[key] ?? .zero
                    if tx.units.gt(held) {
                        throw SnapshotError("Asset adjustment exceeds snapshot holdings")
                    }
                    partitions[key] = held.minus(tx.units)
                    unitsByInvestmentPartition[tx.investmentId] = partitions
                    refreshTotalUnits(tx.investmentId)
                    if var neutral = neutralPartitions(tx.investmentId)[key],
                        leg.type == "asset_fee"  // lint:allow string-literal-compare the projected leg type the walk reads
                    {
                        // Snapshot FX weights use principal, while canonical lot basis also
                        // includes purchase fees/taxes: remove each consumed original
                        // principal at its original FX, without creating a capital flow.
                        for lot in leg.consumedLots {
                            guard let acquisition = acquisitionsById[lot.acquisitionId] else {
                                throw SnapshotError(
                                    "each consumed lot names an acquisition from the replayed history")
                            }
                            let originalCost = decimalFrom(acquisition.amount)
                                .plus(decimalFrom(acquisition.fees))
                                .plus(decimalFrom(acquisition.taxes))
                            let principalRatio =
                                originalCost.gt(.zero)
                                ? (try? decimalFrom(acquisition.amount)
                                    .dividedBy(originalCost)) ?? .zero
                                : .zero
                            neutral.weight = neutral.weight.minus(
                                lot.costBasis.times(principalRatio))
                            neutral.weightedRate = neutral.weightedRate.minus(
                                lot.costBasisConv.times(principalRatio))
                        }
                        var states = neutralPartitions(tx.investmentId)
                        states[key] = neutral
                        fxNeutralState[tx.investmentId] = states
                    }
                } else if tx.type == "sell" {  // lint:allow string-literal-compare the walk's invested-capital types
                    // Clamp oversells to held units (mirrors calculateCostBasis's
                    // min(units, totalUnits)) so a later buy isn't offset by a negative; the
                    // proceeds scale by consumed/requested units, so invested stays aligned.
                    let key = partitionKey(tx)
                    var partitions = partitionUnits(tx.investmentId)
                    let heldUnits = partitions[key] ?? .zero
                    let consumedUnits = heldUnits.lte(tx.units) ? heldUnits : tx.units
                    let effectiveConverted =
                        inv != nil && tx.units.gt(.zero)
                        ? converted.times((try? consumedUnits.dividedBy(tx.units)) ?? .zero)
                        : converted
                    cumulativeInvested = cumulativeInvested.minus(effectiveConverted)
                    addToSleeve(&investedBySleeve, inv?.assetClass, effectiveConverted.negated)
                    partitions[key] = heldUnits.minus(consumedUnits)
                    unitsByInvestmentPartition[tx.investmentId] = partitions
                    refreshTotalUnits(tx.investmentId)
                    if hasCost, tx.units.gt(.zero), tx.amount.gt(.zero) {
                        lastKnownPrice[tx.investmentId] = txFallbackPrice(tx, inv?.currency, day)
                    }

                    if let fxs = fxNeutralState[tx.investmentId]?[key],
                        heldUnits.gt(.zero), tx.units.gt(.zero)
                    {
                        let factor =
                            (try? heldUnits.minus(consumedUnits).dividedBy(heldUnits)) ?? .zero
                        var scaled = fxs
                        scaled.weight = fxs.weight.times(factor)
                        scaled.weightedRate = fxs.weightedRate.times(factor)
                        var states = neutralPartitions(tx.investmentId)
                        states[key] = scaled
                        fxNeutralState[tx.investmentId] = states
                    }

                    nonUnitState[tx.investmentId]?.withdraw(native, converted: converted, closes: tx.closesPosition, on: day)
                } else if tx.type == "split" {  // lint:allow string-literal-compare the walk's unit-event types
                    // units = new total post-split; invested/cost basis is unchanged. Only
                    // applies once units are held.
                    let heldUnits = unitsByInvestment[tx.investmentId] ?? .zero
                    if heldUnits.gt(.zero), tx.units.gt(.zero) {
                        var partitions = partitionUnits(tx.investmentId)
                        let entries = partitions.entries.filter { ($0.value ?? .zero).gt(.zero) }
                        var allocated = PrecisionDecimal.zero
                        for (index, entry) in entries.enumerated() {
                            let units = entry.value ?? .zero
                            let nextUnits =
                                index == entries.count - 1
                                ? tx.units.minus(allocated)
                                : units.times((try? tx.units.dividedBy(heldUnits)) ?? .zero)
                            allocated = allocated.plus(nextUnits)
                            partitions[entry.key] = nextUnits
                        }
                        unitsByInvestmentPartition[tx.investmentId] = partitions
                        refreshTotalUnits(tx.investmentId)
                        // The last known price is of one old unit: without a newer quote the
                        // position keeps its value.
                        if let price = lastKnownPrice[tx.investmentId] {
                            lastKnownPrice[tx.investmentId] =
                                ((try? decimal(price).times(heldUnits).dividedBy(tx.units)) ?? .zero).toNumber
                        }
                    }
                } else if tx.type == "return_of_capital" {  // lint:allow string-literal-compare the walk's invested-capital types
                    // Returns capital, reducing net invested. Units are unchanged. A bond can
                    // carry units too, but its value is its principal.
                    if nonUnitInv != nil {
                        nonUnitState[tx.investmentId]?.withdraw(native, converted: converted, on: day)
                        cumulativeInvested = cumulativeInvested.minus(converted)
                    } else if (unitsByInvestment[tx.investmentId] ?? .zero).gt(.zero) {
                        cumulativeInvested = cumulativeInvested.minus(converted)
                        addToSleeve(&investedBySleeve, inv?.assetClass, converted.negated)
                    }
                } else if tx.type == "interest" {  // lint:allow string-literal-compare the walk's non-unit types
                    nonUnitState[tx.investmentId]?.payInterest(native, converted: converted, on: day)
                } else if tx.type == "appreciation" {  // lint:allow string-literal-compare the walk's non-unit types
                    nonUnitState[tx.investmentId]?.appreciate(native)
                }
                // income / dividends / fees / taxes: don't alter invested capital
            }

            // Compute portfolio value
            var totalValue = PrecisionDecimal.zero
            var totalValueFxNeutral = PrecisionDecimal.zero
            var valueBySleeve = sleeveAccumulator()
            // What is held without a known cost counts as put in, so it shows no gain.
            var valueWithoutCost = PrecisionDecimal.zero
            var investedToday = investedBySleeve

            let isLatestDay = day == todayYmd

            for inv in unitInvestments {
                let units = unitsByInvestment[inv.id] ?? .zero
                guard units.gt(.zero) else { continue }

                // Latest day: use the live current_price so the headline snapshot value
                // always reconciles with /portfolio-summary, even if the price history
                // lags behind a refresh that updated investments.current_price.
                let price =
                    isLatestDay && inv.currentPrice > 0
                    ? inv.currentPrice
                    : resolvePrice(inv, day, lastKnownPrice)
                guard price > 0 else { continue }

                // Forward-fill last known price
                if let dayPrice = priceHistoryByInvestment[inv.id]?[day], dayPrice > 0 {
                    lastKnownPrice[inv.id] = dayPrice
                }

                // Market value converts at the rate on the day being valued.
                let invValueNative = units.times(decimal(price))
                let invValue = convertAmount(invValueNative, inv.currency, nil, day)
                totalValue = totalValue.plus(invValue)
                addToSleeve(&valueBySleeve, inv.assetClass, invValue)
                if unrated.contains(inv.id) {
                    valueWithoutCost = valueWithoutCost.plus(invValue)
                    addToSleeve(&investedToday, inv.assetClass, invValue)
                }

                // FX-neutral: value the position at its cost-weighted purchase-date rate.
                // Positions with no recorded buy amounts have no purchase rate to lock —
                // they contribute at the day's rate.
                if let fxs = fxNeutralState[inv.id] {
                    var invValueNeutral = PrecisionDecimal.zero
                    for (key, held) in partitionUnits(inv.id).entries {
                        guard let held, held.gt(.zero) else { continue }
                        let state = fxs[key]
                        let nativePartValue = held.times(decimal(price))
                        let partValue =
                            state.map { $0.weight.gt(.zero) } == .some(true)
                            ? (try? nativePartValue.times(state?.weightedRate ?? .zero)
                                .dividedBy(state?.weight ?? .one)) ?? .zero
                            : convertAmount(nativePartValue, inv.currency, nil, day)
                        invValueNeutral = invValueNeutral.plus(partValue)
                    }
                    totalValueFxNeutral = totalValueFxNeutral.plus(invValueNeutral)
                } else {
                    totalValueFxNeutral = totalValueFxNeutral.plus(invValue)
                }
            }

            // Non-unit assets — value mirrors live summary formulas exactly.
            var fixedIncomeValue = PrecisionDecimal.zero
            var fixedIncomeFxNeutral = PrecisionDecimal.zero
            var interestTakenOut = PrecisionDecimal.zero
            for inv in nonUnitInvestments {
                guard let state = nonUnitState[inv.id] else {
                    throw SnapshotError("nonUnitState is seeded for every non-unit investment")
                }
                if inv.assetClass == PortfolioCore.savingsClass {
                    interestTakenOut = interestTakenOut.plus(state.interestTakenOut)
                }
                let isFixedIncome = fixedIncomeClasses.contains(inv.assetClass)
                let isRealEstate = inv.assetClass == realEstateClass

                var invValue: PrecisionDecimal
                if isFixedIncome {
                    // accruedInterest = dailyRate × Σ principal × days per principal segment
                    // since the last interest date (or first buy).
                    var accrued = PrecisionDecimal.zero
                    if inv.interestRate > 0, state.runningInvested.gt(.zero) {
                        if let segmentStart = state.segmentStart {
                            let days = max(0, calendarDaysBetween(segmentStart, day))
                            let dailyRate =
                                (try? decimal(inv.interestRate).dividedBy(decimal(100))
                                    .dividedBy(decimal(365))) ?? .zero
                            accrued = state.closedPrincipalDays
                                .plus(state.runningInvested.times(decimal(Double(days))))
                                .times(dailyRate)
                        }
                    }
                    invValue = state.runningInvested.plus(accrued)
                } else if isRealEstate {
                    invValue = state.position.value
                } else {
                    invValue = state.runningInvested
                }

                // Fallback: an investment that never had money put in or taken out shows its
                // current_price from active_from (ADR-061). A closed one stays at nothing.
                let isEntered = invValue.lte(.zero) && !investmentsWithPrincipal.contains(inv.id)
                    && day >= inv.activeFrom && inv.currentPrice > 0
                if isEntered { invValue = decimal(inv.currentPrice) }

                if invValue.gt(.zero) {
                    let converted = convertAmount(invValue, inv.currency, nil, day)
                    fixedIncomeValue = fixedIncomeValue.plus(converted)
                    if isEntered { valueWithoutCost = valueWithoutCost.plus(converted) }
                    let rate = state.purchaseRate
                    fixedIncomeFxNeutral = fixedIncomeFxNeutral.plus(
                        rate.weight.gt(.zero) && inv.currency.uppercased() != targetCurrency.uppercased()
                            ? (try? invValue.times(rate.weightedRate).dividedBy(rate.weight)) ?? converted
                            : converted)
                }
            }
            totalValue = totalValue.plus(fixedIncomeValue)
            totalValueFxNeutral = totalValueFxNeutral.plus(fixedIncomeFxNeutral)

            // Inflation compounding (once per calendar month)
            let monthKey = String(day.prefix(7))
            if monthKey != lastInflationMonth {
                cumulativeInflation = cumulativeInflation.times(
                    PrecisionDecimal.one.plus(decimal(inflationByMonth[monthKey] ?? 0)))
                lastInflationMonth = monthKey
            }

            snapshots.append(
                Row(
                    snapshotDate: day,
                    invested: round(cumulativeInvested.plus(valueWithoutCost)),
                    value: round(totalValue),
                    valueFxNeutral: round(totalValueFxNeutral),
                    stocksEtfsValue: round(valueBySleeve["stocks_etfs"] ?? .zero),
                    cryptoValue: round(valueBySleeve["crypto"] ?? .zero),
                    metalsValue: round(valueBySleeve["metals"] ?? .zero),
                    cashValue: round(fixedIncomeValue),
                    cashValueFxNeutral: round(fixedIncomeFxNeutral),
                    stocksEtfsInvested: round(investedToday["stocks_etfs"] ?? .zero),
                    cryptoInvested: round(investedToday["crypto"] ?? .zero),
                    metalsInvested: round(investedToday["metals"] ?? .zero),
                    cumulativeInflation: round(
                        cumulativeInflation.minus(PrecisionDecimal.one).times(decimal(100)), places: 2),
                    inflationAdjustedValue:
                        cumulativeInflation.gt(.zero)
                        ? round((try? totalValue.dividedBy(cumulativeInflation)) ?? .zero)
                        : round(totalValue),
                    gainLoss: 0,
                    returnPct: 0,
                    netIncome: round(netIncome.minus(interestTakenOut))))
        }

        // A share that is held without a quote has no value today, so the history does not value it
        // at its last trade either: a chart that ends lower than the day before would show a loss.
        let unquoted = withoutQuote.filter { (unitsByInvestment[$0] ?? .zero).gt(.zero) }
        if !unquoted.isEmpty {
            return try computeDailySnapshots(targetCurrency, source, leavingOut: leavingOut.union(unquoted))
        }

        // Sanitize spike noise from raw price feeds, then compute gain/loss fields after
        // the sanitisation.
        var sanitized = sanitizeSnapshotSpikes(snapshots)
        for index in sanitized.indices {
            sanitized[index].gainLoss = sanitized[index].value - sanitized[index].invested
            sanitized[index].returnPct =
                sanitized[index].invested > 0
                ? ((sanitized[index].value - sanitized[index].invested)
                    / sanitized[index].invested) * 100
                : 0
            sanitized[index].inflationAdjustedValue =
                nonZeroOr(
                    sanitized[index].value / (1 + sanitized[index].cumulativeInflation / 100),
                    sanitized[index].value)
        }
        return sanitized
    }
}

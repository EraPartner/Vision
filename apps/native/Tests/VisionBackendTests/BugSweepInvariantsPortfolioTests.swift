import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Rules that hold for every portfolio, checked on one realistic one and on random histories
/// from fixed seeds (bug sweep, phase 4). The day is Saturday 2026-01-10 in Brussels.
@Suite struct BugSweepInvariantsPortfolioTests {
    typealias Seed = BugSweepSnapshotsTests

    static let currencies = ["EUR", "USD", "JPY"].compactMap(CurrencyCode.init(rawValue:))
    static let methods = ["weighted_avg", "fifo", "lifo"]

    // MARK: - The realistic portfolio

    /// Rates with gaps: every third day, with a month without any in 2024, and none this week.
    static func rates() -> [String] {
        var statements: [String] = []
        let first = SnapshotBuilder.dayNumber("2022-12-30")
        let last = SnapshotBuilder.dayNumber("2026-01-06")
        for (step, number) in stride(from: first, through: last, by: 3).enumerated() {
            let day = SnapshotBuilder.civilDay(number)
            if day.hasPrefix("2024-02") { continue }
            let isLatest = number + 3 > last
            statements.append(Seed.rate("USD", day, "0.\(8500 + (step * 37) % 900)", latest: isLatest))
            statements.append(Seed.rate("JPY", day, "0.00\(5800 + (step * 53) % 700)", latest: isLatest))
        }
        return statements
    }

    static func accounts() -> [String] {
        [
            Seed.account(1, "Degiro"), Seed.account(2, "Bolero"), Seed.account(3, "Kraken"), Seed.account(4, "Old broker"),
            "UPDATE accounts SET currency = 'USD' WHERE id = 2", "UPDATE accounts SET currency = 'JPY' WHERE id = 3",
            "UPDATE accounts SET is_active = 0, closed_at = \(Seed.stamp) WHERE id = 4",
        ]
    }

    static func method(_ name: String) -> String {
        "INSERT INTO user_settings (key, value) VALUES ('cost_basis_method', '\"\(name)\"')"
            + " ON CONFLICT (key) DO UPDATE SET value = excluded.value"
    }

    /// A trade with its costs; `role` marks a dividend that was paid in units.
    static func trade(
        _ id: Int, on investment: Int, _ type: String, _ date: String, _ amount: String, units: String = "0",
        fees: String = "0", taxes: String = "0", currency: String = "EUR", rate: String? = nil, account: Int? = nil,
        role: String = "standard"
    ) -> String {
        "INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, fees, taxes, currency,"
            + " fx_rate_to_eur, account_id, income_recognition_role, created_at, updated_at) VALUES (\(id), \(investment),"
            + " '\(type)', '\(date)', vision_numeric('\(amount)', 18, 4), vision_numeric('\(units)', 18, 8),"
            + " vision_numeric('\(fees)', 18, 4), vision_numeric('\(taxes)', 18, 4), '\(currency)',"
            + " \(rate.map { "vision_numeric('\($0)', 20, 10)" } ?? "NULL"), \(account.map(String.init) ?? "NULL"),"
            + " '\(role)', \(Seed.stamp), \(Seed.stamp))"
    }

    /// Three years with every kind of holding: two brokers, three currencies, splits, a return of
    /// capital, dividends in units, a delisted share, a share without a quote, a bond, a savings
    /// account and a house.
    static func portfolio() -> [String] {
        accounts() + rates() + [
            Seed.investment(1, price: "12.345678"), Seed.investment(2, "etf", currency: "USD", price: "101.5"),
            Seed.investment(3, "crypto", currency: "JPY", price: "5123.45"), Seed.investment(4, "metals", price: "61.0333"),
            Seed.investment(5, currency: "USD", price: "0.01", active: false),
            Seed.investment(6, "savings", price: nil, rate: "2.35"),
            Seed.investment(7, "bond", currency: "USD", price: nil, rate: "4.125"),
            Seed.investment(8, "real_estate", price: nil), Seed.investment(9, price: nil),
            trade(1, on: 1, "buy", "2023-01-31", "1000.1234", units: "100", fees: "7.5", taxes: "3.5", account: 1),
            trade(2, on: 1, "buy", "2023-03-26", "505.05", units: "33.33333333", fees: "2.5", account: 2),
            trade(3, on: 1, "sell", "2023-10-29", "400", units: "41.7", fees: "1.99", taxes: "1.4", account: 1),
            trade(4, on: 1, "split", "2024-02-29", "0", units: "183.26666666"),
            trade(5, on: 1, "return_of_capital", "2024-03-31", "25.55"),
            trade(6, on: 1, "sell", "2025-12-31", "300.4567", units: "20.5", fees: "3", account: 2),
            trade(7, on: 1, "dividend", "2025-06-30", "17.77", taxes: "5.33", account: 1),
            trade(10, on: 2, "buy", "2023-02-28", "2000", units: "25.5", fees: "4.95", currency: "USD", account: 2),
            trade(11, on: 2, "buy", "2024-02-29", "950.95", units: "10", taxes: "1.14", rate: "0.92", account: 1),
            trade(12, on: 2, "sell", "2024-10-27", "1111.11", units: "12.25", fees: "4.95", currency: "USD", account: 2),
            trade(13, on: 2, "fee", "2025-03-30", "12.34", currency: "JPY", account: 2),
            trade(14, on: 2, "tax", "2025-03-31", "3.21", currency: "USD"),
            trade(20, on: 3, "buy", "2023-05-31", "500000", units: "100.12345678", currency: "JPY"),
            trade(21, on: 3, "dividend", "2023-06-30", "1000", currency: "JPY", role: "included_in_units"),
            trade(22, on: 3, "gift", "2023-06-30", "1000", units: "0.2", currency: "JPY"),
            trade(23, on: 3, "sell", "2025-08-31", "812.5", units: "50.05", fees: "2.5", currency: "USD", account: 3),
            trade(30, on: 4, "gift", "2024-12-31", "0", units: "2", account: 1),
            trade(31, on: 4, "buy", "2025-01-01", "555.55", units: "10", account: 1),
            trade(40, on: 5, "buy", "2023-01-02", "800", units: "80", currency: "USD", account: 4),
            trade(41, on: 5, "sell", "2024-08-30", "1", units: "80", currency: "USD", account: 4),
            trade(50, on: 6, "buy", "2023-01-31", "10000"), trade(51, on: 6, "interest", "2023-12-31", "215.5"),
            trade(52, on: 6, "sell", "2024-06-30", "2500"), trade(53, on: 6, "buy", "2025-02-28", "1234.56"),
            trade(60, on: 7, "buy", "2024-04-30", "5000", fees: "10", currency: "USD", account: 2),
            trade(61, on: 7, "interest", "2025-04-30", "206.25", taxes: "61.88", currency: "USD", account: 2),
            trade(70, on: 8, "buy", "2023-07-31", "250000", taxes: "7500"),
            trade(71, on: 8, "appreciation", "2024-12-31", "12500"), trade(72, on: 8, "rent_income", "2025-12-01", "950"),
            trade(80, on: 9, "buy", "2025-11-30", "77.77", units: "7", account: 1),
        ]
    }

    static func service(_ database: BackendDatabase) -> BackendPortfolioService {
        BackendPortfolioService(
            dependencies: InProcessBackend.AppDependencies(
                database: database, fetcher: ParityTests.StubFetcher(stubs: [:])))
    }

    static func isClose(_ left: Decimal, _ right: Decimal, _ tolerance: Decimal = Decimal(5) / 100) -> Bool {
        abs(left - right) <= tolerance
    }

    static func sum(_ values: some Sequence<Decimal>) -> Decimal { values.reduce(0, +) }

    static func decimal(_ value: WireValue?) -> Decimal? {
        switch value {
        case .string(let text): Decimal(string: text, locale: Locale(identifier: "en_US_POSIX"))
        case .number(let number): Decimal(number)
        default: nil
        }
    }

    // MARK: - One portfolio, one total

    /// The value of the portfolio is the same on every page, in every currency and with every cost
    /// method: the total, its holdings, accounts, classes and groups, the net worth, the
    /// rebalancing, the look-through, the performance, the report and a saved analysis.
    @Test func everyPageShowsTheSameValue() async throws {
        for method in Self.methods {
            let database = try Seed.database(Self.portfolio() + [Self.method(method)])
            let service = Self.service(database)
            for currency in Self.currencies {
                let label = "\(method) \(currency.rawValue)"
                _ = try await SnapshotBuilder.computeAndStoreSnapshots(currency.rawValue, database: database)
                let summary = try await service.portfolioSummary(currency: currency, includeArchived: false)
                let totals = summary.totals
                let total = totals.totalPortfolioValue
                #expect(total > 250_000)
                let holdings = summary.summaries.filter { !$0.valuationUnavailable }
                #expect(summary.summaries.count == 8 && holdings.count == 7)
                for (name, found) in [
                    ("holdings", Self.sum(holdings.map(\.currentValue))),
                    ("accounts", Self.sum(summary.accountTotals.map(\.currentValue))),
                    ("partitions", Self.sum(summary.byAccount.map(\.currentValue))),
                    ("classes", Self.sum(summary.byAssetClass.map(\.totalPortfolioValue))),
                    ("groups", Self.sum(summary.byAssetGroup.map(\.totalPortfolioValue))),
                    ("net worth", try await service.netWorth(currency: currency, limit: nil, offset: nil).current.investments),
                    (
                        "net worth by account",
                        Self.sum(try await service.netWorthByAccount(currency: currency).rows.map(\.holdings))
                    ),
                    ("rebalancing", Self.sum(try await service.rebalance(.init(currency: currency, model: .awesome)).actualValues.values)),
                    ("look-through", try await service.portfolioExposure(currency: currency).totalValue),
                ] { #expect(Self.isClose(found, total), "\(label) \(name): \(found) for \(total)") }

                let performance = try await service.portfolioPerformance(currency: currency, period: .all)
                #expect(performance.metrics?.currentValue == total, "\(label)")
                #expect(performance.snapshots.last?.date == "2026-01-10")
                let unquoted = try #require(summary.summaries.first { $0.valuationUnavailable })
                #expect(unquoted.name == "Holding 9")

                try Self.checkGains(summary, label)
                try await Self.checkAnalysis(database, summary, label)
                try await Self.checkReport(database, summary, label)
            }
        }
    }

    /// Per holding and in total: the gain is the realised and the unrealised part plus income less
    /// costs, and what was put in is either still invested or the cost of what was sold.
    static func checkGains(_ summary: PortfolioSummaryData, _ label: String) throws {
        let holdings = summary.summaries.filter { !$0.valuationUnavailable }
        for holding in holdings {
            let name = "\(label) \(holding.name)"
            #expect(isClose(holding.realizedGain + holding.unrealizedGain, holding.totalGain), "\(name)")
            #expect(isClose(holding.currentValue - holding.totalInvested, holding.unrealizedGain), "\(name)")
            #expect(
                isClose((holding.assetGain ?? 0) + (holding.fxGain ?? 0), holding.gainLoss), "\(name) currency split")
            #expect(isClose(sum(holding.accountTotals.map(\.currentValue)), holding.currentValue), "\(name)")
            #expect(isClose(sum(holding.accountTotals.map(\.realizedGain)), holding.realizedGain), "\(name)")
            #expect(isClose(sum(holding.accountTotals.map(\.unrealizedGain)), holding.unrealizedGain), "\(name)")
            #expect(isClose(sum(holding.accountTotals.map(\.gainLoss)), holding.gainLoss), "\(name)")
        }
        let totals = summary.totals
        #expect(isClose(sum(holdings.map(\.realizedGain)), totals.totalRealizedGain), "\(label)")
        #expect(isClose(sum(holdings.map(\.unrealizedGain)), totals.totalUnrealizedGain), "\(label)")
        #expect(isClose(sum(holdings.map(\.gainLoss)), totals.totalGainLoss), "\(label)")
        #expect(isClose(totals.totalRealizedGain + totals.totalUnrealizedGain, totals.totalGain), "\(label)")
        #expect(isClose(sum(holdings.map(\.totalBuyCost)), totals.totalInvested), "\(label)")
        #expect(isClose(sum(summary.accountTotals.map(\.gainLoss)), totals.totalGainLoss), "\(label)")
    }

    /// A saved analysis over positions gives the figures of the portfolio page.
    static func checkAnalysis(_ database: BackendDatabase, _ summary: PortfolioSummaryData, _ label: String) async throws {
        let columns = ["investment_id", "current_value", "total_invested", "realized_gain", "unrealized_gain", "gain_loss"]
        let plan = WireObject([
            ("datasetId", .string("positions")), ("fields", .array(columns.map(WireValue.string))),
            ("reportingCurrency", .string(summary.currency.rawValue)),
        ])
        let result = try await database.run { session in
            try AnalysisFinancialDatasets.execute(session, plan: plan, requestId: nil, offset: nil, limit: nil)
        }
        let rows = (result["rows"]?.arrayValue ?? []).compactMap(\.objectValue)
        #expect(rows.count == summary.summaries.count)
        for holding in summary.summaries {
            let row = try #require(rows.first { $0["investment_id"]?.wireNumber == Double(holding.id.rawValue) })
            let expected = [
                holding.currentValue, holding.totalInvested, holding.realizedGain, holding.unrealizedGain, holding.gainLoss,
            ]
            if holding.valuationUnavailable {
                #expect(row["current_value"] == .null && row["gain_loss"] == .null, "\(label)")
                continue
            }
            for (column, value) in zip(columns.dropFirst(), expected) {
                let found = try #require(decimal(row[column]), "\(label) \(holding.name) \(column)")
                #expect(isClose(found, value), "\(label) \(holding.name) \(column): \(found) for \(value)")
            }
        }
    }

    /// The report's overview, its holdings and its allocation carry the total of the page.
    static func checkReport(_ database: BackendDatabase, _ summary: PortfolioSummaryData, _ label: String) async throws {
        let currency = summary.currency.rawValue
        let data = try await database.run { session in
            try ReportData.portfolio(session, currency: currency, period: nil, sections: [])
        }
        let holdings = data["breakdown"].items.filter { !$0["valuationUnavailable"].isTruthy }
        #expect(isClose(sum(holdings.compactMap { decimal($0["currentValue"]) }), summary.totals.totalPortfolioValue), "\(label)")
        let overview = data["executiveSummary"]
        let snapshot = try #require(decimal(overview["totalValue"]))
        #expect(isClose(snapshot, summary.totals.totalPortfolioValue), "\(label) report \(snapshot)")
        let latest = data["totalsFromHoldings"].isTruthy ? nil : data["snapshots"].items.last
        let classes = ReportBlocks.assetClassBuckets(latest: latest, breakdown: data["breakdown"].items)
        #expect(isClose(Decimal(ReportFormat.decimalSum(classes.map(\.value))), snapshot), "\(label) allocation")
    }

    // MARK: - Taxes add up

    /// Every year of the portfolio tax page: the totals are the sum of the holdings, of the classes,
    /// of the kinds and of the months, and the raw costs of that year at the rate of their day. The
    /// realised gains of all years together are the realised gain of the portfolio.
    @Test func theTaxPageAddsUpInEveryYear() async throws {
        let adjustments = #"{"2024:1":{"taxes":12.5,"fees":3.25},"2025:7":{"taxes":1,"fees":0}}"#
        let database = try Seed.database(Self.portfolio() + [
            "INSERT INTO user_settings (key, value) VALUES ('portfolio_tax_adjustments_v1', vision_jsonb('\(adjustments)'))",
        ])
        let service = Self.service(database)
        for currency in Self.currencies {
            var realised: Decimal = 0
            for year in 2023...2026 {
                let label = "\(year) \(currency.rawValue)"
                let data = try await service.portfolioTaxDashboard(year: year, currency: currency)
                let totals = data.totals
                realised += totals.totalRealizedGain
                let raw = try await Self.costs(database, year: year, currency: currency.rawValue)
                #expect(Self.isClose(totals.totalRecordedTaxes, raw.taxes), "\(label) taxes")
                #expect(Self.isClose(totals.totalRecordedFees, raw.fees), "\(label) fees")
                for (name, taxes, fees) in [
                    ("holdings", data.investmentBreakdown.map(\.taxes), data.investmentBreakdown.map(\.fees)),
                    ("classes", data.taxByAssetClass.map(\.taxes), data.taxByAssetClass.map(\.fees)),
                    ("kinds", data.taxBreakdown.map(\.value), data.feeBreakdown.map(\.value)),
                ] {
                    #expect(Self.isClose(Self.sum(taxes), totals.totalTaxes), "\(label) \(name) taxes")
                    #expect(Self.isClose(Self.sum(fees), totals.totalFees), "\(label) \(name) fees")
                }
                #expect(Self.isClose(Self.sum(data.yearlyCostTrend.map(\.taxes)), totals.totalRecordedTaxes), "\(label)")
                #expect(Self.isClose(Self.sum(data.yearlyCostTrend.map(\.fees)), totals.totalRecordedFees), "\(label)")
                #expect(Self.isClose(totals.totalTaxes + totals.totalFees, totals.totalTaxesAndFees), "\(label)")
                #expect(totals.totalManualTaxes == 0 || year == 2024 || year == 2025, "\(label)")
            }
            let all = try await service.portfolioSummary(currency: currency, includeArchived: true)
            let lifetime = Self.sum(all.summaries.map(\.realizedGain))
            #expect(Self.isClose(realised, lifetime), "\(currency.rawValue) \(realised) for \(lifetime)")
        }
    }

    /// The recorded taxes and fees of one year from the raw rows, each at the rate of its day.
    static func costs(_ database: BackendDatabase, year: Int, currency: String) async throws -> (taxes: Decimal, fees: Decimal) {
        let model = try await PortfolioModel.read(database)
        var result: (taxes: Decimal, fees: Decimal) = (0, 0)
        for trade in model.trades where trade.date.hasPrefix("\(year)-") {
            let rate = model.multiplier(trade, to: currency)
            result.taxes += (trade.taxes + (trade.type == "tax" ? trade.amount : 0)) * rate
            result.fees += (trade.fees + (trade.type == "fee" ? trade.amount : 0)) * rate
        }
        return result
    }

    // MARK: - Random histories

    /// One field of every stored trade, without its id and its times.
    static func storedTrades(_ database: BackendDatabase) async throws -> [String] {
        try await database.run { session in
            var rows: [String] = []
            try session.scan(
                "SELECT investment_id, type, date, amount, units, price_per_unit, fees, taxes, currency, fx_rate_to_eur,"
                    + " account_id FROM portfolio_transactions ORDER BY investment_id, date, id"
            ) { values in
                rows.append(values.map { "\($0)" }.joined(separator: " "))
                return true
            }
            return rows
        }
    }

    static let randomSeed = accounts() + rates() + [
        Seed.investment(1, price: "12.345678"), Seed.investment(2, "etf", currency: "USD", price: "101.5"),
        Seed.investment(3, "crypto", currency: "JPY", price: "5123.45"),
    ]

    static func payload(_ trade: PortfolioModel.Trade) -> PortfolioEditingPayload {
        var fields: [String: PortfolioWriteValue] = [
            "type": .string(trade.type), "date": .string(trade.date), "amount": .number(trade.amount),
            "fees": .number(trade.fees), "taxes": .number(trade.taxes), "currency": .string(trade.currency),
            "account_id": trade.account.map { .number(Decimal($0)) } ?? .null,
        ]
        if trade.units > 0 { fields["units"] = .number(trade.units) }
        return PortfolioEditingPayload(fields)
    }

    /// Creates, edits and deletes trades at random, through the service. After every step the
    /// portfolio page equals a recomputation from the stored trades, a refused step has changed
    /// nothing, and every cached page equals the page of a service that just started. In the end the
    /// same trades entered at once give the same figures, and selling everything leaves nothing.
    @Test(arguments: 1...2) func aRandomHistoryAddsUp(seed: Int) async throws {
        var random = SeededRandom(state: UInt64(seed))
        let database = try Seed.database(Self.randomSeed)
        let dependencies = InProcessBackend.AppDependencies(
            database: database, fetcher: ParityTests.StubFetcher(stubs: [:]))
        let service = BackendPortfolioService(dependencies: dependencies)
        var refused = 0
        for step in 0..<90 {
            if step % 15 == 0 {
                let method = Self.methods[random.below(3)]
                _ = try await database.run { session in try session.write(Self.method(method)) }
            }
            let before = try await PortfolioModel.read(database)
            let currency = Self.currencies[step % 3]
            do {
                switch random.below(10) {
                case 0..<6:
                    let trade = random.trade(before)
                    _ = try await service.portfolioCreateTransaction(
                        investmentId: InvestmentID(trade.investment), payload: Self.payload(trade))
                case 6..<9:
                    guard let old = before.trades.randomElement(using: &random) else { continue }
                    let new = random.edit(old, in: before)
                    var fields = Self.payload(new).fields.filter { $0.value != Self.payload(old).fields[$0.key] }
                    if fields["amount"] != nil || fields["units"] != nil, ["buy", "sell"].contains(old.type) {
                        fields["amount"] = .number(new.amount)
                        fields["units"] = .number(new.units)
                    }
                    _ = try await service.portfolioUpdateTransaction(
                        id: PortfolioTransactionID(old.id), payload: PortfolioEditingPayload(fields))
                default:
                    guard let old = before.trades.randomElement(using: &random) else { continue }
                    try await service.portfolioDeleteTransaction(id: PortfolioTransactionID(old.id))
                }
            } catch DomainError.validation {
                refused += 1
                #expect(try await PortfolioModel.read(database) == before, "seed \(seed) step \(step)")
            }
            let model = try await PortfolioModel.read(database)
            let summary = try await service.portfolioSummary(currency: currency, includeArchived: false)
            try model.check(summary, "seed \(seed) step \(step) \(model.method) \(currency.rawValue)")
            try Self.checkGains(summary, "seed \(seed) step \(step)")
            try await Self.checkCaches(database, dependencies.caches, currency: currency.rawValue, "seed \(seed) step \(step)")
        }
        let final = try await PortfolioModel.read(database)
        #expect(final.trades.count > 20 && refused < 60, "\(final.trades.count) trades, \(refused) refused")
        try await Self.checkEnteredAtOnce(final, service, database, "seed \(seed)")
        try await Self.sellEverything(service, database, "seed \(seed)")
    }

    static func checkCaches(
        _ database: BackendDatabase, _ caches: BackendResponseCaches, currency: String, _ label: String
    ) async throws {
        try await database.run { session in
            func compare(_ name: String, _ read: (BackendResponseCaches?) throws -> any BackendAnswer) throws {
                let cached = try read(caches).data
                #expect(try cached == read(nil).data, "\(label) \(name)")
            }
            for all in [false, true] {
                try compare("summary") {
                    try InfoFiguresArea.portfolioSummary(session, target: currency, all: all, caches: $0)
                }
            }
            try compare("performance") {
                try InfoFiguresArea.performance(session, target: currency, period: "1y", caches: $0)
            }
            try compare("net worth") { try InfoFiguresArea.netWorth(session, target: currency, page: nil, caches: $0) }
            try compare("holdings") { caches in
                try InvestmentsArea.list(
                    session, .init(limit: .init(value: 200), offset: .init(value: 0), assetClass: nil, active: false),
                    caches: caches)
            }
            try compare("trades") { caches in
                try InvestmentsArea.bulk(
                    session, .init(
                        investmentIds: [1, 2, 3].map { InvestmentID($0) }, type: nil, perInvestmentLimit: 1000, limit: nil,
                        offset: 0), caches: caches)
            }
        }
    }

    /// The final trades, entered one by one in the order of their days, are stored alike and give
    /// the same page and the same history.
    static func checkEnteredAtOnce(
        _ final: PortfolioModel, _ service: BackendPortfolioService, _ database: BackendDatabase, _ label: String
    ) async throws {
        let other = try Seed.database(randomSeed + [method(final.method)])
        let otherService = Self.service(other)
        for trade in final.trades {
            _ = try await otherService.portfolioCreateTransaction(
                investmentId: InvestmentID(trade.investment), payload: payload(trade))
        }
        #expect(try await storedTrades(database) == storedTrades(other), "\(label)")
        for currency in currencies {
            let edited = try await service.portfolioSummary(currency: currency, includeArchived: false)
            let entered = try await otherService.portfolioSummary(currency: currency, includeArchived: false)
            #expect(edited.totals == entered.totals && edited.summaries == entered.summaries, "\(label) \(currency.rawValue)")
            let history = try await SnapshotBuilder.computeAndStoreSnapshots(currency.rawValue, database: database)
            let otherHistory = try await SnapshotBuilder.computeAndStoreSnapshots(currency.rawValue, database: other)
            #expect(history.map { "\($0)" } == otherHistory.map { "\($0)" }, "\(label) \(currency.rawValue)")
            let last = try #require(history.last)
            #expect(isClose(Decimal(last.value), edited.totals.totalPortfolioValue), "\(label) \(currency.rawValue)")
        }
    }

    /// A sale and a split on one day: the history counts the units in the order of the page.
    @Test func aSaleOnTheDayOfASplitCountsTheSameEverywhere() async throws {
        for (types, units) in [(["sell", "split"], Decimal(10)), (["split", "sell"], 5)] {
            let database = try Seed.database([
                Seed.investment(1, price: "10"), Seed.trade(1, "buy", "2025-03-03", "100", units: "10"),
                Seed.trade(2, types[0], "2025-06-02", types[0] == "split" ? "0" : "50", units: types[0] == "split" ? "10" : "5"),
                Seed.trade(3, types[1], "2025-06-02", types[1] == "split" ? "0" : "50", units: types[1] == "split" ? "10" : "5"),
            ])
            let eur = try #require(CurrencyCode(rawValue: "EUR"))
            let page = try await Self.service(database).portfolioSummary(currency: eur, includeArchived: false)
            #expect(page.totals.totalPortfolioValue == units * 10)
            let history = try await SnapshotBuilder.computeAndStoreSnapshots("EUR", database: database)
            #expect(try #require(history.last).value == (units * 10 as NSDecimalNumber).doubleValue)
        }
    }

    /// Two purchases and a dividend of one day give the same figures in every order of entry. Which
    /// of two lots of one day goes first is the order of entry, so a part sale is left to the
    /// average.
    @Test func theOrderOfEntryOnOneDayDoesNotMatter() async throws {
        let eur = try #require(CurrencyCode(rawValue: "EUR"))
        let day = "2025-06-02"
        for method in Self.methods {
            var seen: Set<[Decimal]> = []
            for order in [[1, 2, 3], [1, 3, 2], [2, 1, 3], [2, 3, 1], [3, 1, 2], [3, 2, 1]] {
                let database = try Seed.database([
                    Seed.rate("USD", "2025-01-02", "0.9", latest: true), Seed.investment(1, price: "10"), Self.method(method),
                    Seed.trade(order[0], "buy", day, "100", units: "10"),
                    Seed.trade(order[1], "buy", day, "60", units: "5", currency: "USD"),
                    Seed.trade(order[2], "dividend", day, "7"),
                    Seed.trade(4, "sell", "2025-06-03", "140", units: method == "weighted_avg" ? "6" : "15"),
                ])
                let page = try await Self.service(database).portfolioSummary(currency: eur, includeArchived: false)
                let history = try await SnapshotBuilder.computeAndStoreSnapshots("EUR", database: database)
                let last = try #require(history.last)
                seen.insert([
                    page.totals.totalPortfolioValue, page.totals.totalInvested, page.totals.totalRealizedGain,
                    page.totals.totalUnrealizedGain, page.totals.totalGainLoss, Decimal(last.value), Decimal(last.invested),
                ].map { value in
                    var value = value, rounded = Decimal()
                    NSDecimalRound(&rounded, &value, 8, .plain)
                    return rounded
                })
            }
            #expect(seen.count == 1, "\(method) \(seen)")
        }
    }

    /// After every open lot was sold: no units, no value, no money put in, and the realised gain is
    /// what came out less what went in, whatever the cost method.
    static func sellEverything(_ service: BackendPortfolioService, _ database: BackendDatabase, _ label: String) async throws {
        for investment in 1...3 {
            let lots = try #require(try await service.portfolioOpenLots(id: InvestmentID(investment)))
            for (account, open) in Dictionary(grouping: lots, by: \.accountId) {
                let units = sum(open.map(\.units))
                var rounded = units
                var result = Decimal()
                NSDecimalRound(&result, &rounded, 8, .plain)
                guard result > 0 else { continue }
                _ = try await service.portfolioCreateTransaction(
                    investmentId: InvestmentID(investment),
                    payload: payload(.init(
                        id: 0, investment: investment, type: "sell", date: "2026-01-10", amount: result * 3, units: result,
                        currency: "EUR", account: account?.rawValue)))
            }
        }
        let model = try await PortfolioModel.read(database)
        for method in methods {
            _ = try await database.run { session in try session.write(Self.method(method)) }
            for currency in currencies {
                let summary = try await service.portfolioSummary(currency: currency, includeArchived: false)
                #expect(isClose(summary.totals.totalPortfolioValue, 0), "\(label) \(method) \(currency.rawValue)")
                for holding in summary.summaries {
                    let name = "\(label) \(method) \(currency.rawValue) \(holding.name)"
                    #expect(holding.totalUnits <= Decimal(1) / 10_000_000, "\(name) units \(holding.totalUnits)")
                    #expect(isClose(holding.totalInvested, 0) && isClose(holding.unrealizedGain, 0), "\(name)")
                    // Capital paid back in a foreign currency takes its share of the cost off in
                    // that currency, so its exchange result is in no figure of the page.
                    if model.trades.contains(where: { $0.investment == holding.id.rawValue && $0.type == "return_of_capital" }) {
                        continue
                    }
                    let cash = model.cashFlow(holding.id.rawValue, currency: currency.rawValue)
                    #expect(
                        isClose(holding.realizedGain, cash, abs(cash) / 1_000_000 + 1),
                        "\(name) realised \(holding.realizedGain) for \(cash)")
                }
            }
        }
    }
}

/// A generator with a fixed start, so that every run makes the same history (SplitMix64).
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }

    mutating func below(_ limit: Int) -> Int { Int(next() % UInt64(limit)) }

    /// A number with up to `places` decimals, from 1 to `limit`.
    mutating func amount(_ limit: Int, places: Int) -> Decimal {
        let scale = [1, 10, 100, 1000, 10_000, 100_000, 1_000_000][below(places + 1)]
        return Decimal(scale + below(limit * scale)) / Decimal(scale)
    }

    /// Days that go wrong first: month ends, 29 February, the clock changes, one shared day.
    mutating func day() -> String {
        let special = ["2024-02-29", "2023-03-26", "2024-10-27", "2024-12-31", "2025-06-30", "2025-06-30", "2026-01-10"]
        if below(3) == 0 { return special[below(special.count)] }
        return SnapshotBuilder.civilDay(SnapshotBuilder.dayNumber("2023-01-02") + below(1100))
    }

    mutating func trade(_ model: PortfolioModel) -> PortfolioModel.Trade {
        let investment = 1 + below(3)
        let own = ["EUR", "USD", "JPY"][investment - 1]
        // Holding 1 has two brokers, holding 2 none, holding 3 a mix.
        let account: Int? = switch investment {
        case 1: 1 + below(2)
        case 2: nil
        default: below(3) == 0 ? nil : 3
        }
        var trade = PortfolioModel.Trade(
            id: 0, investment: investment, type: "buy", date: day(), amount: amount(5000, places: 4), units: 0,
            currency: below(4) == 0 ? ["EUR", "USD", "JPY"][below(3)] : own, account: account)
        if below(2) == 0 { trade.fees = amount(9, places: 4) }
        if below(3) == 0 { trade.taxes = amount(9, places: 2) }
        switch below(12) {
        case 0..<5: trade.units = amount(200, places: 6)
        case 5..<9:
            trade.type = "sell"
            trade.units = amount(60, places: 6)
        case 9:
            trade.type = "split"
            trade.units = amount(400, places: 4)
            trade.amount = 0
            (trade.fees, trade.taxes) = (0, 0)
        case 10:
            trade.type = "return_of_capital"
            trade.amount = amount(100, places: 2)
        default: trade.type = ["dividend", "fee", "tax"][below(3)]
        }
        return trade
    }

    mutating func edit(_ old: PortfolioModel.Trade, in model: PortfolioModel) -> PortfolioModel.Trade {
        var new = old
        switch below(6) {
        case 0: new.date = day()
        case 1: new.amount = old.type == "split" ? 0 : amount(5000, places: 4)
        case 2: if old.units > 0 { new.units = amount(150, places: 6) }
        case 3: if old.type != "split" { new.fees = amount(20, places: 4) }
        case 4: new.currency = ["EUR", "USD", "JPY"][below(3)]
        default: new.account = [nil, 1, 2, 3][below(4)]
        }
        return new
    }
}

/// The figures of a portfolio, recomputed from the stored trades without the app's engine.
struct PortfolioModel: Equatable, Sendable {
    struct Trade: Equatable, Sendable {
        var id: Int
        var investment: Int
        var type: String
        var date: String
        var amount: Decimal
        var units: Decimal
        var fees: Decimal = 0
        var taxes: Decimal = 0
        var currency: String
        var rate: Decimal?
        var account: Int?
    }

    struct Holding: Equatable, Sendable {
        var units: Decimal = 0
        var cost: Decimal = 0
        var realised: Decimal = 0
        var other: Decimal = 0
    }

    /// `own` is the cost in the currency of the holding.
    private struct Lot {
        var units: Decimal
        var cost: Decimal
        var own: Decimal
    }

    /// In the order of their days, then as entered.
    var trades: [Trade] = []
    var prices: [Int: Decimal] = [:]
    var currencies: [Int: String] = [:]
    var rates: [String: [String: Decimal]] = [:]
    var days: [String: [String]] = [:]
    var method = "weighted_avg"

    static func number(_ row: SQLRow, _ column: String) throws -> Decimal {
        Decimal(string: try row.optionalText(column) ?? "0", locale: Locale(identifier: "en_US_POSIX")) ?? .nan
    }

    static func read(_ database: BackendDatabase) async throws -> PortfolioModel {
        try await database.run { session in
            var model = PortfolioModel()
            for row in try session.rows("SELECT * FROM portfolio_transactions ORDER BY date, id") {
                model.trades.append(Trade(
                    id: Int(try row.int64("id")), investment: Int(try row.int64("investment_id")), type: try row.text("type"),
                    date: try row.text("date"), amount: try number(row, "amount"), units: try number(row, "units"),
                    fees: try number(row, "fees"), taxes: try number(row, "taxes"), currency: try row.text("currency"),
                    rate: try row.optionalText("fx_rate_to_eur") == nil ? nil : number(row, "fx_rate_to_eur"),
                    account: try row.optionalInt64("account_id").map { Int($0) }))
            }
            for row in try session.rows("SELECT id, currency, current_price FROM investments") {
                model.prices[Int(try row.int64("id"))] = try number(row, "current_price")
                model.currencies[Int(try row.int64("id"))] = try row.text("currency")
            }
            for row in try session.rows("SELECT currency_code, rate_date, rate_to_eur FROM exchange_rates ORDER BY rate_date") {
                let currency = try row.text("currency_code")
                model.rates[currency, default: [:]][try row.text("rate_date")] = try number(row, "rate_to_eur")
                model.days[currency, default: []].append(try row.text("rate_date"))
            }
            if let row = try session.row("SELECT value FROM user_settings WHERE key = 'cost_basis_method'") {
                model.method = try row.text("value").trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            }
            return model
        }
    }

    func rate(_ currency: String, on day: String) -> Decimal {
        if currency == "EUR" { return 1 }
        let known = days[currency]?.last { $0 <= day } ?? days[currency]?.last
        return known.flatMap { rates[currency]?[$0] } ?? .nan
    }

    func multiplier(_ trade: Trade, to currency: String) -> Decimal {
        if trade.currency == currency { return 1 }
        let from = trade.currency == "EUR" ? 1 : trade.rate ?? rate(trade.currency, on: trade.date)
        return from / rate(currency, on: trade.date)
    }

    /// What a holding brought in less what it cost, in `currency`.
    func cashFlow(_ investment: Int, currency: String) -> Decimal {
        trades.filter { $0.investment == investment }.reduce(0) { total, trade in
            let rate = multiplier(trade, to: currency)
            return switch trade.type {
            case "buy", "gift": total - (trade.amount + trade.fees + trade.taxes) * rate
            case "sell": total + (trade.amount - trade.fees - trade.taxes) * rate
            default: total
            }
        } + returned(investment, currency: currency)
    }

    /// The capital that was returned while something was held; before the first purchase it counts for nothing.
    private func returned(_ investment: Int, currency: String) -> Decimal {
        var held: Decimal = 0
        var total: Decimal = 0
        for trade in trades where trade.investment == investment {
            switch trade.type {
            case "buy", "gift": held += trade.units
            case "sell": held = max(0, held - trade.units)
            case "split": if held > 0 { held = trade.units }
            case "return_of_capital": if held > 0 { total += trade.amount * multiplier(trade, to: currency) }
            default: break
            }
        }
        return total
    }

    func holding(_ investment: Int, currency: String) -> Holding {
        let own = trades.filter { $0.investment == investment }
        let isSplitByAccount = own.allSatisfy { !["buy", "gift", "sell"].contains($0.type) || $0.account != nil }
        var pools: [Int: [Lot]] = [:]
        var holding = Holding()
        func held(_ key: Int) -> Decimal { (pools[key] ?? []).reduce(0) { $0 + $1.units } }
        for trade in own {
            let rate = multiplier(trade, to: currency)
            let ownRate = multiplier(trade, to: currencies[investment] ?? "EUR")
            let costs = (trade.fees + trade.taxes) * rate
            let key = isSplitByAccount ? trade.account ?? 0 : 0
            let total = pools.keys.reduce(0) { $0 + held($1) }
            switch trade.type {
            case "buy", "gift":
                pools[key, default: []].append(Lot(
                    units: trade.units, cost: trade.amount * rate + costs,
                    own: (trade.amount + trade.fees + trade.taxes) * ownRate))
                if method == "weighted_avg", let lots = pools[key] {
                    pools[key] = [Lot(
                        units: held(key), cost: lots.reduce(0) { $0 + $1.cost }, own: lots.reduce(0) { $0 + $1.own })]
                }
            case "sell":
                var left = min(trade.units, held(key))
                let share = left / trade.units
                holding.realised += (trade.amount * rate - costs) * share
                while left > 0, var lot = method == "lifo" ? pools[key]?.last : pools[key]?.first {
                    let taken = min(left, lot.units)
                    let cost = lot.cost * taken / lot.units
                    lot.own -= lot.own * taken / lot.units
                    holding.realised -= cost
                    left -= taken
                    lot.units -= taken
                    lot.cost -= cost
                    let index = method == "lifo" ? (pools[key]?.count ?? 1) - 1 : 0
                    if lot.units > 0 { pools[key]?[index] = lot } else { pools[key]?.remove(at: index) }
                }
            case "split":
                holding.other -= costs
                if total > 0 {
                    for key in pools.keys { pools[key] = pools[key]?.map {
                            Lot(units: $0.units * trade.units / total, cost: $0.cost, own: $0.own)
                        }
                    }
                }
            case "return_of_capital":
                holding.other -= costs
                if total > 0 { holding.realised += trade.amount * rate - giveBack(trade.amount * ownRate, total: total, &pools) }
            case "dividend": holding.other += trade.amount * rate - costs
            case "fee", "tax": holding.other -= trade.amount * rate + costs
            default: break
            }
        }
        holding.units = pools.keys.reduce(0) { $0 + held($1) }
        holding.cost = pools.values.joined().reduce(0) { $0 + $1.cost }
        return holding
    }

    /// Takes the returned capital, in the holding's currency, off the cost of the lots: the same share of the
    /// cost in the reporting currency goes with it. Answers the cost that went: the rest of the money is a gain.
    private func giveBack(_ amount: Decimal, total: Decimal, _ pools: inout [Int: [Lot]]) -> Decimal {
        var gone: Decimal = 0
        for key in pools.keys {
            pools[key] = pools[key]?.map { lot in
                let part = amount * lot.units / total
                let kept = lot.own > 0 ? max(0, lot.own - part) / lot.own : 0
                gone += lot.cost - lot.cost * kept
                return Lot(units: lot.units, cost: lot.cost * kept, own: lot.own * kept)
            }
        }
        return gone
    }

    func history(_ investment: Int) -> String {
        trades.filter { $0.investment == investment }.map {
            "\($0.date) #\($0.id) \($0.type) \($0.amount) \($0.currency) units \($0.units) fees \($0.fees) taxes \($0.taxes)"
                + " rate \($0.rate ?? 1) account \($0.account ?? 0)"
        }.joined(separator: "\n")
    }

    func check(_ summary: PortfolioSummaryData, _ label: String) throws {
        let currency = summary.currency.rawValue
        for holding in summary.summaries {
            let id = holding.id.rawValue
            let expected = self.holding(id, currency: currency)
            let value = expected.units * (prices[id] ?? 0) * rate(currencies[id] ?? "EUR", on: "2026-01-10")
                / rate(currency, on: "2026-01-10")
            for (name, found, wanted) in [
                ("units", holding.totalUnits, expected.units), ("value", holding.currentValue, value),
                ("invested", holding.totalInvested, expected.cost), ("realised", holding.realizedGain, expected.realised),
                ("unrealised", holding.unrealizedGain, value - expected.cost),
                ("gain", holding.gainLoss, value - expected.cost + expected.realised + expected.other),
            ] {
                #expect(
                    abs(found - wanted) <= Decimal(5) / 100 + abs(wanted) / 1_000_000,
                    "\(label) \(holding.name) \(name): \(found) for \(wanted)\n\(history(id))")
            }
        }
    }
}

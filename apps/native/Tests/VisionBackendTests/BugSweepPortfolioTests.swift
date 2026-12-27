import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Portfolio positions, trades and holdings (bug sweep, area A06). The day is Saturday
/// 2026-01-10 in Brussels, as in `BugSweepSnapshotsTests`, whose seed helpers these tests use.
@Suite struct BugSweepPortfolioTests {
    typealias Seed = BugSweepSnapshotsTests

    /// The headline figures of the only holding, and today's value in the chart.
    struct Figures: Equatable {
        var value = 0.0
        var invested = 0.0
        var realized = 0.0
        var unrealized = 0.0
        var gain = 0.0
        var chartValue = 0.0
        var chartGain = 0.0
    }

    static func figures(_ seed: [String]) async throws -> Figures {
        try await Seed.database(seed).run { session in
            let summary = try #require(try PortfolioSummaryResponse.build(session).summaries.first)
            let today = try #require(try SnapshotBuilder.computeDailySnapshots("EUR", session).last)
            return Figures(
                value: summary.currentValue, invested: summary.totalInvested, realized: summary.realizedGain,
                unrealized: summary.unrealizedGain, gain: summary.gainLoss,
                chartValue: today.value, chartGain: today.gainLoss)
        }
    }

    static func property(_ trades: [String]) async throws -> Figures {
        try await figures([Seed.investment(1, "real_estate", price: nil)] + trades)
    }

    // MARK: - Sales of property, bonds and savings (A06-4)

    /// A house sold above its price is gone from the total, and its profit is a realised gain.
    @Test func aPropertySoldAtAProfitBooksTheProfit() async throws {
        let sold = Figures(realized: 50_000, gain: 50_000, chartGain: 50_000)
        #expect(try await Self.property([
            Seed.trade(1, "buy", "2025-03-01", "200000"), Seed.trade(2, "sell", "2025-09-01", "250000"),
        ]) == sold)
        // The value increase was recorded first, on the same day after the sale, or later.
        for day in ["2025-08-01", "2025-09-01", "2025-10-01"] {
            #expect(try await Self.property([
                Seed.trade(1, "buy", "2025-03-01", "200000"), Seed.trade(2, "sell", "2025-09-01", "250000"),
                Seed.trade(3, "appreciation", day, "50000"),
            ]) == sold, "\(day)")
        }
        // Rent and the profit are the return of the property.
        let returned = try await Seed.database([
            Seed.investment(1, "real_estate", price: nil), Seed.trade(1, "buy", "2025-03-01", "200000"),
            Seed.trade(2, "rent_income", "2025-05-01", "900"), Seed.trade(3, "sell", "2025-09-01", "250000"),
        ]).run { session in try PortfolioSummaryResponse.build(session).summaries.first?.propertyReturn }
        #expect(returned == 50_900)
    }

    /// A part of a property that is sold leaves the rest, without a loss; only what it brings above
    /// the money put in is a realised gain, out of the recorded value increase.
    @Test func aPartialPropertySaleLeavesTheRest() async throws {
        #expect(try await Self.property([
            Seed.trade(1, "buy", "2025-03-01", "200000"), Seed.trade(2, "appreciation", "2025-06-01", "50000"),
            Seed.trade(3, "sell", "2025-09-01", "100000"),
        ]) == Figures(
            value: 150_000, invested: 100_000, unrealized: 50_000, gain: 50_000,
            chartValue: 150_000, chartGain: 50_000))
        #expect(try await Self.property([
            Seed.trade(1, "buy", "2025-03-01", "200000"), Seed.trade(2, "appreciation", "2025-06-01", "50000"),
            Seed.trade(3, "sell", "2025-09-01", "220000"),
        ]) == Figures(
            value: 30_000, realized: 20_000, unrealized: 30_000, gain: 50_000, chartValue: 30_000, chartGain: 50_000))
    }

    /// The money put in after a sale at a profit is worth what was put in.
    @Test func aPropertyBoughtAfterASaleStartsAtItsPrice() async throws {
        #expect(try await Self.property([
            Seed.trade(1, "buy", "2025-03-01", "200000"), Seed.trade(2, "sell", "2025-09-01", "250000"),
            Seed.trade(3, "buy", "2025-10-01", "300000"),
        ]) == Figures(
            value: 300_000, invested: 300_000, realized: 50_000, gain: 50_000,
            chartValue: 300_000, chartGain: 50_000))
    }

    /// A bond bought at 980 and repaid at 1000 earned 20, next to its coupon.
    @Test func aRedeemedBondBooksTheDifference() async throws {
        #expect(try await Self.figures([
            Seed.investment(1, "bond", price: nil, rate: "4"), Seed.trade(1, "buy", "2025-01-10", "980"),
            Seed.trade(2, "interest", "2025-07-10", "40"), Seed.trade(3, "sell", "2025-07-10", "1000"),
        ]) == Figures(realized: 20, gain: 60, chartGain: 20))
    }

    /// Interest that was recorded and leaves with the balance counts once; interest that was not
    /// recorded is the gain, and it does not come back with the next deposit.
    @Test func aClosedSavingsAccountCountsItsInterestOnce() async throws {
        for day in ["2025-12-30", "2025-12-31", "2026-01-02"] {
            #expect(try await Self.figures([
                Seed.investment(1, "savings", price: nil), Seed.trade(1, "buy", "2025-01-10", "1000"),
                Seed.trade(2, "sell", "2025-12-31", "1020"), Seed.trade(3, "interest", day, "20"),
            ]) == Figures(gain: 20, chartGain: 20), "\(day)")
        }
        #expect(try await Self.figures([
            Seed.investment(1, "savings", price: nil, rate: "2"), Seed.trade(1, "buy", "2025-01-09", "1000"),
            Seed.trade(2, "sell", "2026-01-09", "1020"), Seed.trade(3, "buy", "2026-01-10", "500"),
        ]) == Figures(value: 500, invested: 500, realized: 20, gain: 20, chartValue: 500, chartGain: 20))
    }

    /// A dollar account that was emptied leaves nothing invested; its currency loss is realised.
    @Test func anEmptiedForeignAccountRealisesTheCurrencyResult() async throws {
        #expect(try await Self.figures([
            Seed.rate("USD", "2026-01-03", "0.95"), Seed.rate("USD", "2026-01-09", "0.85", latest: true),
            Seed.investment(1, "savings", currency: "USD", price: nil),
            Seed.trade(1, "buy", "2026-01-03", "10000", currency: "USD"),
            Seed.trade(2, "sell", "2026-01-09", "10100", currency: "USD"),
        ]) == Figures(realized: -915, gain: -915, chartGain: -915))
    }

    /// The Belgian capital gains tax is on financial assets: the profit of a house or a savings
    /// account is not in its estimate, and the profit of a share still is.
    @Test func thePropertyProfitIsNotInTheCapitalGainsTax() async throws {
        func estimate(_ assetClass: String, units: String) async throws -> Decimal {
            let service = BackendPortfolioService(
                dependencies: InProcessBackend.AppDependencies(
                    database: try Seed.database([
                        Seed.investment(1, assetClass), Seed.trade(1, "buy", "2025-03-01", "200000", units: units),
                        Seed.trade(2, "sell", "2026-01-05", "250000", units: units),
                    ]), fetcher: ParityTests.StubFetcher(stubs: [:])))
            let dashboard = try await service.portfolioTaxDashboard(year: 2026, currency: .eur)
            return dashboard.estimates.cgtEstimate
        }
        #expect(try await estimate("stock", units: "10") == 4000)
        #expect(try await estimate("real_estate", units: "0") == 0)
        #expect(try await estimate("savings", units: "0") == 0)
    }

    // MARK: - The cost basis setting

    /// The method chosen in Settings decides the cost of what was sold: 10 units bought at 10 and
    /// 10 at 20, then 10 sold at 30.
    @Test func theSummaryFollowsTheCostBasisSetting() async throws {
        for (method, invested, realized) in [("weighted_avg", 150.0, 150.0), ("fifo", 200, 200), ("lifo", 100, 100)] {
            let figures = try await Self.figures([
                "INSERT INTO user_settings (key, value) VALUES ('cost_basis_method', '\"\(method)\"')",
                Seed.investment(1), Seed.trade(1, "buy", "2025-03-01", "100", units: "10"),
                Seed.trade(2, "buy", "2025-04-01", "200", units: "10"),
                Seed.trade(3, "sell", "2025-05-01", "300", units: "10"),
            ])
            #expect(figures.invested == invested, "\(method)")
            #expect(figures.realized == realized, "\(method)")
        }
    }

    // MARK: - Trades with many units (A06-6)

    /// The price that follows from an amount and many units never contradicts that amount, and the
    /// stored trade passes the same check when it is edited. A wrong amount is still refused.
    @Test func aTradeOfManyUnitsKeepsItsAmount() throws {
        let shares = try PortfolioTransactionsArea.buySellMath(3333.33, 100_000, nil)
        #expect(shares.amount == 3333.33 && shares.pricePerUnit == 0.033333)
        let coins = try PortfolioTransactionsArea.buySellMath(617, 50_000_000, nil)
        // Six decimals cannot hold 0.00001234, so the trade names no price (ADR-301).
        #expect(coins.amount == 617 && coins.pricePerUnit == nil)
        #expect(try PortfolioTransactionsArea.buySellMath(617, 50_000_000, 0.000012).amount == 617)
        #expect(throws: BackendHTTPError.self) {
            _ = try PortfolioTransactionsArea.buySellMath(3334.33, 100_000, 0.033333)
        }
        #expect(throws: BackendHTTPError.self) {
            _ = try PortfolioTransactionsArea.buySellMath(100.02, 3, 33.33)
        }
    }

    // MARK: - A currency without a stored rate (A06-11)

    /// 100,000 Taiwan dollars are not 100,000 euros: without a rate the holding has no value, in
    /// the totals, the exposure and the chart, and says so. With a rate it counts again.
    @Test func aHoldingWithoutAnExchangeRateIsLeftOut() async throws {
        let seed = [
            Seed.investment(1), Seed.trade(1, "buy", "2026-01-03", "80", units: "10"),
            Seed.investment(2, currency: "TWD", price: "100"),
            Seed.trade(2, on: 2, "buy", "2026-01-03", "90000", units: "1000", currency: "TWD"),
            Seed.investment(3, "savings", currency: "TWD", price: nil),
            Seed.trade(3, on: 3, "buy", "2026-01-03", "5000", currency: "TWD"),
        ]
        func totals(_ seed: [String]) async throws -> (headline: Double, exposure: Double, chart: Double, gain: Double) {
            try await Seed.database(seed).run { session in
                let today = try #require(try SnapshotBuilder.computeDailySnapshots("EUR", session).last)
                return (
                    try PortfolioSummaryResponse.build(session).totalPortfolioValue,
                    try PortfolioSummaryService.summary(session).totalPortfolioValue, today.value, today.gainLoss)
            }
        }
        let without = try await totals(seed)
        #expect(without == (100, 100, 100, 20))
        let with = try await totals(seed + [Seed.rate("TWD", "2026-01-02", "0.03", latest: true)])
        #expect(with == (3250, 3250, 3250, 320))

        let holdings = try await Seed.database(seed).run { session in
            try PortfolioSummaryResponse.build(session).summaries.map { try $0.json }
        }
        #expect(holdings.map { $0["rateUnavailable"] } == [nil, .bool(true), .bool(true)])
        #expect(holdings.map { $0["valuationUnavailable"] } == [nil, .bool(true), .bool(true)])
        #expect(holdings[1]["totalInvested"] == .int(0))
        #expect(holdings[1]["nativeCurrentValue"] == .int(100_000))
    }

    // MARK: - Return of capital above the cost (A06-17)

    /// 150 came back on a holding that cost 100: the 50 above the cost is a gain, whatever the cost
    /// basis method. In the reporting currency its exchange result counts too: 120 came back for 90.
    @Test(arguments: PortfolioCore.costBasisMethods)
    func aReturnOfCapitalAboveTheCostIsAGain(method: String) throws {
        func cost(_ returned: PortfolioCore.Numeric) throws -> PortfolioCore.CostBasisResult {
            try PortfolioCore.calculateCostBasisByMethod([
                .init(id: 1, type: "buy", date: "2025-01-02", fxMultiplier: .number(0.9), units: .number(1), amount: .number(100)),
                .init(id: 2, type: "return_of_capital", date: "2025-02-03", fxMultiplier: .number(0.8), amount: returned),
            ], method)
        }
        let above = try cost(.number(150))
        #expect(above.realizedGain == 50 && above.totalCost == 0)
        #expect(above.realizedGainConv == 30 && above.totalCostConv == 0)
        let below = try cost(.number(40))
        #expect(below.realizedGain == 0 && below.totalCost == 60 && below.totalCostConv == 54)
        // The 40 cost 36 at the rate of the purchase and came back as 32.
        #expect(below.realizedGainConv == -4)
    }

    // MARK: - Deleting a holding with transfers (A06-13)

    /// The refusal says what to do, instead of "Can't reach the server".
    @Test func aHoldingWithATransferSaysWhyItStays() async throws {
        let database = try Seed.database([
            Seed.account(1, "Alpha"), Seed.account(2, "Beta"), Seed.investment(1, "crypto"),
            Seed.trade(1, "buy", "2026-01-02", "50", units: "5", account: 1),
            "INSERT INTO portfolio_asset_transfers (id, investment_id, source_account_id, destination_account_id,"
                + " date, units, import_batch_id, staging_row_id, source_record_hash, dedup_fingerprint,"
                + " dedup_fingerprint_version) VALUES (3, 1, 1, 2, '2026-01-04', vision_numeric('5', 18, 8), 0, 0,"
                + " '\(Seed.hash)', '\(Seed.hash)', 1)",
            Seed.investment(2), Seed.trade(4, on: 2, "buy", "2026-01-02", "50", units: "5"),
        ])
        let service = BackendPortfolioService(
            dependencies: InProcessBackend.AppDependencies(
                database: database, fetcher: ParityTests.StubFetcher(stubs: [:])))
        do {
            try await service.portfolioDeleteInvestment(id: InvestmentID(1))
            Issue.record("the holding was deleted")
        } catch DomainError.conflict(let message) {
            #expect(message.contains("archive the holding"))
        }
        do {
            try await service.portfolioDeleteTransaction(id: PortfolioTransactionID(1))
            Issue.record("the purchase was deleted")
        } catch DomainError.validation(let message) {
            #expect(message == "Asset transfer exceeds source holdings")
        }
        try await service.portfolioDeleteInvestment(id: InvestmentID(2))
        let left = try await database.run { session in try session.rows("SELECT id FROM investments").count }
        #expect(left == 1)
    }

    // MARK: - Correcting a holding (A06-14)

    /// The interest rate, maturity date and note of a holding can be corrected and taken away.
    @Test func theDetailsOfASavingsHoldingCanBeCorrected() async throws {
        let database = try Seed.database([Seed.investment(1, "savings", price: nil, rate: "25")])
        let service = BackendPortfolioService(
            dependencies: InProcessBackend.AppDependencies(
                database: database, fetcher: ParityTests.StubFetcher(stubs: [:])))
        let corrected = try await service.portfolioUpdateInvestment(
            id: InvestmentID(1),
            payload: PortfolioEditingPayload([
                "interest_rate": .number(2.5), "maturity_date": .string("2027-06-01"), "notes": .string("Fixed"),
            ]))
        #expect(corrected.interestRate == 2.5)
        #expect(corrected.maturityDate == "2027-06-01" && corrected.notes == "Fixed")
        let cleared = try await service.portfolioUpdateInvestment(
            id: InvestmentID(1),
            payload: PortfolioEditingPayload(["interest_rate": .null, "maturity_date": .null, "notes": .null]))
        #expect(cleared.interestRate == nil && cleared.maturityDate == nil && cleared.notes == nil)
    }

    // MARK: - Correcting an imported split (A06-24)

    /// The body that the edit form sends for a split, which has no amount, moves its date.
    @Test func theDateOfAnImportedSplitCanBeCorrected() async throws {
        let database = try Seed.database([
            Seed.investment(1), Seed.trade(1, "buy", "2026-01-02", "100", units: "10"),
            Seed.trade(2, "split", "2026-01-05", "0", units: "20"),
        ])
        let service = BackendPortfolioService(
            dependencies: InProcessBackend.AppDependencies(
                database: database, fetcher: ParityTests.StubFetcher(stubs: [:])))
        let transactions = try await service.portfolioEditingTransactions(investmentIds: [InvestmentID(1)])
        let split = try #require(transactions.first { $0.type == .split })
        let investment = try #require(try await service.portfolioInvestments(limit: 10, offset: 0).items.first)
        var draft = PortfolioTradeDraft(investment: investment, transaction: split, settings: .init(numberFormat: .us))
        draft.date = "2026-01-07"
        let corrected = try await service.portfolioUpdateTransaction(
            id: split.id, payload: try draft.payload(format: .us, defaultBroker: nil))
        #expect(corrected.date.hasPrefix("2026-01-07") && corrected.units == 20 && corrected.amount == 0)
    }

    // MARK: - The currency of a Kinesis holding (A06-22)

    /// Kinesis prices are stored in the holding's currency: with another currency they are
    /// converted, each close at the rate of its day.
    @Test func aNewCurrencyConvertsTheStoredKinesisPrices() async throws {
        let closes = "INSERT INTO asset_price_history (investment_id, price_date, close_price, source) VALUES"
            + " (1, '2026-01-05', '80.000000', 'kinesis'), (1, '2026-01-08', '90.000000', 'kinesis')"
        let database = try Seed.database([
            Seed.rate("USD", "2026-01-02", "0.8"), Seed.rate("USD", "2026-01-07", "0.9", latest: true),
            Seed.investment(1, "metals", price: "72"),
            "UPDATE investments SET price_provider = 'kinesis', price_provider_id = 'KAU_EUR' WHERE id = 1", closes,
        ])
        let service = BackendPortfolioService(
            dependencies: InProcessBackend.AppDependencies(
                database: database, fetcher: ParityTests.StubFetcher(stubs: [:])))
        func stored() async throws -> [String] {
            try await database.run { session in
                try session.rows("SELECT close_price FROM asset_price_history ORDER BY price_date")
                    .map { try $0.text("close_price") }
            }
        }
        let same = try await service.portfolioUpdateInvestment(
            id: InvestmentID(1), payload: PortfolioEditingPayload(["currency": .string("EUR")]))
        #expect(same.currentPrice == 72)
        let changed = try await service.portfolioUpdateInvestment(
            id: InvestmentID(1), payload: PortfolioEditingPayload(["currency": .string("USD")]))
        #expect(changed.currentPrice == 80)
        #expect(try await stored() == ["100.000000", "100.000000"])
    }

    // MARK: - Fund documents with stray spaces (A06-23)

    /// A space around an identifier, which the validation accepts, does not stop it matching: the
    /// import takes the share class, and the holding of the fund counts as classified.
    @Test func aSpaceAroundAnIdentifierStillMatches() async throws {
        let document = AstraReport3BackendTests.validDocument
            .replacingOccurrences(of: #""value":"acme""#, with: #""value":" acme ""#)
            .replacingOccurrences(of: #""value":"EFUND""#, with: #""value":"EFUND ""#)
        let bundle = #"{"classifications":[{"identifier":{"type":"ticker","value":"acme"},"issuerId":"acme","#
            + #""issuerName":"ACME","sourceLabel":"test"}],"fundDocuments":[{"investmentId":2,"#
            + #""shareClassIdentifier":{"type":"ticker","value":"EFUND","exchange":"XBRU"},"document":\#(document)}]}"#
        let exposure = try await Seed.database([
            Seed.investment(2, "etf"), Seed.trade(1, on: 2, "buy", "2026-01-02", "100", units: "10"),
        ]).run { session in
            _ = try ExposureArea.upsert(session, try ExposureArea.bundleBody(try RequestBody.parseWire(Data(bundle.utf8))))
            return try ExposureArea.aggregate(
                try PortfolioSummaryService.summary(session), try ExposureArea.sources(session))
        }
        let text = String(decoding: try JSONEncoder().encode(exposure.data), as: UTF8.self)
        #expect(text.contains(#""classifiedValue":80"#), "\(text)")
    }
}

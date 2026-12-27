import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The open questions of the December 2026 bug sweep that were decided afterwards, one group per
/// question. Portfolio tests stand on Saturday 2026-01-10 in Brussels.
@Suite struct BugSweepOpenQuestionsTests {
    typealias Seed = BugSweepSnapshotsTests
    typealias Planned = BugSweepPlannedTests
    typealias R4 = AstraReport4BackendTests

    /// A trade that a test makes gets an id after the seeded ones.
    static let laterIds = "UPDATE vision_sequences SET last_value = 300 WHERE name = 'portfolio_transactions_id_seq'"

    static func holding(_ seed: [String], _ id: Int = 1) async throws -> PortfolioSummaryResponse.Summary {
        try await Seed.database(seed).run { session in
            try #require(try PortfolioSummaryResponse.build(session).summaries.first { $0.id == id })
        }
    }

    // MARK: - Returns (questions 9 and 10, ADR-300)

    /// One day per `step` days from 2021 on; `flows` is the money put in on a day of the list.
    static func days(_ values: [(value: Double, invested: Double)], step: Int, prices: [Double]? = nil)
        -> [PortfolioReturns.Day]
    {
        values.enumerated().map { index, day in
            PortfolioReturns.Day(
                number: 18_628 + index * step, value: day.value, invested: day.invested,
                priceLevel: prices?[index] ?? 1)
        }
    }

    /// EUR 500 a month for 60 months, worth EUR 36,000: the money was invested for two and a half
    /// years on average, so that is 7.2 % a year. The old figure took all of it as five years old.
    @Test func aMonthlyPlanShowsWhatTheMoneyEarned() throws {
        let month = 365.25 / 12
        func day(_ index: Int, value: Double, invested: Double) -> PortfolioReturns.Day {
            let number = Int((Double(index) * month).rounded())
            return PortfolioReturns.Day(number: number, value: value, invested: invested, priceLevel: 1)
        }
        var list: [PortfolioReturns.Day] = []
        for index in 0..<60 {
            let paid = Double(index + 1) * 500
            list.append(day(index, value: paid, invested: paid))
        }
        list.append(day(60, value: 36_000, invested: 30_000))
        let rate = try #require(PortfolioReturns.moneyWeighted(list))
        #expect(abs(rate - 7.24) < 0.1, "\(rate)")
        // The rate explains the value: every payment grown at it gives 36,000.
        var grown = 0.0
        for index in 0..<60 {
            let years = Double(list[60].number - list[index].number) / 365.25
            grown += 500 * pow(1 + rate / 100, years)
        }
        #expect(abs(grown - 36_000) < 1)
    }

    /// 10,000 grew to 20,000 and half of it was sold: that is a gain, not a loss.
    @Test func sellingHalfOfAWinnerIsNotALoss() throws {
        let list = Self.days([(10_000, 10_000), (20_000, 10_000), (10_000, 0)], step: 365)
        #expect(abs(try #require(PortfolioReturns.moneyWeighted(list)) - 41.4) < 0.1)
        #expect(PortfolioReturns.afterInflation(list) == 100)
        #expect(PortfolioReturns.moneyWeighted(Self.days([(100, 100), (50, 100)], step: 365)).map { $0 < -49 } == true)
        #expect(PortfolioReturns.moneyWeighted([]) == nil)
        #expect(PortfolioReturns.moneyWeighted(Self.days([(0, 0), (0, 0)], step: 1)) == nil)
    }

    /// Money that is added or taken out while prices stand still is no return: the old formula gave
    /// -25 % and +50 % here.
    @Test func aDepositOrWithdrawalIsNoReturn() throws {
        func month(_ values: [(value: Double, invested: Double)]) throws -> Double {
            let list = Self.days([(20_000, 10_000)] + values, step: 1)
            return try #require(PortfolioReturns.timeWeighted(Array(list.dropFirst()), after: list[0]))
        }
        #expect(try month([(30_000, 20_000), (30_000, 20_000)]) == 0)
        #expect(try month([(15_000, 5_000), (15_000, 5_000)]) == 0)
        #expect(abs(try month([(22_000, 10_000), (32_000, 20_000), (35_200, 20_000)]) - 21) < 1e-9)
    }

    /// 100 at the start and 100 a year later when prices are 10 % higher: 220 now only keeps up
    /// with half of the time, and every payment is counted in today's money.
    @Test func inflationCountsFromTheDayOfEachPayment() throws {
        let list = Self.days([(100, 100), (200, 200), (210, 200)], step: 365, prices: [1, 1.1, 1.1])
        #expect(abs(try #require(PortfolioReturns.afterInflation(list))) < 1e-9)
    }

    // MARK: - The forecast (question 1)

    /// Rent that a plan stands for counts once with the plan in the forecast: the plan's three
    /// dates, and nothing of it in the usual spending.
    @Test func aBillWithAPlanCountsOnceInTheForecast() async throws {
        let months = (1...11).map { String(format: "2026-%02d-27", $0) }
        let live = try Planned.Live(
            today: "2026-12-22",
            months.enumerated().map { R4.transaction(id: $0.offset + 1, date: $0.element, amount: "-1000") } + [
                Planned.plan(1, date: "2026-12-27", amount: "-1000", pattern: "monthly", more: [("recipient_id", "1")])
            ])
        let covered = try await live.database.run { session in
            try PlannedHistory.transactions(session, from: "2026-01-01", through: "2026-12-22")
        }
        #expect(covered.count == 11)
        // Another payment to the same payee is not the rent.
        let other = try Planned.Live(today: "2026-12-22", [
            R4.transaction(id: 1, date: "2026-11-27", amount: "-1000"),
            R4.transaction(id: 2, date: "2026-11-26", amount: "-40"),
            Planned.plan(1, date: "2026-12-27", amount: "-1000", pattern: "monthly", more: [("recipient_id", "1")]),
        ])
        let one = try await other.database.run { session in
            try PlannedHistory.transactions(session, from: "2026-01-01", through: "2026-12-22")
        }
        #expect(one == [TransactionID(1)])
        let end = try await live.database.run { session in
            var options = CashflowForecast.RollingOptions()
            options.includePlanned = true
            let methods = try CashflowForecast.computeRolling(session, options: options).payload["methods"]?.arrayValue
            let points = methods?.first { $0.objectValue?["id"]?.stringValue == "simple_avg" }?.objectValue?["cumulative"]
            let values = try #require(points?.arrayValue).compactMap { $0.objectValue?["value"]?.wireNumber }
            return try #require(values.last) - (values.dropLast(90).last ?? 0)
        }
        #expect(abs(end + 3000) < 1, "\(end)")
    }

    // MARK: - Money without a rate, returned capital, entered values, quotes (questions 2, 3, 4, 8)

    /// A share paid in yen without any stored rate shows its value, and no cost or gain.
    @Test func aTradeWithoutARateLeavesTheGainUnknown() async throws {
        let seed = [Seed.investment(1), Seed.trade(1, "buy", "2026-01-03", "900000", units: "100", currency: "JPY")]
        let holding = try await Self.holding(seed)
        #expect(holding.currentValue == 1000 && holding.gainUnavailable)
        #expect(holding.totalInvested == 0 && holding.totalGain == 0)
        let today = try #require(try await Seed.walk(seed)["2026-01-10"])
        #expect(today.value == 1000 && today.gainLoss == 0)
        // The report names the holding and prints no cost of zero.
        let text = try await Seed.database(seed).run { session in
            let data = try ReportData.portfolio(session, currency: "EUR", period: nil, sections: ["topHoldings"])
            return try BugSweepTaxReportsTests.text(.portfolio, ["topHoldings"], data)
        }
        #expect(text.contains("trade of ") && text.contains("Unavailable") && !text.contains("EUR\u{00A0}0.00"), "\(text)")
        // With a rate the cost is known.
        let rated = try await Self.holding(seed + [Seed.rate("JPY", "2026-01-02", "0.006", latest: true)])
        #expect(!rated.gainUnavailable && rated.totalInvested == 5400)
    }

    /// 100 dollars bought at 0.90 and paid back at 1.10: the 20 euros are a realised gain.
    @Test func returnedCapitalBringsItsExchangeResult() async throws {
        let holding = try await Self.holding([
            Seed.rate("USD", "2025-12-01", "0.9"), Seed.rate("USD", "2026-01-05", "1.1", latest: true),
            Seed.investment(1, currency: "USD"),
            Seed.trade(1, "buy", "2025-12-01", "200", units: "10", currency: "USD"),
            Seed.trade(2, "return_of_capital", "2026-01-05", "100", currency: "USD"),
        ])
        #expect(abs(holding.realizedGain - 20) < 0.005, "\(holding.realizedGain)")
    }

    /// A savings account with only a value is worth it on the page too, as in the history.
    @Test func anEnteredValueCountsOnThePage() async throws {
        let seed = [Seed.investment(1, "savings", price: "5000")]
        let holding = try await Self.holding(seed)
        #expect(holding.currentValue == 5000 && holding.totalInvested == 5000 && holding.totalGain == 0)
    }

    /// A share without a quote is in neither the headline nor any day of the chart.
    @Test func aShareWithoutAQuoteIsLeftOutOnEveryDay() async throws {
        let rows = try await Seed.walk([
            Seed.investment(1), Seed.trade(1, "buy", "2026-01-03", "100", units: "10"),
            Seed.investment(2, price: nil), Seed.trade(2, on: 2, "buy", "2026-01-03", "777", units: "7"),
        ])
        #expect(rows["2026-01-05"]?.value == 100 && rows["2026-01-05"]?.invested == 100)
        #expect(rows["2026-01-10"]?.value == 100)
    }

    // MARK: - Merging accounts (question 5)

    @Test func aMergeOfTwoAccountsWithBalancesWarns() async throws {
        func warns(_ stamped: [Int]) async throws -> Bool? {
            let live = try Planned.Live(
                today: "2026-12-22",
                [R4.account(2)] + stamped.map { account in
                    R4.transaction(id: account, date: "2026-12-0\(account)", amount: "-10", account: account)
                } + stamped.map { "UPDATE transactions SET balance = vision_numeric('100', 18, 4) WHERE id = \($0)" })
            let (status, data) = try await live.send(.get, "/api/accounts/1/merge-preview?into=2")
            #expect(status == 200)
            return data?.objectValue?["balancesOnBoth"].map { $0 == .bool(true) }
        }
        #expect(try await warns([1, 2]) == true)
        #expect(try await warns([1]) == false)
    }

    // MARK: - Exact prices (question 11, ADR-301)

    /// A coin at 0.0000035 keeps its price; a price that six decimals hold looks as before.
    @Test func aSmallPriceKeepsItsDigits() async throws {
        let live = try Planned.Live(today: "2026-01-10", [Seed.investment(1, "crypto", price: nil)])
        let read = "SELECT current_price AS v FROM investments WHERE id = 1"
        for (sent, stored) in [("0.0000035", "0.000003500000"), ("0.25", "0.250000"), ("1.2345678", "1.234568")] {
            #expect(try await live.send(.patch, "/api/investments/1", #"{"current_price":\#(sent)}"#).0 == 200)
            #expect(try await live.text(read) == stored)
        }
        _ = try await live.send(.patch, "/api/investments/1", #"{"current_price":0.0000035}"#)
        #expect(
            try await live.send(
                .post, "/api/investments/1/transactions",
                #"{"type":"buy","date":"2026-01-05","amount":350,"units":100000000}"#).0 == 201)
        let value = try await live.database.run { session in
            try PortfolioSummaryResponse.build(session).totalPortfolioValue
        }
        #expect(value == 350)
    }

    // MARK: - No category (question 12, ADR-301)

    /// "No category" on a payment to a payee with a default stays without one, in the list, the
    /// totals and after a category is chosen again.
    @Test func noCategoryIsAChoice() async throws {
        let live = try Planned.Live(today: "2026-12-22", [
            BugSweepStatisticsTests.category(9907, "Food"), BugSweepStatisticsTests.category(9908, "Fun"),
            "UPDATE recipients SET default_category_id = 9907 WHERE id = 1",
            R4.transaction(id: 1, date: "2026-12-01", amount: "-10"),
            R4.transaction(id: 2, date: "2026-12-02", amount: "-20"),
        ])
        func category() async throws -> WireValue? {
            try await live.send(.get, "/api/transactions/1").1?.objectValue?["category_id"]
        }
        #expect(try await category() == .number(9907))
        #expect(try await live.send(.patch, "/api/transactions/1", #"{"category_id":null}"#).0 == 200)
        #expect(try await category() == .null)
        let spent = try await live.database.run { session in
            try session.row(
                """
                SELECT dec_sum(t.amount) AS v FROM transactions t LEFT JOIN recipients r ON r.id = t.recipient_id
                LEFT JOIN recipients pr ON pr.id = r.primary_recipient_id
                WHERE \(TransactionsArea.effectiveCategoryId) = 9907
                """)?.optionalText("v")
        }
        #expect(spent.flatMap(Double.init) == -20)
        #expect(try await live.send(.patch, "/api/transactions/1", #"{"category_id":9908}"#).0 == 200)
        #expect(try await category() == .number(9908))
    }

    // MARK: - Unlink a payment (question 13), loans and short months (A05-13, A05-17)

    static func unlink(_ live: Planned.Live, _ plan: Int, _ transaction: Int) async throws -> Int {
        try await live.send(.delete, "/api/planned-transactions/\(plan)/executions/\(transaction)").0
    }

    /// The newest payment moved the plan on, so without it the plan stands on that date again; an
    /// older one leaves the plan where it is. A finished plan is open again.
    @Test func unlinkingAPaymentTakesItBack() async throws {
        let live = try Planned.Live(today: "2026-03-05", [
            Planned.plan(1, date: "2026-01-31", amount: "-100", pattern: "monthly"),
            Planned.plan(2, date: "2026-03-01", amount: "-50"),
            R4.transaction(id: 1, date: "2026-01-31", amount: "-100"),
            R4.transaction(id: 2, date: "2026-02-28", amount: "-100"),
            R4.transaction(id: 3, date: "2026-03-01", amount: "-50"),
        ])
        #expect(try await live.execute(1, transaction: 1, on: "2026-01-31") == 200)
        #expect(try await live.plan(1) == "2026-02-28|-100.0000|0")
        #expect(try await live.execute(1, transaction: 2, on: "2026-02-28") == 200)
        #expect(try await live.plan(1) == "2026-03-31|-100.0000|0")

        #expect(try await Self.unlink(live, 1, 2) == 200)
        #expect(try await live.plan(1) == "2026-02-28|-100.0000|0")
        let day = "SELECT CAST(recurrence_day AS TEXT) AS v FROM planned_transactions WHERE id = 1"
        #expect(try await live.text(day) == "31")
        #expect(try await live.text("SELECT last_executed_date AS v FROM planned_transactions WHERE id = 1") == "2026-01-31")
        // Marked again, it moves on to the 31st as before.
        #expect(try await live.execute(1, transaction: 2, on: "2026-02-28") == 200)
        #expect(try await live.plan(1) == "2026-03-31|-100.0000|0")
        #expect(try await Self.unlink(live, 1, 1) == 200)
        #expect(try await live.plan(1) == "2026-03-31|-100.0000|0")
        #expect(try await Self.unlink(live, 1, 1) == 404)

        #expect(try await live.execute(2, transaction: 3, on: "2026-03-01") == 200)
        #expect(try await live.plan(2) == "2026-03-01|-50.0000|1")
        #expect(try await Self.unlink(live, 2, 3) == 200)
        #expect(try await live.plan(2) == "2026-03-01|-50.0000|0")
        #expect(try await live.text("SELECT COUNT(*) || '' AS v FROM transactions") == "3")
    }

    /// A loan whose date was moved past two installments ends after its last one, and unlinking a
    /// payment brings that installment back.
    @Test func aLoanMovedPastInstallmentsEndsAfterItsLast() async throws {
        let live = try Planned.Live(today: "2026-01-20", (1...3).map {
            R4.transaction(id: $0, date: "2026-0\($0 + 3)-15", amount: "-166.67")
        })
        let created = try await live.send(
            .post, "/api/planned-transactions", Planned.interestOnlyLoan(term: 5, start: "2026-01-01"))
        #expect(created.0 == 201)
        let id = try #require(created.1?.objectValue?["id"]?.wireNumber).int
        let dates = try await live.database.run { session in
            let row = try session.row(
                """
                SELECT pt.*, 0 AS execution_count, \(PlannedArea.LoanTable.column)
                FROM planned_transactions pt WHERE pt.id = \(id)
                """)
            return try row.map { try PlannedArea.Commitment($0).loan?.installments.map(\.due) ?? [] } ?? []
        }
        try #require(dates.count == 5)
        #expect(try await live.send(.patch, "/api/planned-transactions/\(id)", #"{"planned_date":"\#(dates[2])"}"#).0 == 200)
        #expect(try await live.plan(id)?.hasPrefix(dates[2]) == true)
        #expect(try await live.execute(id, transaction: 1, on: dates[2]) == 200)
        #expect(try await live.plan(id)?.hasPrefix(dates[3]) == true)
        #expect(try await live.execute(id, transaction: 2, on: dates[3]) == 200)
        #expect(try await live.execute(id, transaction: 3, on: dates[4]) == 200)
        #expect(try await live.plan(id)?.hasSuffix("|1") == true)
        #expect(try await Self.unlink(live, id, 3) == 200)
        let open = try #require(try await live.plan(id))
        #expect(open.hasPrefix(dates[4]) && open.hasSuffix("|0"))
    }

    /// The row says on which day a series belongs while a short month has moved its date.
    @Test func theRowNamesTheDayOfAShortenedSeries() async throws {
        let live = try Planned.Live(today: "2026-02-05", [
            Planned.plan(1, date: "2026-01-31", amount: "-100", pattern: "monthly"),
            R4.transaction(id: 1, date: "2026-01-31", amount: "-100"),
        ])
        func day() async throws -> WireValue? {
            try await live.database.run { session in
                let row = try PlannedArea.getById(session, id: PlannedTransactionID(1))?.json
                return row.flatMap { try? WireValue.parse(JSONEncoder().encode($0)) }?.objectValue?["recurrence_day"]
            }
        }
        #expect(try await day() == nil)
        #expect(try await live.execute(1, transaction: 1, on: "2026-01-31") == 200)
        #expect(try await day() == .number(31))
    }

    // MARK: - Undoing a broker import (question 15)

    /// The holding that the review made goes with the import, unless something else uses it.
    @Test func undoingAnImportRemovesTheHoldingItMade() async throws {
        for used in [false, true] {
            let database = try Seed.database([
                Seed.account(1, "Broker"),
                "INSERT INTO portfolio_import_batches (id, adapter_name, status, account_id, is_brokerage, custom_config,"
                    + " default_asset_class) VALUES (1, 'portfolio_generic', 'awaiting_review', 1, 0, vision_jsonb('{}'),"
                    + " 'stock')",
                "INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status, tx_date, type, type_raw,"
                    + " symbol_raw, name_raw, units, price_per_unit, amount, currency, route, error_message) VALUES (1, 1, 0, 'error',"
                    + " '2026-01-02', 'buy', 'Buy', 'NEW', 'New share', vision_numeric('10', 18, 8),"
                    + " vision_numeric('9', 18, 6), vision_numeric('90', 18, 4), 'EUR', 'portfolio',"
                    + " '\(PortfolioImportOverridesArea.unresolvedInstrument)')",
                Seed.investment(1),
            ])
            try await database.run { session throws in
                let made = try PortfolioImportOverridesArea.createInvestmentFromRow(session, batch: 1, row: 1)
                let id = InvestmentID(Int(try made.int64("id")))
                #expect(
                    try PortfolioImportOverridesArea.overrideInvestments(
                        session, batch: 1, rowIds: [1], investmentId: id.rawValue) == 1)
                _ = try PortfolioImportCommitArea.commitReviewedPortfolioImport(session, 1, nil)
                #expect(try session.rows("SELECT id FROM portfolio_transactions").count == 1)
                if used {
                    try session.write(Seed.trade(900, on: id.rawValue, "buy", "2026-01-05", "10", units: "1"))
                }
                _ = try PortfolioImportBatchesArea.rollback(session, 1)
                #expect(try session.rows("SELECT id FROM investments").count == (used ? 2 : 1))
            }
        }
    }

    // MARK: - A sale at a loss without units (A06-4) and a split by hand (A06-24)

    /// A bond of 1,000 that was sold for 900 is gone and lost 100; without the mark, 100 is left.
    @Test func aClosingSaleRealisesTheLoss() async throws {
        let live = try Planned.Live(today: "2026-01-10", [
            Self.laterIds, Seed.investment(1, "bond", price: nil, rate: "5"), Seed.trade(1, "buy", "2025-12-01", "1000"),
            Seed.investment(2),
        ])
        func summary() async throws -> (value: Double, realized: Double, chart: Double) {
            try await live.database.run { session in
                let holding = try #require(try PortfolioSummaryResponse.build(session).summaries.first { $0.id == 1 })
                let today = try #require(try SnapshotBuilder.computeDailySnapshots("EUR", session).last)
                return (holding.currentValue, holding.realizedGain, today.gainLoss)
            }
        }
        let created = try await live.send(
            .post, "/api/investments/1/transactions",
            #"{"type":"sell","date":"2026-01-05","amount":900,"closes_position":true}"#)
        #expect(created.0 == 201)
        #expect(created.1?.objectValue?["closes_position"] == .bool(true))
        #expect(try await summary() == (0, -100, -100))
        let id = try #require(created.1?.objectValue?["id"]?.wireNumber).int
        #expect(try await live.send(.patch, "/api/investments/transactions/\(id)", #"{"closes_position":false}"#).0 == 200)
        #expect(try await summary().value > 100)
        let refused = try await live.send(
            .post, "/api/investments/2/transactions",
            #"{"type":"sell","date":"2026-01-05","amount":9,"units":1,"closes_position":true}"#)
        #expect(refused.0 == 400)
    }

    /// A split needs the units after it and no amount; the holding keeps its cost.
    @Test func aSplitIsEnteredByHand() async throws {
        let live = try Planned.Live(today: "2026-01-10", [
            Self.laterIds, Seed.investment(1), Seed.trade(1, "buy", "2025-12-01", "100", units: "10"),
        ])
        let path = "/api/investments/1/transactions"
        #expect(try await live.send(.post, path, #"{"type":"split","date":"2026-01-05","units":20}"#).0 == 201)
        #expect(try await live.send(.post, path, #"{"type":"split","date":"2026-01-06"}"#).0 == 400)
        let holding = try await live.database.run { session in
            try #require(try PortfolioSummaryResponse.build(session).summaries.first)
        }
        #expect(holding.currentValue == 200 && holding.totalInvested == 100)
    }

    // MARK: - The migration (ADR-301)

    /// Version 7 with data: the runner writes a verified copy first, every row stays as it was, and
    /// the way back gives the same rows and the same schema.
    @Test func theMigrationKeepsEveryRow() throws {
        let directory = try MigrationRunnerTests.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("vision.sqlite3").path
        let migrations = PersistenceTests.migrations.path
        var options = MigrationRunnerTests.options(at: MigrationRunnerTests.recordedAtMs)
        options.targetVersion = 7
        _ = try MigrationRunner.run(databaseFile: file, migrationsDirectory: migrations, options: options)
        do {
            let writer = try MigrationRunner.open(file, role: .writer)
            for statement in [
                R4.recipients, R4.account(1), R4.transaction(id: 1, date: "2026-01-02", amount: "-10"),
                Seed.investment(1, "crypto", price: "0.000004"), Seed.investment(2, price: nil),
                Seed.investment(3, price: "123456.789012"),
                Seed.trade(1, "buy", "2026-01-02", "350", units: "100000000"),
                Planned.plan(1, date: "2026-01-31", amount: "-100", pattern: "monthly"),
                "INSERT INTO asset_price_history (investment_id, price_date, close_price, source) VALUES"
                    + " (1, '2026-01-02', vision_numeric('0.000003', 18, 6), 'provider')",
                "INSERT INTO watchlist (name, symbol, asset_class, currency, target_price) VALUES"
                    + " ('Coin', 'COIN', 'crypto', 'EUR', vision_numeric('0.5', 18, 6))",
                // The last holding was deleted, so its id must not come back.
                Seed.investment(9), "DELETE FROM investments WHERE id = 9",
            ] { try writer.execute(statement) }
        }
        let tables = [
            "investments", "asset_price_history", "watchlist", "transactions", "planned_transactions",
            "portfolio_transactions", "sqlite_sequence",
        ]
        func state(_ path: String, columns: [String: String]? = nil) throws -> [String: [String]] {
            let reader = try MigrationRunner.open(path, role: .reader)
            return try Dictionary(uniqueKeysWithValues: tables.map { table in
                let names = try columns?[table] ?? Self.columns(reader, table)
                return (table, try reader.rows("SELECT json_array(\(names)) AS v FROM \(table)").map { try $0.text("v") }.sorted())
            })
        }
        func fingerprint(_ path: String) throws -> String {
            try MigrationRunner.schemaFingerprint(try MigrationRunner.open(path, role: .reader))
        }
        let before = try state(file)
        let schema = try fingerprint(file)
        let old = try MigrationRunner.open(file, role: .reader)
        let columns = try Dictionary(uniqueKeysWithValues: tables.map { ($0, try Self.columns(old, $0)) })
        #expect(before["investments"]?.count == 3 && before["watchlist"]?.count == 1)

        let result = try MigrationRunner.run(
            databaseFile: file, migrationsDirectory: migrations,
            options: MigrationRunnerTests.options(at: MigrationRunnerTests.recordedAtMs))
        #expect(result.applied == ["0008_exact_prices_and_choices"])
        let copy = try #require(result.backupFile)
        try MigrationRunner.verifyCopy(copy)
        #expect(try state(copy) == before)
        #expect(try fingerprint(copy) == schema)
        #expect(try state(file, columns: columns) == before)
        do {
            let writer = try MigrationRunner.open(file, role: .writer)
            #expect(try MigrationRunner.foreignKeyViolations(writer).isEmpty)
            try writer.execute(
                "INSERT INTO investments (name, asset_class, currency, current_price) VALUES"
                    + " ('Next', 'crypto', 'EUR', vision_price('0.0000035'))")
            let next = try writer.rows("SELECT id || '|' || current_price AS v FROM investments ORDER BY id DESC").first
            #expect(try next?.text("v") == "10|0.000003500000")
            try writer.execute("DELETE FROM investments WHERE id = 10")
            try writer.execute("UPDATE sqlite_sequence SET seq = 9 WHERE name = 'investments'")
        }
        _ = try MigrationRunner.revertLatest(databaseFile: file, migrationsDirectory: migrations)
        #expect(try state(file) == before)
        #expect(try fingerprint(file) == schema)
    }

    private static func columns(_ connection: SQLiteConnection, _ table: String) throws -> String {
        try connection.rows("SELECT name FROM pragma_table_info('\(table)') ORDER BY cid").map { try $0.text("name") }
            .joined(separator: ", ")
    }
}

extension Double {
    fileprivate var int: Int { Int(self) }
}

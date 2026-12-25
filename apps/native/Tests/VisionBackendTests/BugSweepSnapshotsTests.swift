import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The daily portfolio snapshots (bug sweep, area A06): what the performance and net worth
/// charts read. Each test runs the real walk over a scratch database on a fixed day,
/// Saturday 2026-01-10 in Brussels.
@Suite struct BugSweepSnapshotsTests {
    static let stamp = "'2026-01-01T09:00:00.000000Z'"
    static let hash = String(repeating: "a", count: 64)

    static func investment(
        _ id: Int, _ assetClass: String = "stock", currency: String = "EUR", price: String? = "10",
        rate: String = "0", active: Bool = true
    ) -> String {
        "INSERT INTO investments (id, name, asset_class, currency, current_price, interest_rate, is_active,"
            + " created_at, updated_at) VALUES (\(id), 'Holding \(id)', '\(assetClass)', '\(currency)',"
            + " \(price.map { "vision_numeric('\($0)', 18, 6)" } ?? "NULL"), vision_numeric('\(rate)', 8, 4),"
            + " \(active ? 1 : 0), \(stamp), \(stamp))"
    }

    static func trade(
        _ id: Int, on investment: Int = 1, _ type: String, _ date: String, _ amount: String, units: String = "0",
        currency: String = "EUR", account: Int? = nil
    ) -> String {
        "INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, currency, account_id,"
            + " created_at, updated_at) VALUES (\(id), \(investment), '\(type)', '\(date)',"
            + " vision_numeric('\(amount)', 18, 4), vision_numeric('\(units)', 18, 8), '\(currency)',"
            + " \(account.map(String.init) ?? "NULL"), \(stamp), \(stamp))"
    }

    static func rate(_ currency: String, _ date: String, _ toEur: String, latest: Bool = false) -> String {
        "INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest) VALUES"
            + " ('\(currency)', vision_numeric('\(toEur)', 20, 10), '\(date)', \(latest ? 1 : 0))"
    }

    static func account(_ id: Int, _ name: String) -> String {
        "INSERT INTO accounts (id, name, currency, type, created_at, updated_at, import_identity) VALUES"
            + " (\(id), '\(name)', 'EUR', 'brokerage', \(stamp), \(stamp),"
            + " '00000000-0000-4000-8000-00000000000\(id)')"
    }

    /// A migrated scratch database with the seed, on the fixed day.
    static func database(_ seed: [String]) throws -> BackendDatabase {
        let file = try ParityTests.migratedDatabase(seed: seed, foreignKeysWhileSeeding: false)
        return BackendDatabase(
            path: file.path, time: ParityTests.recorderTime,
            wall: { SQLTimestamps.Instant(ms: 1_768_046_400_000) })
    }

    static func walk(_ seed: [String], currency: String = "EUR") async throws -> [String: SnapshotBuilder.Row] {
        let rows = try await database(seed).run { session in
            try SnapshotBuilder.computeDailySnapshots(currency, session)
        }
        return Dictionary(uniqueKeysWithValues: rows.map { ($0.snapshotDate, $0) })
    }

    // MARK: - Archived holdings (A06-2, A06-3)

    /// An archived holding is not valued, so the money put into it is not in "invested" either:
    /// otherwise every day it was held shows its whole cost as a loss.
    @Test func anArchivedHoldingLeavesNoInvestedMoneyBehind() async throws {
        let rows = try await Self.walk([
            Self.investment(1),
            Self.investment(2, active: false),
            Self.trade(1, on: 2, "buy", "2025-12-01", "10000", units: "100"),
            Self.trade(2, on: 2, "sell", "2026-01-05", "12000", units: "100"),
            Self.trade(3, "buy", "2026-01-03", "100", units: "10"),
        ])
        #expect(rows.keys.min() == "2026-01-01")
        #expect(rows["2026-01-02"]?.invested == 0)
        #expect(rows["2026-01-04"]?.invested == 100)
        #expect(rows["2026-01-04"]?.gainLoss == 0)
        #expect(rows["2026-01-10"]?.invested == 100)
        #expect(rows["2026-01-10"]?.value == 100)
    }

    /// An archived holding with a transfer between own accounts does not stop the snapshots of
    /// the holdings that are still active.
    @Test func anArchivedHoldingWithATransferDoesNotStopTheSnapshots() async throws {
        let rows = try await Self.walk([
            Self.investment(1),
            Self.investment(2, "crypto", active: false),
            Self.trade(1, "buy", "2026-01-03", "100", units: "10"),
            Self.trade(2, on: 2, "buy", "2026-01-02", "50", units: "5", account: 1),
            "INSERT INTO portfolio_asset_transfers (id, investment_id, source_account_id, destination_account_id,"
                + " date, units, import_batch_id, staging_row_id, source_record_hash, dedup_fingerprint,"
                + " dedup_fingerprint_version) VALUES (3, 2, 1, 2, '2026-01-04', vision_numeric('5', 18, 8), 0, 0,"
                + " '\(Self.hash)', '\(Self.hash)', 1)",
            Self.trade(4, on: 2, "sell", "2026-01-05", "60", units: "5", account: 2),
        ])
        #expect(rows["2026-01-10"]?.value == 100)
        #expect(rows["2026-01-10"]?.invested == 100)
    }

    // MARK: - No holdings left (A06-5)

    /// Deleting the last holding clears its history, so the charts do not keep showing it.
    @Test func deletingTheLastHoldingClearsTheHistory() async throws {
        let database = try Self.database([
            Self.investment(1), Self.trade(1, "buy", "2026-01-03", "100", units: "10"),
        ])
        #expect(try await SnapshotBuilder.computeAndStoreSnapshots(database: database).count == 10)
        _ = try await database.run { session in try session.write("DELETE FROM investments") }
        #expect(try await SnapshotBuilder.computeAndStoreSnapshots(database: database).isEmpty)
        #expect(try await Self.history(database).isEmpty)
    }

    /// A read that fails keeps the stored history: only a portfolio without holdings clears it.
    @Test func aFailedReadKeepsTheHistory() async throws {
        let database = try Self.database([
            Self.investment(1), Self.trade(1, "buy", "2026-01-03", "100", units: "10"),
        ])
        _ = try await SnapshotBuilder.computeAndStoreSnapshots(database: database)
        _ = try await database.run { session in
            try session.write("ALTER TABLE portfolio_transactions RENAME TO unreadable")
        }
        await #expect(throws: (any Error).self) {
            _ = try await SnapshotBuilder.computeAndStoreSnapshots(database: database)
        }
        #expect(try await Self.history(database).count == 10)
    }

    /// The stored history: `currency day` to value.
    static func history(_ database: BackendDatabase) async throws -> [String: String] {
        try await database.run { session in
            var values: [String: String] = [:]
            for row in try session.rows("SELECT currency, snapshot_date, value FROM portfolio_performance_snapshots") {
                values["\(try row.text("currency")) \(try row.text("snapshot_date"))"] = try row.text("value")
            }
            return values
        }
    }

    // MARK: - Performance by broker (A06-1)

    /// The stored broker split, one line per account and day.
    static func brokerSplit(_ database: BackendDatabase) async throws -> [String] {
        try await database.run { session in
            try session.rows(
                """
                SELECT snapshot_date, currency, account_key, account_name, value, invested, gain_loss
                FROM portfolio_broker_snapshots ORDER BY snapshot_date, currency, account_key
                """
            ).map { row in
                try ["snapshot_date", "currency", "account_key", "account_name", "value", "invested", "gain_loss"]
                    .map { try row.text($0) }.joined(separator: " | ")
            }
        }
    }

    /// The start-up work records today's value per broker, a second run on the same day replaces
    /// it, and the days before stay as they were recorded.
    @Test func theStartupWorkRecordsTodaysValuePerBroker() async throws {
        let database = try Self.database([
            Self.account(1, "Alpha"), Self.account(2, "Beta"),
            Self.investment(1), Self.investment(2), Self.investment(3, "savings", price: nil),
            Self.trade(1, "buy", "2026-01-03", "80", units: "10", account: 1),
            Self.trade(2, on: 2, "buy", "2026-01-04", "200", units: "20", account: 2),
            Self.trade(3, on: 3, "buy", "2026-01-05", "500"),
            "INSERT INTO portfolio_broker_snapshots (snapshot_date, currency, account_key, account_id, account_name,"
                + " value, invested, gain_loss) VALUES ('2026-01-09', 'EUR', 'account:1', 1, 'Old name', '1.00',"
                + " '1.00', '0.00')",
        ])
        let effects = WarmupAdapters.effects(services: .init(database: database))
        try await effects.computeAndStoreSnapshots()
        let yesterday = "2026-01-09 | EUR | account:1 | Old name | 1.00 | 1.00 | 0.00"
        #expect(try await Self.brokerSplit(database) == [
            yesterday,
            "2026-01-10 | EUR | account:1 | Alpha | 100.00 | 80.00 | 20.00",
            "2026-01-10 | EUR | account:2 | Beta | 200.00 | 200.00 | 0.00",
            "2026-01-10 | EUR | unassigned | Unassigned | 500.00 | 500.00 | 0.00",
        ])
        // The savings leave: the split of today follows, without a second row per account.
        _ = try await database.run { session in
            try session.write("UPDATE investments SET is_active = 0 WHERE id = 3")
        }
        try await effects.computeAndStoreSnapshots()
        #expect(try await Self.brokerSplit(database) == [
            yesterday,
            "2026-01-10 | EUR | account:1 | Alpha | 100.00 | 80.00 | 20.00",
            "2026-01-10 | EUR | account:2 | Beta | 200.00 | 200.00 | 0.00",
        ])
    }

    /// The analysis data set over the broker split reads the holdings without an account too.
    @Test func theBrokerHistoryAnalysisReadsUnassignedHoldings() async throws {
        let database = try Self.database([
            Self.investment(1), Self.trade(1, "buy", "2026-01-03", "80", units: "10"),
        ])
        try await SnapshotBuilder.refreshHistory(database: database)
        let transport = RoutingAPITransport(
            backend: .live(.init(database: database, fetcher: ParityTests.StubFetcher(stubs: [:]))))
        let url = try #require(URL(string: "http://127.0.0.1:3001/api/analysis/execute"))
        let body = #"{"mode":"visual","plan":{"datasetId":"broker-history","fields":["date","account_name","value"]},"#
            + #""requestId":"broker-1"}"#
        let response = try await transport.send(
            APIRequest(
                method: .post, url: url, headers: ["Content-Type": "application/json"], body: Data(body.utf8)))
        #expect(response.status == 200)
        let data = WireValue.parse(response.body)?.objectValue?["data"]?.objectValue
        let rows = data?["rows"]?.arrayValue?.map(\.objectValue)
        #expect(rows?.count == 1)
        #expect(rows?.first??["account_name"]?.stringValue == "Unassigned")
        #expect(rows?.first??["value"]?.stringValue == "100.00")
    }

    // MARK: - Foreign savings, bonds and property (A06-7)

    /// A dollar account is worth what it is worth at the day's exchange rate, in the chart as in
    /// the headline, and the line without currency effects keeps the rate of the deposit.
    @Test func foreignSavingsFollowTheExchangeRateInTheChart() async throws {
        let database = try Self.database([
            Self.rate("USD", "2026-01-03", "0.95"), Self.rate("USD", "2026-01-09", "0.85", latest: true),
            Self.investment(1, "savings", currency: "USD", price: nil),
            Self.trade(1, "buy", "2026-01-03", "10000", currency: "USD"),
            Self.trade(2, "sell", "2026-01-09", "4000", currency: "USD"),
        ])
        let rows = try await database.run { session in
            try SnapshotBuilder.computeDailySnapshots("EUR", session)
        }
        let headline = try await database.run { session in
            try PortfolioSummaryResponse.build(session).totalPortfolioValue
        }
        let days = Dictionary(uniqueKeysWithValues: rows.map { ($0.snapshotDate, $0) })
        #expect(days["2026-01-08"]?.value == 9500)
        #expect(headline == 5100)
        #expect(days["2026-01-10"]?.value == 5100)
        #expect(days["2026-01-10"]?.cashValue == 5100)
        #expect(days["2026-01-10"]?.valueFxNeutral == 5700)
    }

    // MARK: - After a write (A06-19)

    /// A back-dated trade reaches the history without a restart: one run after the writes settle.
    @Test func aBackDatedTradeReachesTheHistory() async throws {
        let database = try Self.database([Self.investment(1)])
        let service = BackendPortfolioService(
            dependencies: InProcessBackend.AppDependencies(
                database: database, fetcher: ParityTests.StubFetcher(stubs: [:])))
        let payload = PortfolioEditingPayload([
            "type": .string("buy"), "date": .string("2025-12-20"), "amount": .string("100"), "units": .string("10"),
        ])
        _ = try await service.portfolioCreateTransaction(investmentId: InvestmentID(1), payload: payload)
        var stored = try await Self.history(database)
        for _ in 0..<200 where stored.isEmpty {
            try await Task.sleep(for: .milliseconds(100))
            stored = try await Self.history(database)
        }
        #expect(stored["EUR 2025-12-20"] == "100.000000")
        #expect(stored["EUR 2026-01-10"] == "100.000000")
    }

    // MARK: - Splits (A06-15, A06-16)

    /// The clean-up keeps the closes of a position that was split and partly sold: 10 units
    /// became 20, 10 were sold, 10 are still held.
    @Test func theCleanUpKeepsTheClosesAfterASplitAndASale() async throws {
        let database = try Self.database([
            Self.investment(1),
            Self.trade(1, "buy", "2026-01-02", "100", units: "10"),
            Self.trade(2, "split", "2026-01-04", "0", units: "20"),
            Self.trade(3, "sell", "2026-01-06", "60", units: "10"),
            "INSERT INTO asset_price_history (investment_id, price_date, close_price, source) VALUES"
                + " (1, '2026-01-05', '5.000000', 'yahoo'), (1, '2026-01-08', '6.000000', 'yahoo')",
        ])
        let kept = try await database.run { session -> [String] in
            let found = try #require(try QuoteBackfill.investmentWithHoldingWindows(session, 1))
            #expect(found.windows == [QuoteBackfill.HoldingWindow(fromDate: "2026-01-02", toDate: nil)])
            #expect(try QuoteBackfill.investmentsWithHoldingWindows(session).map(\.windows) == [found.windows])
            try QuoteBackfill.cleanupStaleQuotes(session, 1, found.windows, todayUtc: "2026-01-10")
            return try QuoteBackfill.storedPriceDates(session, 1)
        }
        #expect(kept == ["2026-01-05", "2026-01-08"])
    }

    /// A split does not change what the position is worth: 10 units of 10 are 20 units of 5.
    @Test func aSplitWithoutANewQuoteKeepsTheValue() async throws {
        let rows = try await Self.walk([
            Self.investment(1, price: "5"),
            Self.trade(1, "buy", "2026-01-02", "100", units: "10"),
            Self.trade(2, "split", "2026-01-04", "0", units: "20"),
        ])
        for day in ["2026-01-03", "2026-01-04", "2026-01-09", "2026-01-10"] {
            #expect(rows[day]?.value == 100, "\(day)")
        }
    }

    // MARK: - Bonds (A06-18, A06-20)

    /// A bond that was sold is worth nothing afterwards, also with a price still stored, and it
    /// was worth nothing before it was bought.
    @Test func aSoldBondDoesNotGetItsStoredPriceBack() async throws {
        let rows = try await Self.walk([
            Self.investment(1, "bond", price: "1000"),
            Self.trade(1, "buy", "2026-01-03", "1000"),
            Self.trade(2, "sell", "2026-01-06", "1000"),
        ])
        #expect(rows["2026-01-02"]?.value == 0)
        #expect(rows["2026-01-05"]?.value == 1000)
        #expect(rows["2026-01-06"]?.value == 0)
        #expect(rows["2026-01-10"]?.value == 0)
    }

    /// A property that was only a gift, with a value entered by hand, keeps showing that value.
    @Test func aGiftedPropertyKeepsItsEnteredValue() async throws {
        let rows = try await Self.walk([
            Self.investment(1, "real_estate", price: "250000"), Self.trade(1, "gift", "2026-01-03", "200000"),
        ])
        #expect(rows["2026-01-10"]?.value == 250_000)
    }

    /// A return of capital lowers the value of a bond that was entered with units.
    @Test func aReturnOfCapitalLowersTheValueOfABondWithUnits() async throws {
        let rows = try await Self.walk([
            Self.investment(1, "bond", price: nil),
            Self.trade(1, "buy", "2026-01-03", "1000", units: "10"),
            Self.trade(2, "return_of_capital", "2026-01-06", "200"),
        ])
        #expect(rows["2026-01-05"]?.value == 1000)
        #expect(rows["2026-01-10"]?.value == 800)
        #expect(rows["2026-01-10"]?.invested == 800)
    }

    // MARK: - The first days of a foreign holding (A06-21)

    /// A first trade on a Saturday converts at Friday's rate, not at today's.
    @Test func aFirstTradeInAWeekendUsesFridaysRate() async throws {
        let rows = try await Self.walk([
            Self.rate("USD", "2025-12-31", "0.5"), Self.rate("USD", "2026-01-02", "0.88"),
            Self.rate("USD", "2026-01-09", "0.95", latest: true),
            Self.investment(1, currency: "USD").replacingOccurrences(of: "2026-01-01T09", with: "2026-01-05T09"),
            Self.trade(1, "buy", "2026-01-03", "100", units: "10", currency: "USD"),
        ])
        #expect(rows.keys.min() == "2026-01-03")
        #expect(rows["2026-01-03"]?.value == 88)
        #expect(rows["2026-01-03"]?.invested == 88)
        #expect(rows["2026-01-08"]?.value == 88)
        #expect(rows["2026-01-10"]?.value == 95)
    }

    // MARK: - Another reporting currency (A06-8)

    /// The charts read the history in the reporting currency of the settings: it is kept in that
    /// currency beside EUR, and a newly chosen currency has its history once the choice is saved.
    @Test func theHistoryIsKeptInTheReportingCurrency() async throws {
        let database = try Self.database([
            "INSERT INTO user_settings (key, value, updated_at) VALUES"
                + " ('app_settings', vision_jsonb('{\"defaultCurrency\":\"USD\"}'), \(Self.stamp))",
            Self.rate("USD", "2026-01-03", "0.8", latest: true), Self.rate("GBP", "2026-01-03", "1.25", latest: true),
            Self.investment(1), Self.trade(1, "buy", "2026-01-03", "100", units: "10"),
        ])
        try await WarmupAdapters.effects(services: .init(database: database)).computeAndStoreSnapshots()
        let first = try await Self.history(database)
        #expect(first["EUR 2026-01-10"] == "100.000000")
        #expect(first["USD 2026-01-10"] == "125.000000")
        #expect(try await Self.brokerSplit(database).count == 2)

        let settings = BackendSettingsService(database: database)
        let current = try await settings.readNativeSetting(.appSettings)
        _ = try await settings.saveNativeSetting(
            .appSettings, value: .object(["defaultCurrency": .string("GBP")]), expected: current.expected)
        let second = try await Self.history(database)
        #expect(second["GBP 2026-01-10"] == "80.000000")
        #expect(second["EUR 2026-01-10"] == "100.000000")
        #expect(second["USD 2026-01-10"] == nil)
        let performance = try await BackendPortfolioService(
            dependencies: InProcessBackend.AppDependencies(database: database)
        ).portfolioPerformance(currency: .init(rawValue: "GBP") ?? .eur, period: .all)
        #expect(performance.snapshots.last?.value == 80)
    }
}

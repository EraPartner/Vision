import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The reads the November and December 2026 performance lists share between the parts of one
/// screen answer as the separate reads did.
@Suite struct SharedReadsTests {
    typealias R4 = AstraReport4BackendTests

    private static func database(_ seed: [String], today: String) throws -> BackendDatabase {
        let file = try ParityTests.migratedDatabase(seed: seed)
        let now = Int64(PriceHistory.noon(today))
        return BackendDatabase(
            path: file.path, time: ParityTests.recorderTime, wall: { SQLTimestamps.Instant(ms: now) })
    }

    /// Two active holdings, two archived ones, a foreign currency, and a purchase after today.
    private static let holdings: [String] = {
        let stamp = R4.stamp
        func investment(_ id: Int, _ currency: String, active: Bool) -> String {
            "(\(id), 'Holding \(id)', 'H\(id)', 'stock', '\(currency)', vision_numeric('12', 18, 6), \(active ? 1 : 0),"
                + " 'manual', \(stamp), \(stamp))"
        }
        func trade(_ id: Int, _ investment: Int, _ type: String, _ date: String, _ units: String, _ amount: String)
            -> String
        {
            "(\(id), \(investment), '\(type)', '\(date)', vision_numeric('\(amount)', 18, 4),"
                + " vision_numeric('\(units)', 18, 8), vision_numeric('10', 18, 6),"
                + " '\(investment == 2 ? "USD" : "EUR")', 1, \(stamp), \(stamp))"
        }
        return [
            R4.recipients, R4.account(1, type: "brokerage"), R4.account(2),
            R4.transaction(id: 1, date: "2025-11-05", amount: "250", account: 2),
            "INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, updated_at) VALUES"
                + " ('USD', vision_numeric('0.8', 20, 10), '2024-01-01', 0, \(stamp)),"
                + " ('USD', vision_numeric('0.9', 20, 10), '2025-12-01', 1, \(stamp))",
            "INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, is_active,"
                + " price_provider, created_at, updated_at) VALUES "
                + [
                    investment(1, "EUR", active: true), investment(2, "USD", active: true),
                    investment(3, "EUR", active: false), investment(4, "EUR", active: false),
                ].joined(separator: ", "),
            "INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,"
                + " currency, account_id, created_at, updated_at) VALUES "
                + [
                    trade(1, 1, "buy", "2024-02-01", "10", "100"), trade(2, 2, "buy", "2024-03-01", "5", "50"),
                    trade(3, 3, "buy", "2024-04-01", "4", "40"), trade(4, 1, "sell", "2024-12-31", "2", "30"),
                    trade(5, 1, "sell", "2025-06-01", "3", "45"), trade(6, 3, "sell", "2025-07-01", "4", "60"),
                    trade(7, 2, "sell", "2025-12-15", "1", "20"), trade(8, 1, "sell", "2026-06-01", "1", "99"),
                    trade(9, 4, "buy", "2024-05-01", "7", "70"),
                ].joined(separator: ", "),
        ]
    }()

    /// Consolidated-95 #2, #51 and #70: with and without the shared reads the screens get the
    /// same answers, and a write is seen by the next read.
    @Test func screensShareOneSummaryAndOneReadOfTheAccounts() async throws {
        let database = try Self.database(Self.holdings, today: "2026-01-15")
        let caches = BackendResponseCaches()
        @Sendable func answers(_ caches: BackendResponseCaches?) async throws -> [JSONValue] {
            try await database.run { session in
                [
                    try AccountsArea.accountTotals(session, target: "USD", caches: caches).data,
                    try AccountsArea.list(session, active: nil, page: nil, caches: caches).data,
                    try InfoFiguresArea.performance(session, target: "USD", period: "1m", caches: caches).data,
                    try InfoFiguresArea.netWorth(session, target: "USD", page: nil, caches: caches).data,
                    try InfoFiguresArea.portfolioSummary(session, target: "USD", all: false, caches: caches).data,
                ]
            }
        }
        let shared = try await answers(caches)
        #expect(try await answers(nil) == shared)
        struct Rebuilt: Error {}
        // Both memos are filled: neither loader runs again.
        try await database.run { session in
            let stamp = session.changeStamp()
            let now = session.currentInstant().ms
            _ = try caches.activePortfolio.resolve(
                key: "USD:\(session.today())", ttlMs: 60_000, nowMs: now, stamp: stamp) { throw Rebuilt() }
            _ = try caches.accountRows.resolve(key: session.today(), ttlMs: 60_000, nowMs: now, stamp: stamp) {
                throw Rebuilt()
            }
        }
        try await database.run { session in
            _ = try session.rows("UPDATE investments SET current_price = vision_numeric('20', 18, 6) WHERE id = 1")
            _ = try session.rows("UPDATE accounts SET name = 'Renamed' WHERE id = 2")
        }
        let written = try await answers(caches)
        #expect(try await answers(nil) == written)
        #expect(written[0] != shared[0] && written[1] != shared[1] && written[4] != shared[4])
    }

    private static func number(_ value: JSONValue) -> Double? {
        switch value {
        case .int(let number): Double(number)
        case .double(let number): number
        default: nil
        }
    }

    /// Consolidated-95 #4 and #70: replays through several dates over one read of the rows, and
    /// the figures alone, equal separate full summaries.
    @Test(arguments: [nil, "2023-12-31", "2024-12-31", "2025-12-31", "2026-12-31"])
    func replaysOverSharedRowsMatchSeparateSummaries(through: String?) async throws {
        let database = try Self.database(Self.holdings, today: "2026-01-15")
        try await database.run { session in
            let inputs = try PortfolioSummaryResponse.inputs(
                session, target: "EUR", activeInvestmentsOnly: false, cutoff: nil)
            let shared = try PortfolioSummaryResponse.build(
                session, target: "EUR", activeInvestmentsOnly: false, throughDate: through, figuresOnly: true,
                inputs: inputs)
            let alone = try PortfolioSummaryResponse.build(
                session, target: "EUR", activeInvestmentsOnly: false, throughDate: through)
            #expect(shared.summaries.count == 4)
            #expect(try shared.summaries.map { try $0.json } == alone.summaries.map { try $0.json })
            #expect(shared.totals == alone.totals)
            #expect(shared.byAccount == alone.byAccount)
            #expect(shared.presentation == nil && alone.presentation != nil)
        }
    }

    /// Consolidated-95 #4: the tax year's realized gains are its own, also when a year has no
    /// transactions of its own.
    @Test(arguments: [2023, 2024, 2025])
    func theTaxYearKeepsItsRealizedGain(year: Int) async throws {
        let database = try Self.database(Self.holdings, today: "2026-01-15")
        try await database.run { session in
            func realized(_ through: String) throws -> Double {
                try PortfolioSummaryResponse.build(
                    session, target: "EUR", activeInvestmentsOnly: false, throughDate: through
                ).summaries.reduce(0) { $0 + $1.realizedGain }
            }
            let expected = try realized("\(year)-12-31") - realized("\(year - 1)-12-31")
            let dashboard = try BelgianTaxArea.portfolioTaxDashboard(session, year: year, currency: "EUR")
            let shown = dashboard["totals"]?["totalRealizedGain"].flatMap(Self.number)
            #expect(abs((shown ?? .nan) - expected) < 0.001 && (expected > 0) == (year > 2023))
        }
    }

    /// Consolidated-95 #7: each archived holding lists its own transactions and figures.
    @Test func archivedHoldingsKeepTheirOwnTransactions() async throws {
        let database = try Self.database(Self.holdings, today: "2026-01-15")
        let summary = try await database.run { session in
            try InfoFiguresArea.portfolioSummary(session, target: "EUR", all: true).data
        }
        let archived = (summary["archivedPresentation"]?.arrayValue ?? []).compactMap(\.objectValue)
        #expect(archived.map { $0["id"]?.intValue } == [3, 4])
        #expect(archived.map { $0["transactionCount"]?.intValue } == [2, 1])
        #expect(archived.map { Self.number($0["realizedGain"] ?? .null) } == [20, 0])
        #expect(archived.map { Self.number($0["totalUnits"] ?? .null) } == [0, 7])
    }

    /// Consolidated-95 #5: a lot put at its place lands where the stable sort put it.
    @Test func acquiredLotsStayInTheirOrder() {
        var random = SeededRandom(state: 7)
        for _ in 0..<40 {
            var sorted: [PortfolioCore.CustodyLot] = []
            var inserted: [PortfolioCore.CustodyLot] = []
            for index in 0..<30 {
                let day = Int.random(in: 1...5, using: &random)
                let lot = PortfolioCore.CustodyLot(
                    acquisitionType: "buy", sourceRecordHash: "\(index)", units: .one, costBasis: .one,
                    costBasisConv: .one, acquiredDate: "2026-01-0\(day)",
                    acquisitionId: Double(Int.random(in: 1...4, using: &random)), currency: "EUR", fxResolved: true)
                sorted = PortfolioCustody.sortedByAcquisition(sorted + [lot])
                PortfolioCustody.insertByAcquisition(lot, into: &inserted)
            }
            #expect(inserted.map(\.sourceRecordHash) == sorted.map(\.sourceRecordHash))
        }
    }

    private struct SeededRandom: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state ^ (state >> 29)
        }
    }

    /// Consolidated-95 #52: the report's balances are the hub's, without its daily history.
    @Test func currentBankBalancesMatchTheHistoryAnswer() async throws {
        let database = try Self.database(Self.holdings, today: "2026-01-15")
        let answers = try await database.run { session in
            try [true, false].map { history in
                try #require(
                    AggregationsArea.bankBalances(session, target: "USD", includeHistory: history).data["data"])
            }
        }
        let (full, current) = (answers[0], answers[1])
        for key in ["accounts", "total_net_position", "unconverted_count", "unconverted_currencies"] {
            #expect(full[key] == current[key] && full[key] != nil)
        }
        #expect(full["total_history"]?.arrayValue?.isEmpty == false)
        #expect(current["total_history"]?.arrayValue?.isEmpty == true)
    }

    /// Consolidated-95 #93: the tax alone is the full calculation's figure.
    @Test(arguments: [0.0, 18_000, 64_500.55, 250_000])
    func theIncomeTaxAloneIsTheCalculationsFigure(gross: Double) throws {
        let household = TaxHousehold(
            try HouseholdMigration.upgrade(
                WireObject([("grossAnnualIncome", .number(gross)), ("taxYear", .number(2025))])))
        let result = try HouseholdTax.compute(household)
        let calculation = BelgianTaxCalculation(result, household).jsonValue.objectValue
        #expect(calculation?["totalPIT"] == TaxJSON.number(BelgianTaxCalculation.totalPIT(result)))
    }

    /// List-74 #4: the pages of one list share the filtered count until a row is written.
    @Test func theFilteredCountIsSharedUntilAWrite() async throws {
        let database = try Self.database(Self.holdings, today: "2026-01-15")
        let counts = ResponseMemo<Int>(maxEntries: 8)
        func totals() async throws -> [Int] {
            try await database.run { session in
                var query = TransactionsArea.ListQuery()
                var narrowed = query
                narrowed.filters.recipientId = 999
                query.offset = IntegralDouble(value: 0)
                return try [query, narrowed].flatMap { query in
                    [
                        try TransactionsArea.allWithCount(session, query, counts: counts).1,
                        try TransactionsArea.allWithCount(session, query, counts: counts).1,
                        try TransactionsArea.allWithCount(session, query).1,
                    ]
                }
            }
        }
        #expect(try await totals() == [1, 1, 1, 0, 0, 0])
        try await database.run { session in
            _ = try session.write(R4.transaction(id: 2, date: "2025-11-06", amount: "5", account: 2))
        }
        #expect(try await totals() == [2, 2, 2, 0, 0, 0])
    }
}

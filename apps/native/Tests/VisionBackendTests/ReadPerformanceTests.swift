import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The reads that Swift works out itself, instead of SQL window functions and grouped sums, give
/// the answers of the SQL they replaced.
@Suite struct ReadPerformanceTests {
    typealias R4 = AstraReport4BackendTests

    private static func database(_ seed: [String], today: String = "2026-01-15") throws -> BackendDatabase {
        let file = try ParityTests.migratedDatabase(seed: seed)
        let now = Int64(PriceHistory.noon(today))
        return BackendDatabase(
            path: file.path, time: ParityTests.recorderTime, wall: { SQLTimestamps.Instant(ms: now) })
    }

    // MARK: Running balances

    /// One ledger row; the bank's own balance and order are optional.
    private static func row(
        _ id: Int, _ date: String, _ amount: String, stamp: String? = nil, sequence: Int? = nil,
        currency: String = "EUR", account: Int = 1, active: Bool = true
    ) -> String {
        "INSERT INTO transactions (id, date, amount, balance, bank_sequence, currency, recipient_id, account_id,"
            + " is_active, created_at, updated_at) VALUES (\(id), '\(date)', vision_numeric('\(amount)', 18, 4),"
            + " \(stamp.map { "vision_numeric('\($0)', 18, 4)" } ?? "NULL"),"
            + " \(sequence.map { "'\($0)'" } ?? "NULL"), '\(currency)', 1, \(account), \(active ? 1 : 0),"
            + " \(R4.stamp), \(R4.stamp))"
    }

    /// Stamped and unstamped rows, two on one day in the bank's order, an inactive one, a second
    /// currency, and an account whose rows all lie before the range.
    private static let ledger = [
        R4.recipients, R4.account(1), R4.account(2),
        row(1, "2026-01-01", "10"), row(2, "2026-01-02", "5", stamp: "100"), row(3, "2026-01-03", "-1.5"),
        row(4, "2026-01-05", "7", sequence: 2), row(5, "2026-01-05", "3", stamp: "50", sequence: 1),
        row(6, "2026-01-06", "1000", active: false), row(7, "2026-01-08", "-20"),
        row(8, "2026-01-04", "9", currency: "USD"), row(9, "2025-06-01", "42", account: 2),
    ]

    @Test func dailyBalancesHoldUntilTheNextChange() async throws {
        let database = try Self.database(Self.ledger)
        try await database.run { (session: BackendSession) throws in
            func changes(from: String, through: String) throws -> [String] {
                try LedgerBalances.daily(session, accounts: [AccountID(1): nil, AccountID(2): nil], from: from, through: through)
                    .map { daily in
                        "\(daily.partition.account?.rawValue ?? 0) \(daily.partition.currency): "
                            + daily.changes.map { "\($0.day) \($0.balance)" }.joined(separator: ", ")
                    }
            }
            #expect(
                try changes(from: "2026-01-02", through: "2026-01-31") == [
                    "1 EUR: 2026-01-02 100.0000, 2026-01-03 98.5000, 2026-01-05 57.0000, 2026-01-08 37.0000",
                    "1 USD: 2026-01-04 9.0000", "2 EUR: 2026-01-02 42.0000",
                ])
            // The stamped fifth ends the walk; the first day carries what came before it.
            #expect(
                try changes(from: "2026-01-06", through: "2026-01-07") == [
                    "1 EUR: 2026-01-06 57.0000", "1 USD: 2026-01-06 9.0000", "2 EUR: 2026-01-06 42.0000",
                ])
            #expect(
                try changes(from: "2025-01-01", through: "2025-12-31")
                    == ["1 EUR: ", "1 USD: ", "2 EUR: 2025-06-01 42.0000"])
            #expect(try changes(from: "2026-02-01", through: "2026-01-01").isEmpty)
        }
    }

    /// The bank's balance sets the running one, its order decides within a day, and a filter takes
    /// its rows out of the sums.
    @Test func everyRowShowsTheBalanceAfterIt() async throws {
        let database = try Self.database(Self.ledger)
        try await database.run { (session: BackendSession) throws in
            func balances(_ change: (inout TransactionsArea.ListQuery) -> Void) throws -> [Int: String] {
                var query = TransactionsArea.ListQuery()
                query.includeBalance = true
                change(&query)
                let rows = try TransactionsArea.page(session, query)
                return Dictionary(uniqueKeysWithValues: rows.map { ($0.id.rawValue, $0.runningBalance ?? "none") })
            }
            let all = [
                1: "10.0000", 2: "100.0000", 3: "98.5000", 5: "50.0000", 4: "57.0000", 7: "37.0000", 8: "9.0000",
                9: "42.0000",
            ]
            #expect(try balances { _ in } == all)
            // A page knows the rows it does not show.
            #expect(try balances { $0.limit = IntegralDouble(value: 2) } == [7: "37.0000", 4: "57.0000"])
            #expect(try balances { $0.limit = IntegralDouble(value: 1); $0.offset = IntegralDouble(value: 3) } == [8: "9.0000"])
            #expect(
                try balances { $0.sortBy = "amount"; $0.sortDir = "asc"; $0.limit = IntegralDouble(value: 2) }
                    == [7: "37.0000", 3: "98.5000"])
            #expect(try balances { $0.filters.transactionType = "expense" } == [3: "-1.5000", 7: "-21.5000"])
            #expect(try balances { $0.filters.startDate = "2026-01-06" } == [7: "-20.0000"])
        }
    }

    // MARK: Exchange-rate history

    @Test func ratesAreReadAgainAfterAWriteAndAfterARollback() async throws {
        let stamp = R4.stamp
        @Sendable func rate(_ day: String, _ value: String) -> String {
            "INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, updated_at)"
                + " VALUES ('USD', vision_numeric('\(value)', 20, 10), '\(day)', 0, \(stamp))"
        }
        let database = try Self.database([rate("2026-01-01", "0.8")])
        try await database.run { session in
            func rates() throws -> [Double] {
                try PricesArea.historicalRateIndex(session, currencies: ["USD", "CHF"])["USD"]?.map(\.rate) ?? []
            }
            #expect(try rates() == [0.8])
            #expect(try rates() == [0.8])
            _ = try session.rows(rate("2026-01-02", "0.9"))
            #expect(try rates() == [0.8, 0.9])
            struct Undone: Error {}
            #expect(throws: Undone.self) {
                try session.transaction {
                    _ = try session.rows(rate("2026-01-03", "0.7"))
                    let during = try rates()
                    #expect(during == [0.8, 0.9, 0.7])
                    throw Undone()
                }
            }
            #expect(try rates() == [0.8, 0.9], "the rate that was rolled back is not kept")
            _ = try session.rows("DELETE FROM exchange_rates")
            #expect(try rates().isEmpty)
        }
    }

    @Test func aWalkAnswersAsTheSearchDoes() {
        let rates: HistoricalRates.DayRates = [("2026-01-02", 0.9), ("2026-01-05", 0.8), ("2026-01-06", 0.7)]
        for latest in [nil, 1.5] {
            var walk = RateWalk(rates, latest: latest)
            for day in 1...9 {
                let text = "2026-01-0\(day)"
                #expect(walk.rate(on: text) == PricesArea.findRate(["USD": rates], "USD", text) ?? latest)
            }
        }
    }

    // MARK: Brokerage fees

    /// A fee the import committed counts once: as brokerage cash, unless a portfolio transaction
    /// with the same source record already carries a fee.
    @Test func anImportedFeeCountsUnlessATradeCarriesIt() async throws {
        let stamp = R4.stamp
        let hashes = ["a", "b", "c"].map { String(repeating: $0, count: 64) }
        func fee(_ id: Int) -> [String] {
            let hash = hashes[id - 1]
            return [
                "INSERT INTO transactions (id, date, amount, currency, recipient_id, account_id, is_active, source_record_hash,"
                    + " dedup_fingerprint, dedup_fingerprint_version, created_at, updated_at) VALUES (\(id), '2025-03-0\(id)',"
                    + " vision_numeric('-\(id)', 18, 4), 'EUR', 1, 1, 1, '\(hash)', '\(hash)', 1, \(stamp), \(stamp))",
                "INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status, route, type, tx_date, amount,"
                    + " currency, committed_txn_id, source_record_hash, dedup_fingerprint, dedup_fingerprint_version) VALUES"
                    + " (\(id), 1, \(id), 'committed', 'cash', 'fee', '2025-03-0\(id)', vision_numeric('\(id)', 18, 4), 'EUR',"
                    + " \(id), '\(hash)', '\(hash)', 1)",
            ]
        }
        func trade(_ id: Int, type: String, fees: String, hash: String) -> String {
            "INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit, fees, currency,"
                + " account_id, source_record_hash, created_at, updated_at) VALUES (\(id), 1, '\(type)', '2025-03-01',"
                + " vision_numeric('10', 18, 4), vision_numeric('1', 18, 8), vision_numeric('10', 18, 6),"
                + " vision_numeric('\(fees)', 18, 4), 'EUR', 1, '\(hash)', \(stamp), \(stamp))"
        }
        let database = try Self.database(
            [
                R4.recipients, R4.account(1, type: "brokerage"),
                "INSERT INTO investments (id, name, symbol, asset_class, currency, is_active, price_provider, created_at,"
                    + " updated_at) VALUES (1, 'Fund', 'F', 'etf', 'EUR', 1, 'manual', \(stamp), \(stamp))",
                "INSERT INTO portfolio_import_batches (id, adapter_name, status, account_id, is_brokerage)"
                    + " VALUES (1, 'custom', 'complete', 1, 1)",
            ] + (1...3).flatMap(fee) + [
                trade(1, type: "buy", fees: "2", hash: hashes[1]), trade(2, type: "buy", fees: "0", hash: hashes[2]),
            ])
        try await database.run { session in
            let fees = try PortfolioSummaryResponse.brokerageCashFees(
                session, target: "EUR", throughDate: "2026-01-15", investmentGain: 0)
            // 1 + 3: the second fee is the first trade's own.
            #expect(fees["total"].flatMap(PortfolioSummaryResponse.numberOf) == 4)
        }
    }

    // MARK: Statistics

    /// An alias counts as its primary, income and transfers stay out, and a day's rows of one
    /// currency are one amount.
    @Test func spendingIsAddedUpByRecipientDayAndCurrency() async throws {
        let stamp = R4.stamp
        let database = try Self.database([
            R4.recipients, R4.account(1),
            "INSERT INTO recipients (id, name, normalized_name, is_active, primary_recipient_id, created_at, updated_at)"
                + " VALUES (3, 'Alias', 'ALIAS', 1, 2, \(stamp), \(stamp))",
            Self.row(1, "2026-01-02", "-1.10"), Self.row(2, "2026-01-02", "-2.20"), Self.row(3, "2026-01-02", "5"),
            Self.row(4, "2026-01-02", "-3", currency: "USD"), Self.row(5, "2025-12-31", "-4"),
            Self.row(6, "2026-01-03", "-6", active: false), Self.row(7, "2026-01-03", "-7"), Self.row(8, "2026-01-04", "-8"),
            "UPDATE transactions SET recipient_id = 3 WHERE id = 7", "UPDATE transactions SET is_transfer = 1 WHERE id = 8",
        ])
        try await database.run { session in
            let rows = try AggregationsArea.dailyRecipientSpending(session, filter: "")
            #expect(
                rows.map { "\($0.entityId) \($0.label) \($0.date) \($0.currency) \($0.amount) x\($0.count)" } == [
                    "1 Seeded 2025-12-31 EUR 4.0 x1", "1 Seeded 2026-01-02 EUR 3.3 x2", "1 Seeded 2026-01-02 USD 3.0 x1",
                    "2 Friend 2026-01-03 EUR 7.0 x1",
                ])
            let years = AggregationsArea.periodRuns(rows, periodLength: 4)
            #expect(years.map { "\($0.entityId) \($0.period) \($0.rows.count)" } == ["1 2025 1", "1 2026 2", "2 2026 1"])
            #expect(AggregationsArea.periodRuns(rows, periodLength: 0).map(\.rows.count) == [3, 1])
            #expect(AggregationsArea.periodRuns([], periodLength: 7).isEmpty)
        }
    }

    // MARK: Snapshots

    /// A second run writes nothing, so cached answers stay; a new price rewrites only its days,
    /// and rows outside the range go.
    @Test func onlyTheChangedSnapshotDaysAreWritten() async throws {
        let stamp = R4.stamp
        let database = try Self.database([
            R4.account(1, type: "brokerage"),
            "INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, is_active, price_provider,"
                + " created_at, updated_at) VALUES (1, 'Fund', 'F', 'etf', 'EUR', vision_numeric('12', 18, 6), 1, 'manual',"
                + " \(stamp), \(stamp))",
            R4.trade(id: 1, type: "buy", date: "2025-12-01", amount: "100", units: "10", price: "10"),
        ])
        func stored() async throws -> [String] {
            try await database.run { session in
                try session.rows("SELECT * FROM portfolio_performance_snapshots ORDER BY snapshot_date").map { row in
                    "\(try row.text("snapshot_date")) \(try row.text("value")) \(try row.text("invested"))"
                }
            }
        }
        func writes(_ body: () async throws -> Void) async throws -> Int64 {
            let before = try await database.run { $0.connection.totalChanges }
            try await body()
            return try await database.run { $0.connection.totalChanges } - before
        }
        let compute = { _ = try await SnapshotBuilder.computeAndStoreSnapshots(database: database) }
        let written = try await writes(compute)
        let first = try await stored()
        #expect(written == Int64(first.count) && first.count >= 46)
        #expect(first.last == "2026-01-15 120.000000 100.000000")
        #expect(try await writes(compute) == 0)

        try await database.run { session in
            _ = try session.rows("UPDATE investments SET current_price = vision_numeric('13', 18, 6)")
            _ = try session.rows(
                "INSERT INTO portfolio_performance_snapshots (snapshot_date, currency) VALUES ('2020-01-01', 'EUR'),"
                    + " ('2020-01-01', 'USD')")
        }
        #expect(try await writes(compute) == 2, "today's row changes and the row before the first day goes")
        let second = try await stored()
        #expect(second.count == first.count + 1)
        #expect(second.first?.hasPrefix("2020-01-01") == true)
        #expect(second.last == "2026-01-15 130.000000 100.000000")
        #expect(second.dropFirst().dropLast() == first.dropLast())
    }

    // MARK: Writes by table

    @Test func writesAreCountedByTable() async throws {
        let database = try Self.database([R4.recipients])
        try await database.run { (session: BackendSession) throws in
            func writes(_ sql: String) throws -> [Int] {
                let tables = ["recipients", "tags"]
                let before = tables.map(session.connection.writes(to:))
                _ = try session.rows(sql)
                return zip(tables, before).map { session.connection.writes(to: $0) - $1 }
            }
            #expect(try writes("UPDATE recipients SET name = 'Other' WHERE id = 1") == [1, 0])
            #expect(try writes("SELECT * FROM recipients") == [0, 0])
            #expect(try writes("UPDATE recipients SET name = 'Other' WHERE id = -1") == [0, 0])
            #expect(try writes("DELETE FROM recipients") == [1, 0], "a whole table emptied counts too")
        }
    }

    // MARK: Wire objects

    /// The contract's order and the replace, remove and lookup rules hold on both sides of the size
    /// where keys get an index.
    @Test(arguments: [3, 12, 13, 40])
    func aWireObjectKeepsItsRulesAtAnySize(count: Int) {
        var object = WireObject((0..<count).map { ("key\($0)", .int($0)) })
        #expect(object.count == count && object.keys == (0..<count).map { "key\($0)" })
        object["key1"] = .string("new")
        #expect(object["key1"] == .string("new") && object.keys[1] == "key1" && object.count == count)
        object["10"] = .null
        object["9"] = .bool(true)
        #expect(Array(object.keys.prefix(3)) == ["9", "10", "key0"])
        #expect(object.has("10") && object["10"] == .null && object["missing"] == nil && !object.has("missing"))
        object["key0"] = nil
        object["absent"] = nil
        #expect(object.count == count + 1 && object["key0"] == nil && object["key2"] == .int(2))
        object["key0"] = .int(0)
        #expect(object.keys.last == "key0")

        var other = object
        #expect(other == object)
        other["key2"] = .int(3)
        #expect(other != object)
        #expect(WireObject([("a", .null), ("b", .null)]) != WireObject([("b", .null), ("a", .null)]))
        #expect(object.envelopeValue.objectValue?.count == count + 2)
        #expect(object.envelopeValue["key2"] == .int(2) && object.envelopeValue["10"] == .null)
    }

    // MARK: Numbers and days

    @Test func plainDecimalTextReadsAsItsDouble() {
        for text in [
            "0", "-0", "0.0000", "12", "-12.5", "0.1", "123456789012345", "1234567890123456", "0.123456789012345",
            "99999999999999.9999", "-0.000001", "00012.50", "9007199254740993", "3.",
        ] {
            #expect(NumberText.fromString(text).bitPattern == Double(text)?.bitPattern ?? .max, "\(text)")
            if let exact = try? ExactDecimal.parse(text) {
                #expect(NumberText.fromDecimal(exact) == Double(text), "\(text)")
            }
        }
        for text in ["-", ".", "1.2.3", "--1", "1-1", "12a", "+-1"] { #expect(NumberText.fromString(text).isNaN, "\(text)") }
        #expect(NumberText.fromString("") == 0 && NumberText.fromString(" 1.5\n") == 1.5 && NumberText.fromString("0x10") == 16)
    }

    @Test func onlyRealDaysAreDays() throws {
        for text in ["2024-02-29", "2000-02-29", "1970-01-01", "0000-01-01", "9999-12-31"] {
            #expect(CalendarDays.isDay(text), "\(text)")
            #expect(try CalendarDays.isoPrefix(dayNumber: CalendarDays.epochDay(text)) == text)
        }
        for text in [
            "2023-02-29", "1900-02-29", "2024-13-01", "2024-00-10", "2024-04-31", "2024-01-00", "2024-1-01", "2024-01-011",
            "2024/01/01", "20240101", "", "2024-01-0a", "+024-01-01", "٢٠٢٤-٠١-٠١",
        ] {
            #expect(!CalendarDays.isDay(text), "\(text)")
            #expect(throws: CalendarDaysError.self) { try CalendarDays.epochDay(text) }
        }
        #expect(try CalendarDays.parts("2024-99-99") == (2024, 99, 99))
        #expect(try CalendarDays.epochDay("1970-01-02") == 1 && CalendarDays.epochDay("1969-12-31") == -1)
    }
}

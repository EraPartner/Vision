import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Reviewed portfolio imports with asset withdrawals and yield corrections (bug sweep, area A07):
/// account 1 is Kinesis, account 2 the wallet its metal is withdrawn to, holding 1 is worth 10 a unit.
@Suite struct BugSweepPortfolioImportTests {
    typealias Seed = BugSweepSnapshotsTests

    /// A 64-digit source identity.
    static func identity(_ number: Int) -> String {
        let digits = String(number)
        return String(repeating: "0", count: 64 - digits.count) + digits
    }

    /// A Kinesis export waiting for review.
    static func batch(_ id: Int) -> String {
        "INSERT INTO portfolio_import_batches (id, adapter_name, status, account_id, is_brokerage, custom_config) VALUES"
            + " (\(id), 'kinesis_transaction_history', 'awaiting_review', 1, 1, vision_jsonb('{\"format\":"
            + "\"kinesis_transaction_history\",\"transfer_destination_account_id\":2,\"yield_basis_policy\":\"zero\"}'))"
    }

    /// One matched row of an export: a trade, a withdrawal to the wallet or a yield correction.
    /// `source` is the line of the file, so the same line in a later file has the same number.
    static func row(
        _ id: Int, batch: Int, source: Int, _ type: String?, _ date: String, units: String, price: String? = nil,
        amount: String = "0", route: String = "portfolio", transfer: String? = nil, adjustment: String? = nil
    ) -> String {
        func text(_ value: String?) -> String { value.map { "'\($0)'" } ?? "NULL" }
        return "INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status, tx_date, type, type_raw,"
            + " symbol_raw, units, price_per_unit, amount, fees, taxes, currency, resolved_investment_id, route,"
            + " source_transaction_id, source_record_hash, dedup_fingerprint, dedup_fingerprint_version,"
            + " dedup_occurrence, asset_transfer_details, asset_adjustment_details) VALUES (\(id), \(batch), \(id),"
            + " 'matched', '\(date)', \(text(type)), 'raw', 'KAU', vision_numeric('\(units)', 18, 8),"
            + " \(price.map { "vision_numeric('\($0)', 18, 6)" } ?? "NULL"),"
            + " vision_numeric('\(amount)', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 1,"
            + " '\(route)', 'KINESIS-\(source)', '\(identity(source))', '\(identity(source))', 1, 1,"
            + " \(text(transfer)), \(text(adjustment)))"
    }

    static func buy(_ id: Int, batch: Int, source: Int, _ date: String, units: String, amount: String) -> String {
        row(id, batch: batch, source: source, "buy", date, units: units, price: "9", amount: amount)
    }

    static func withdrawal(_ id: Int, batch: Int, source: Int, _ date: String, units: String) -> String {
        row(
            id, batch: batch, source: source, nil, date, units: units, route: "asset_transfer",
            transfer: #"{"direction":"out","basisStatus":"carried","feeUnits":0}"#)
    }

    static func database(_ rows: [String]) throws -> BackendDatabase {
        try Seed.database([
            Seed.account(1, "Kinesis"), Seed.account(2, "Vault"), Seed.investment(1, "metals", price: "10"),
        ] + rows)
    }

    static func scope(_ batches: Int...) -> PortfolioImportReconciliationArea.Scope {
        (batchIds: batches, adoptPolicy: nil, batchPolicies: [], rowChoices: [])
    }

    static func isReady(_ session: BackendSession, _ batch: Int) throws -> Bool {
        try PortfolioImportReconciliationArea.preview(session, scope(batch)).data.objectValue?["ready"] == .bool(true)
    }

    /// What the holding is worth at 10 a unit.
    static func value(_ session: BackendSession) throws -> Double {
        try #require(try PortfolioSummaryResponse.build(session).summaries.first).currentValue
    }

    static func count(_ session: BackendSession, _ table: String) throws -> Int64? {
        try session.row("SELECT count(*) AS n FROM \(table)")?.int64("n")
    }

    // MARK: - Importing after a withdrawal (A07-1)

    /// The export of the next month holds a new purchase and, as Kinesis exports the whole period,
    /// also the withdrawal and the purchase of the month before.
    @Test func aLaterExportImportsAfterAWithdrawal() async throws {
        let database = try Self.database([
            Self.batch(1), Self.buy(1, batch: 1, source: 1, "2025-10-02", units: "10", amount: "90"),
            Self.withdrawal(2, batch: 1, source: 2, "2025-10-20", units: "4"),
            Self.batch(2), Self.buy(3, batch: 2, source: 3, "2025-11-05", units: "1", amount: "9"),
            Self.batch(3), Self.buy(4, batch: 3, source: 1, "2025-10-02", units: "10", amount: "90"),
            Self.withdrawal(5, batch: 3, source: 2, "2025-10-20", units: "4"),
            Self.buy(6, batch: 3, source: 4, "2025-12-05", units: "2", amount: "18"),
        ])
        try await database.run { session throws in
            #expect(try PortfolioImportCommitArea.commitReviewedPortfolioImports(session, Self.scope(1)).imported == 2)
            #expect(try Self.value(session) == 100)
            #expect(try Self.isReady(session, 2))
            #expect(try PortfolioImportCommitArea.commitReviewedPortfolioImports(session, Self.scope(2)).imported == 1)
            #expect(try Self.value(session) == 110)
            #expect(try Self.isReady(session, 3))
            let overlap = try PortfolioImportCommitArea.commitReviewedPortfolioImports(session, Self.scope(3))
            #expect(overlap.imported == 1 && overlap.duplicates == 2)
            #expect(try Self.value(session) == 130)
        }
    }

    // MARK: - A yield correction (A07-2)

    /// A distribution adjustment takes back part of a yield that was received for nothing, in the
    /// same file or in a later one, and the holding can be imported again afterwards.
    @Test func aYieldCorrectionIsImported() async throws {
        let yield = #"{"kind":"yield_acquisition","basisPolicy":"zero"}"#
        let reversal = #"{"kind":"yield_reversal","basisPolicy":"zero_yield_only"}"#
        let database = try Self.database([
            Self.batch(1), Self.buy(1, batch: 1, source: 1, "2025-10-02", units: "10", amount: "90"),
            Self.row(2, batch: 1, source: 2, "gift", "2025-10-05", units: "0.5", price: "0", adjustment: yield),
            Self.row(3, batch: 1, source: 3, nil, "2025-10-20", units: "0.1", route: "asset_adjustment", adjustment: reversal),
            Self.batch(2),
            Self.row(4, batch: 2, source: 4, nil, "2025-11-20", units: "0.2", route: "asset_adjustment", adjustment: reversal),
            Self.batch(3),
            Self.row(5, batch: 3, source: 5, nil, "2025-12-20", units: "0.3", route: "asset_adjustment", adjustment: reversal),
        ])
        try await database.run { session throws in
            #expect(try Self.isReady(session, 1))
            #expect(try PortfolioImportCommitArea.commitReviewedPortfolioImports(session, Self.scope(1)).imported == 3)
            #expect(try Self.count(session, "portfolio_asset_adjustments") == 1)
            #expect(abs(try Self.value(session) - 104) < 0.001)
            #expect(try Self.isReady(session, 2))
            #expect(try PortfolioImportCommitArea.commitReviewedPortfolioImports(session, Self.scope(2)).imported == 1)
            #expect(abs(try Self.value(session) - 102) < 0.001)
            // Only 0.2 of the yield is left: a purchase is never taken back.
            #expect(try !Self.isReady(session, 3))
        }
    }

    // MARK: - Undoing an import with a withdrawal (A07-3)

    /// A sale at the wallet needs the withdrawal: neither the import that brought it nor the one
    /// that bought the units can be undone, and nothing changes. Without the sale both can.
    @Test func undoingAWithdrawalKeepsALaterSaleCovered() async throws {
        let sale = "INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, currency, account_id)"
            + " VALUES (900, 1, 'sell', '2025-12-01', vision_numeric('40', 18, 4), vision_numeric('4', 18, 8), 'EUR', 2)"
        for together in [true, false] {
            let database = try Self.database([
                Self.batch(1), Self.buy(1, batch: 1, source: 1, "2025-10-02", units: "10", amount: "90"),
                Self.batch(2), Self.withdrawal(2, batch: together ? 1 : 2, source: 2, "2025-10-20", units: "10"),
            ])
            try await database.run { session throws in
                _ = try PortfolioImportCommitArea.commitReviewedPortfolioImports(session, Self.scope(1))
                if !together {
                    _ = try PortfolioImportCommitArea.commitReviewedPortfolioImports(session, Self.scope(2))
                }
                let withdrawal = together ? 1 : 2
                _ = try session.rows(sale)
                #expect(AstraReportBackendTests.status {
                    _ = try PortfolioImportBatchesArea.rollback(session, withdrawal)
                } == 409)
                #expect(try Self.value(session) == 60)
                #expect(try Self.count(session, "portfolio_asset_transfers") == 1)
                _ = try session.rows("DELETE FROM portfolio_transactions WHERE id = 900")
                #expect(try PortfolioImportBatchesArea.rollback(session, withdrawal) == (together ? 2 : 1))
                #expect(try Self.count(session, "portfolio_asset_transfers") == 0)
                #expect(try Self.count(session, "portfolio_transactions") == (together ? 0 : 1))
            }
        }
    }

    // MARK: - A withdrawal on the day of the purchase (A07-4)

    /// Metal that is bought and withdrawn on one day can be imported also when the ledger already
    /// has many trades: the withdrawal comes after the purchase of its own file.
    @Test func metalBoughtAndWithdrawnOnOneDayIsImported() async throws {
        let database = try Self.database([
            Seed.investment(2), Seed.trade(300, on: 2, "buy", "2025-01-02", "10", units: "1"),
            "UPDATE vision_sequences SET last_value = 300 WHERE name = 'portfolio_transactions_id_seq'",
            Self.batch(1), Self.buy(1, batch: 1, source: 1, "2025-10-02", units: "10", amount: "90"),
            Self.withdrawal(2, batch: 1, source: 2, "2025-10-02", units: "10"),
        ])
        try await database.run { session throws in
            #expect(try Self.isReady(session, 1))
            #expect(try PortfolioImportCommitArea.commitReviewedPortfolioImports(session, Self.scope(1)).imported == 2)
            let accounts = try PortfolioSummaryResponse.build(session).json["accountTotals"]?.arrayValue ?? []
            let vault = accounts.first { $0.objectValue?["account_id"] == .int(2) }?.objectValue
            #expect(vault?["currentValue"].flatMap(PortfolioSummaryResponse.numberOf) == 100)
        }
    }

    // MARK: - The rate of a foreign trade (A07-5)

    /// A trade in dollars from a file without a rate column gets the rate of its day, as a trade
    /// that is typed by hand does, so a later change in the rate table does not move its cost.
    @Test func aForeignTradeKeepsTheRateOfItsDay() async throws {
        let database = try Self.ownFileDatabase([Seed.rate("USD", "2025-10-02", "0.9")])
        try await database.run { session throws in
            let file = "Date,Type,Symbol,Quantity,Price,Currency\n2025-10-02,Buy,AAPL,10,200,USD\n"
            #expect(try Self.importFile(session, file).imported == 1)
            func invested() throws -> Double {
                try #require(try PortfolioSummaryResponse.build(session).summaries.first).totalInvested
            }
            #expect(try invested() == 1800)
            _ = try session.rows("UPDATE exchange_rates SET rate_to_eur = vision_numeric('0.5', 20, 10)")
            #expect(try invested() == 1800)
        }
    }

    // MARK: - Broker cash that is one leg of a transfer (A07-6)

    /// A deposit in a broker file pairs with the bank payment as soon as it is imported, so it is
    /// neither income nor spending; undoing the import makes the bank payment spending again.
    @Test func aBrokerDepositPairsWithTheBankPayment() async throws {
        let live = try BugSweepPlannedTests.Live(
            today: "2026-01-10",
            [
                Seed.account(2, "Broker"),
                "INSERT INTO transactions (id, date, amount, currency, recipient_id, account_id, is_active, created_at,"
                    + " updated_at) VALUES (900, '2026-01-02', vision_numeric('-1000', 18, 4), 'EUR', 1, 1, 1,"
                    + " \(Seed.stamp), \(Seed.stamp))",
                "INSERT INTO portfolio_import_batches (id, adapter_name, status, account_id, is_brokerage, custom_config)"
                    + " VALUES (1, 'portfolio_generic', 'awaiting_review', 2, 1, vision_jsonb('{}'))",
                "INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status, tx_date, type_raw, amount,"
                    + " currency, route) VALUES (1, 1, 0, 'matched', '2026-01-02', 'Deposit',"
                    + " vision_numeric('1000', 18, 4), 'EUR', 'cash')",
            ])
        let transfers = "SELECT group_concat(is_transfer) AS v FROM (SELECT is_transfer FROM transactions ORDER BY id)"
        #expect(try await live.send(.post, "/api/portfolio/import/batches/1/commit", "{}").0 == 200)
        #expect(try await live.text(transfers) == "1,1")
        #expect(try await live.send(.delete, "/api/portfolio/import/batches/1").0 == 200)
        #expect(try await live.text(transfers) == "0")
    }

    // MARK: - Old imports (A07-8)

    /// The clean-up at start-up keeps a broker import whose rows are in the ledger: the broker's
    /// cash fees are read from it. An import that was undone still goes after 30 days.
    @Test func brokerFeesStayAfterThirtyDays() async throws {
        let database = try Self.database([
            Self.batch(1),
            Self.row(1, batch: 1, source: 1, "buy", "2025-10-02", units: "10", price: "9", amount: "90"),
            Self.batch(2),
            Self.row(2, batch: 2, source: 2, "buy", "2025-10-03", units: "1", price: "9", amount: "9"),
            "INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status, tx_date, type, type_raw, amount,"
                + " currency, route, source_record_hash, dedup_fingerprint, dedup_fingerprint_version, dedup_occurrence)"
                + " VALUES (3, 1, 3, 'matched', '2025-10-04', 'fee', 'Fee', vision_numeric('45', 18, 4), 'EUR', 'cash',"
                + " '\(Self.identity(3))', '\(Self.identity(3))', 1, 1)",
        ])
        @Sendable func fees(_ session: BackendSession) throws -> Double? {
            let total = try PortfolioSummaryResponse.build(session).json["brokerageCashFees"]?.objectValue?["total"]
            return total.flatMap(PortfolioSummaryResponse.numberOf)
        }
        try await database.run { session throws in
            _ = try PortfolioImportCommitArea.commitReviewedPortfolioImport(session, 1, nil)
            _ = try PortfolioImportCommitArea.commitReviewedPortfolioImport(session, 2, nil)
            _ = try PortfolioImportBatchesArea.rollback(session, 2)
            #expect(try fees(session) == 45)
            _ = try session.rows("UPDATE portfolio_import_batches SET started_at = '2025-11-01T09:00:00.000000Z'")
            ImportBatchPruning.prune(session)
            #expect(try fees(session) == 45)
            #expect(try session.rows("SELECT id FROM portfolio_import_batches").map { try $0.int64("id") } == [1])
        }
    }

    // MARK: - A file with an own column mapping (A07-7, A08-1, A08-2)

    static let columns = ["date", "type", "symbol", "units", "price", "currency"]

    /// Imports a file with the own mapping of the import screen: Date, Type, Symbol, Quantity,
    /// Price and Currency, less the ones in `without`.
    static func importFile(
        _ session: BackendSession, _ text: String, account: Int? = nil, without: Set<String> = []
    ) throws -> PortfolioImportUploadsArea.PipelineResult {
        var fields = [("date_format", "%Y-%m-%d"), ("default_asset_class", "stock"), ("default_type", "buy")]
        for (field, column) in zip(columns, ["Date", "Type", "Symbol", "Quantity", "Price", "Currency"])
        where !without.contains(field) {
            fields.append(("\(field)_column", column))
        }
        if let account { fields += [("is_brokerage", "true"), ("account_id", String(account))] }
        let wire = PortfolioImportUploadsArea.fields(fields)
        let built = try PortfolioImportUploadsArea.buildConfig(wire)
        let brokerage = try PortfolioImportUploadsArea.guards(session, wire, built)
        return try PortfolioImportUploadsArea.runPipeline(
            session, file: .init(originalName: "trades.csv", mimetype: "text/csv", bytes: Array(text.utf8)),
            built: built, isBrokerage: brokerage.isBrokerage, accountId: brokerage.accountId)
    }

    static func ownFileDatabase(_ seed: [String] = []) throws -> BackendDatabase {
        try Seed.database([
            Seed.account(1, "Degiro"), Seed.account(2, "Bolero"), Seed.investment(1, price: "10"),
            "UPDATE investments SET symbol = 'AAPL' WHERE id = 1",
        ] + seed)
    }

    static let twoTrades = """
        Date,Type,Symbol,Quantity,Price,Currency
        2025-10-02,Buy,AAPL,10,9,EUR
        2025-10-03,Buy,AAPL,5,9,EUR

        """

    /// Trades that were imported without a broker and assigned to one afterwards are known when
    /// the next export of that broker holds them again; so are trades moved from another broker.
    @Test(arguments: [nil, 2]) func tradesAssignedToABrokerAreNotBookedTwice(from: Int?) async throws {
        let next = Self.twoTrades + "2025-11-03,Buy,AAPL,1,9,EUR\n"
        let database = try Self.ownFileDatabase()
        try await database.run { session throws in
            let first = try Self.importFile(session, Self.twoTrades, account: from)
            if first.requiresReview {
                _ = try PortfolioImportCommitArea.commitReviewedPortfolioImport(session, first.batchId, nil)
            }
            #expect(try Self.value(session) == 150)
            let ids = try session.rows("SELECT id FROM portfolio_transactions").map { Int(try $0.int64("id")) }
            _ = try PortfolioTransactionsArea.retag(
                session, .init(
                    transactionIds: ids, fromAccountId: from, toAccountId: 1,
                    idempotencyKey: "00000000-0000-4000-8000-000000000001"))
            let second = try Self.importFile(session, next, account: 1)
            let result = try PortfolioImportCommitArea.commitReviewedPortfolioImport(session, second.batchId, nil)
            #expect(result.imported == 1 && result.duplicates == 2)
            #expect(try Self.value(session) == 160)
        }
    }

    /// An import that is booked on another broker than it was staged for recognises the trades
    /// that broker already has, and the broker's next export recognises its trades.
    @Test func anImportMovedToAnotherBrokerInTheReviewIsKnownThere() async throws {
        let database = try Self.ownFileDatabase()
        try await database.run { session throws in
            let earlier = try Self.importFile(
                session, Self.twoTrades.replacingOccurrences(of: "2025-10-02,Buy,AAPL,10,9,EUR\n", with: ""), account: 1)
            _ = try PortfolioImportCommitArea.commitReviewedPortfolioImport(session, earlier.batchId, nil)
            let staged = try Self.importFile(session, Self.twoTrades, account: 2)
            let moved = try PortfolioImportCommitArea.commitReviewedPortfolioImport(session, staged.batchId, 1)
            #expect(moved.imported == 1 && moved.duplicates == 1)
            let again = try Self.importFile(session, Self.twoTrades, account: 1)
            let result = try PortfolioImportCommitArea.commitReviewedPortfolioImport(session, again.batchId, nil)
            #expect(result.imported == 0 && result.duplicates == 2)
            #expect(try Self.value(session) == 150)
        }
    }

    /// Spaces around the column names of the file do not lose a column: a sale stays a sale and
    /// its currency stays dollars.
    @Test func spacesAroundTheColumnNamesLoseNoColumn() async throws {
        let sale = """
            Date,Type ,Symbol, "Quantity",Price, Currency
            2025-10-20,Sell,AAPL, 4, 9.5,USD

            """
        let database = try Self.ownFileDatabase([
            Seed.trade(900, "buy", "2025-10-02", "90", units: "10"), Seed.rate("USD", "2025-10-20", "0.9"),
        ])
        try await database.run { session throws in
            let result = try Self.importFile(session, sale)
            #expect(result.imported == 1)
            #expect(try Self.value(session) == 60)
            let row = try #require(try session.row("SELECT type, currency FROM portfolio_transactions WHERE id <> 900"))
            #expect(try row.text("type") == "sell")
            #expect(try row.text("currency") == "USD")
        }
    }

    /// A mapped column that the file does not have, or has twice, stops the import and is named;
    /// a repeated name that is not mapped does not matter.
    @Test func aMappedColumnThatIsNotClearStopsTheImport() async throws {
        let renamed = Self.twoTrades.replacingOccurrences(of: "Type", with: "Transaction type")
        let twice = "Date,Type,Symbol,Quantity,Price,Currency,Fee,Currency\n2025-10-02,Buy,AAPL,10,9,USD,1.00,EUR\n"
        let database = try Self.ownFileDatabase()
        try await database.run { session throws in
            for (file, message) in [
                (renamed, "The file has no column \"Type\". Choose the column again."),
                (twice, "The file has more than one column \"Currency\". Rename one of them in the file."),
            ] {
                let failure = #expect(throws: BackendHTTPError.self) { try Self.importFile(session, file) }
                #expect(failure?.message == message)
            }
            #expect(try Self.count(session, "portfolio_transactions") == 0)
            #expect(try Self.importFile(session, twice, without: ["currency"]).imported == 1)
        }
    }

    /// A blank type is an error of that row when the file has a type column. Without a type
    /// column the default type of the setup counts.
    @Test func aBlankTypeIsNotAPurchase() async throws {
        let blank = Self.twoTrades.replacingOccurrences(of: "2025-10-03,Buy", with: "2025-10-03,")
        let database = try Self.ownFileDatabase()
        try await database.run { session throws in
            let result = try Self.importFile(session, blank)
            #expect(result.requiresReview)
            let row = try session.row("SELECT error_message FROM portfolio_import_staging_rows WHERE status = 'error'")
            #expect(try row?.text("error_message") == "missing transaction type")
            #expect(try Self.importFile(session, Self.twoTrades, without: ["type"]).imported == 2)
        }
    }
}

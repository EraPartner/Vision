import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Regression tests for the bank import findings of the December 2026 bug sweep (A03, A05), each
/// through the import service over a freshly migrated database.
@Suite struct BugSweepBankImportTests {
    typealias R4 = AstraReport4BackendTests
    typealias Live = AstraReport4BackendTests.Live

    static func service(_ live: Live) -> BackendImportsService {
        BackendImportsService(database: live.database, followUps: LedgerFollowUps(database: live.database))
    }

    /// A custom CSV of `date,payee,amount` rows.
    static func file(_ rows: [String]) -> ImportFile {
        ImportFile(
            name: "statement.csv", data: Data((["Date,Payee,Amount"] + rows).joined(separator: "\n").utf8),
            mimeType: "text/csv")
    }

    static let config: CSVParserConfig = {
        var config = CSVParserConfig()
        config.dateColumn = "Date"
        config.recipientColumn = "Payee"
        config.amountColumn = "Amount"
        return config
    }()

    /// One custom import into the account named `bank`.
    @discardableResult
    static func importRows(_ live: Live, _ rows: [String], bank: String = "Account 1") async throws -> ImportOutcome {
        try await service(live).importCustom(file: file(rows), bankName: bank, config: config)
    }

    static func plan(id: Int, date: String, amount: String, account: Int?, monthly: Bool = false) -> String {
        "INSERT INTO planned_transactions (id, planned_date, amount, currency, memo, recipient_id, account_id,"
            + " is_recurring, recurrence_pattern, is_executed, is_active, created_at, updated_at) VALUES"
            + " (\(id), '\(date)', vision_numeric('\(amount)', 18, 4), 'EUR', 'Rent', 1,"
            + " \(account.map(String.init) ?? "NULL"), \(monthly ? 1 : 0), \(monthly ? "'monthly'" : "NULL"),"
            + " 0, 1, \(R4.stamp), \(R4.stamp))"
    }

    // MARK: - Planned payments (A03-1, A05-1, A05-7)

    /// A plan assigned to account 1 is cleared by a payment from account 1, not by the same
    /// payment from account 2; a plan with no account is cleared from any.
    @Test(arguments: [(plan: Int?.some(1), bank: "Account 2", cleared: false), (1, "Account 1", true), (nil, "Account 2", true)])
    func anImportClearsOnlyPlansOfItsAccount(plan: Int?, bank: String, cleared: Bool) async throws {
        let live = try Live([
            R4.recipients, R4.account(1), R4.account(2),
            Self.plan(id: 1, date: "2026-01-01", amount: "-800", account: plan, monthly: true),
        ])
        try await Self.importRows(live, ["2026-01-02,Seeded,-800.00"], bank: bank)
        #expect(try await live.count("SELECT count(*) AS n FROM transactions") == 1)
        #expect(try await live.count("SELECT count(*) AS n FROM planned_transaction_executions") == (cleared ? 1 : 0))
        #expect(
            try await live.text("SELECT planned_date AS v FROM planned_transactions")
                == (cleared ? "2026-02-01" : "2026-01-01"))
    }

    /// The execution itself refuses an automatic link across accounts; a manual link stays free.
    @Test func onlyAManualLinkCrossesAccounts() async throws {
        let live = try Live([
            R4.recipients, R4.account(1), R4.account(2),
            R4.transaction(id: 1, date: "2026-01-02", amount: "-800", account: 2),
            Self.plan(id: 1, date: "2026-01-01", amount: "-800", account: 1),
        ])
        let body = PlannedArea.ExecuteBody(
            executedTransactionId: TransactionID(rawValue: 1), executionDate: "2026-01-02")
        await #expect(throws: BackendHTTPError.conflict("Planned match changed; review the current occurrence")) {
            try await live.database.run { session throws in
                _ = try PlannedArea.executeRow(
                    session, id: PlannedTransactionID(rawValue: 1), body: body, expectedOccurrence: "2026-01-01")
            }
        }
        try await live.database.run { session throws in
            _ = try PlannedArea.execute(session, id: PlannedTransactionID(rawValue: 1), body: body)
        }
        #expect(try await live.count("SELECT count(*) AS n FROM planned_transaction_executions") == 1)
    }

    /// One statement of three months clears the three due dates it pays.
    @Test func aQuarterClearsThreeDueDates() async throws {
        let live = try Live([
            R4.recipients, R4.account(1),
            Self.plan(id: 1, date: "2026-10-01", amount: "-900", account: 1, monthly: true),
        ])
        try await Self.importRows(
            live, ["2026-12-01,Seeded,-900.00", "2026-11-02,Seeded,-900.00", "2026-10-01,Seeded,-900.00"])
        #expect(try await live.count("SELECT count(*) AS n FROM planned_transaction_executions") == 3)
        #expect(try await live.text("SELECT planned_date AS v FROM planned_transactions") == "2027-01-01")
    }

    // MARK: - Rollback and discard (A03-6, A03-7, A03-8)

    /// The batch of an import that waits for review.
    static func parked(_ outcome: ImportOutcome) throws -> ImportBatchID {
        guard case .reviewRequired(let batch) = outcome else {
            Issue.record("the import did not wait for review: \(outcome)")
            throw CancellationError()
        }
        return ImportBatchID(rawValue: String(batch.rawValue))
    }

    /// A payee the import created stays when a split on another transaction owes it money, and so
    /// does the split; a payee nothing else uses goes.
    @Test func aRollbackKeepsAPayeeThatASplitUses() async throws {
        let live = try Live([
            R4.recipients, R4.account(1),
            R4.transaction(id: 900, date: "2026-01-03", amount: "-80"),
        ])
        let service = Self.service(live)
        let batch = try Self.parked(
            try await Self.importRows(live, ["2026-01-05,Jan Peeters,-12.00", "2026-01-06,Corner Shop,-3.00"]))
        _ = try await service.commitImportBatch(batchId: batch)
        try await live.database.run { session throws in
            _ = try session.rows(
                "INSERT INTO transaction_splits (transaction_id, recipient_id, amount)"
                    + " SELECT 900, id, vision_numeric('40', 18, 4) FROM recipients WHERE name = 'JAN PEETERS'")
        }
        #expect(try await service.rollbackImportBatch(id: batch) == 2)
        #expect(try await live.text("SELECT amount AS v FROM transaction_splits") == "40.0000")
        #expect(try await live.count("SELECT count(*) AS n FROM recipients WHERE name = 'JAN PEETERS'") == 1)
        #expect(try await live.count("SELECT count(*) AS n FROM recipients WHERE name = 'CORNER SHOP'") == 0)
    }

    /// Discarding one waiting import leaves the payees another waiting import resolved to, so
    /// that one still books every row; when it is discarded as well, they go.
    @Test(arguments: [true, false]) func aDiscardKeepsThePayeesOfAnotherWaitingImport(second: Bool) async throws {
        let live = try Live([R4.recipients, R4.account(1)])
        let service = Self.service(live)
        let first = try Self.parked(try await Self.importRows(live, ["2026-01-05,Jan Peeters,-12.00"]))
        let other = try Self.parked(
            try await Self.importRows(live, ["2026-02-05,Jan Peeters,-13.00", "2026-02-06,Corner Shop,-3.00"]))
        try await service.discardImportBatch(batchId: first)
        if second {
            let result = try await service.commitImportBatch(batchId: other)
            #expect(result.imported == 2 && result.errors == 0)
        } else {
            try await service.discardImportBatch(batchId: other)
            #expect(try await live.count("SELECT count(*) AS n FROM recipients") == 2)
        }
    }

    /// Rolling back one half of a transfer puts the other half back into income and spending.
    @Test func aRollbackReleasesTheOtherHalfOfATransfer() async throws {
        let live = try Live([R4.recipients, R4.account(1), R4.account(2)])
        try await Self.importRows(live, ["2026-01-05,Seeded,-500.00"], bank: "Account 1")
        try await Self.importRows(live, ["2026-01-05,Seeded,500.00"], bank: "Account 2")
        #expect(try await live.count("SELECT count(*) AS n FROM transactions WHERE is_transfer = 1") == 2)
        let batch = try #require(
            try await live.text("SELECT CAST(import_batch_id AS TEXT) AS v FROM transactions WHERE account_id = 2"))
        #expect(try await Self.service(live).rollbackImportBatch(id: ImportBatchID(rawValue: batch)) == 1)
        #expect(
            try await live.count(
                "SELECT count(*) AS n FROM transactions WHERE is_transfer = 0 AND transfer_source IS NULL") == 1)
    }

    /// The files attached to the deleted transactions go with them.
    @Test func aRollbackRemovesTheAttachedFiles() async throws {
        let live = try Live([R4.recipients, R4.account(1)])
        try await Self.importRows(live, ["2026-01-05,Seeded,-12.00"])
        let root = URL(fileURLWithPath: try #require(await live.database.attachmentsDirectory))
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let file = root.appendingPathComponent("contract.pdf")
        try Data("x".utf8).write(to: file)
        let batch = try await live.database.run { session throws in
            _ = try session.rows(
                "INSERT INTO attachments (transaction_id, filename, stored_path, mime_type, size_bytes)"
                    + " SELECT id, 'contract.pdf', 'contract.pdf', 'application/pdf', 1 FROM transactions")
            return try session.row("SELECT import_batch_id AS n FROM transactions")?.int64("n") ?? 0
        }
        _ = try await Self.service(live).rollbackImportBatch(id: ImportBatchID(rawValue: String(batch)))
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    // MARK: - Merged payees (A03-9)

    /// A row named after a merged payee books on the payee it was merged into, with that payee's
    /// default category, also when the merge happens while the import waits for review; the same
    /// payment typed by hand is recognised.
    @Test func aMergedPayeesRowsBookOnItsPrimaryPayee() async throws {
        let live = try Live([
            R4.recipients, R4.account(1),
            "INSERT INTO categories (id, general, detail, name, path_name, updated_at) VALUES"
                + " (10, 'Shopping', 'Online', 'Online', 'Shopping:Online', \(R4.stamp))",
            "UPDATE recipients SET default_category_id = 10 WHERE id = 1",
            "UPDATE recipients SET primary_recipient_id = 1 WHERE id = 2",
            R4.transaction(id: 900, date: "2026-01-05", amount: "-25"),
        ])
        let outcome = try await Self.importRows(live, ["2026-01-05,Friend,-25.00", "2026-01-06,Friend,-30.00"])
        guard case .completed(let result) = outcome else {
            Issue.record("the import waited for review")
            return
        }
        #expect(result.imported == 1 && result.duplicates == 1)
        let batch = try Self.parked(try await Self.importRows(live, ["2026-01-07,Corner Shop,-3.00"]))
        try await live.database.run { session throws in
            _ = try session.rows("UPDATE recipients SET primary_recipient_id = 1 WHERE name = 'CORNER SHOP'")
        }
        let preview = try await Self.service(live).importPreview(batchId: batch)
        #expect(preview.groups.first?.recipientName == "Seeded")
        #expect(preview.groups.first?.currentCategoryId == CategoryID(rawValue: 10))
        _ = try await Self.service(live).commitImportBatch(batchId: batch)
        #expect(
            try await live.count(
                "SELECT count(*) AS n FROM transactions WHERE id <> 900 AND recipient_id = 1 AND category_id = 10") == 2)
    }

    // MARK: - Messages and cancel (A03-10, A03-11, A03-12)

    /// The parser's own refusal reaches the user, with its row and column and in the words of the
    /// form; an unreadable file says why.
    @Test func aRefusedFileSaysWhatIsWrong() async throws {
        let live = try Live([R4.recipients, R4.account(1)])
        await #expect(
            throws: DomainError.validation(
                "Ambiguous number at CSV data row 1, column \"Amount\"."
                    + " Choose Decimal point or Decimal comma as the number format.")
        ) {
            try await Self.importRows(live, ["2026-01-05,Seeded,\"1,250\""])
        }
        let broken = ImportFile(
            name: "vision.csv",
            data: Data("Date,Bank Account,Recipient,Memo,Amount,Currency\n2026-01-05,Account 1,\"Seeded,m,-1,EUR".utf8),
            mimeType: "text/csv")
        await #expect(
            throws: DomainError.validation("The file is not a readable CSV: it has a quotation mark that is never closed.")
        ) {
            _ = try await Self.service(live).importStream(file: broken, bankName: "Vision") { _ in }
        }
        #expect(
            try await live.text("SELECT error_summary AS v FROM import_batches ORDER BY id LIMIT 1")?
                .hasPrefix("Ambiguous number at CSV data row 1") == true)
    }

    /// A Vision export of `date,account,amount,currency` rows, all for the payee Seeded.
    static func visionFile(_ rows: [(date: String, account: String, amount: String, currency: String)]) -> ImportFile {
        let lines = rows.map { "\($0.date),\($0.account),Seeded,row,\($0.amount),\($0.currency)" }
        return ImportFile(
            name: "vision.csv",
            data: Data((["Date,Bank Account,Recipient,Memo,Amount,Currency"] + lines).joined(separator: "\n").utf8),
            mimeType: "text/csv")
    }

    /// A closed account is named as the reason, also when it only appears after the first
    /// thousand rows, and then nothing is booked.
    @Test func aClosedAccountStopsTheImportBeforeItBooks() async throws {
        let live = try Live([
            R4.recipients, R4.account(1), R4.account(2), "UPDATE accounts SET is_active = 0 WHERE id = 2",
        ])
        let rows = (0..<1001).map { (date: "2026-01-05", account: "Account 1", amount: "-1.\(100 + $0 % 900)", currency: "EUR") }
            + [(date: "2026-01-05", account: "Account 2", amount: "-2.00", currency: "EUR")]
        await #expect(throws: DomainError.conflict(ImportCommitArea.closedAccountMessage)) {
            _ = try await Self.service(live).importStream(file: Self.visionFile(rows), bankName: "Vision") { _ in }
        }
        #expect(try await live.count("SELECT count(*) AS n FROM transactions") == 0)
    }

    /// The bar moves on while the rows are booked, up to the end and with the count.
    @Test func bookingReportsItsProgress() async throws {
        let live = try Live([R4.recipients, R4.account(1)])
        let panels = Mutex<[ImportProgress]>([])
        _ = try await Self.service(live).importStream(
            file: Self.visionFile([("2026-01-05", "Account 1", "-1.00", "EUR")]), bankName: "Vision"
        ) { panel in panels.withLock { $0.append(panel) } }
        let booking = panels.withLock { $0.filter { $0.phase == .committing } }
        #expect(booking.map(\.percent) == [70, 100])
        #expect(booking.last?.imported == 1)
    }

    /// Cancel stops the import before it books: no transactions, no payees, a discarded batch.
    @Test func aCanceledImportBooksNothing() async throws {
        let live = try Live([R4.recipients, R4.account(1)])
        let run = Task {
            try await live.database.run { session throws in
                let upload = try ImportUploadsArea.uploadedFile(Self.visionFile([("2026-01-05", "Account 1", "-1.00", "EUR")]))
                return try ImportUploadsArea.runPipeline(
                    session, file: upload, adapterName: "Vision", customConfig: nil,
                    filename: upload.originalName, size: upload.size,
                    onProgress: { progress in
                        // The last report before the commit: the match phase's end.
                        guard progress.phase == "matching", progress.current == 1 else { return }
                        withUnsafeCurrentTask { $0?.cancel() }
                    }
                ).total
            }
        }
        await #expect(throws: CancellationError.self) { _ = try await run.value }
        #expect(try await live.count("SELECT count(*) AS n FROM transactions") == 0)
        #expect(try await live.text("SELECT status AS v FROM import_batches") == "aborted")
    }

    // MARK: - Currencies (A03-13)

    /// Rows without a currency are in their account's currency, in the review and in the ledger;
    /// the second import of the file finds them.
    @Test func rowsWithoutACurrencyTakeTheAccounts() async throws {
        let live = try Live([
            R4.recipients, R4.account(1), "UPDATE accounts SET name = 'My US Bank', currency = 'USD' WHERE id = 1",
        ])
        let rows = ["2026-01-05,Seeded,-100.00", "2026-01-06,Corner Shop,-3.00"]
        let batch = try Self.parked(try await Self.importRows(live, rows, bank: "My US Bank"))
        let preview = try await Self.service(live).importPreview(batchId: batch)
        #expect(preview.rows.map { $0.currencyCode.rawValue } == ["USD", "USD"])
        _ = try await Self.service(live).commitImportBatch(batchId: batch)
        #expect(try await live.count("SELECT count(*) AS n FROM transactions WHERE currency = 'USD' AND account_id = 1") == 2)
        let again = try await Self.importRows(live, rows, bank: "My US Bank")
        guard case .completed(let result) = again else {
            Issue.record("the second import waited for review")
            return
        }
        #expect(result.imported == 0 && result.duplicates == 2)
    }

    /// An account the import opens is kept in the currency its rows share, else in EUR.
    @Test func aNewAccountTakesItsRowsCurrency() async throws {
        let live = try Live([R4.recipients])
        let file = Self.visionFile([
            ("2026-01-05", "Riyadh", "-1.00", "SAR"), ("2026-01-06", "Riyadh", "-2.00", "SAR"),
            ("2026-01-05", "Mixed", "-1.00", "SAR"), ("2026-01-06", "Mixed", "-2.00", "USD"),
        ])
        _ = try await Self.service(live).importStream(file: file, bankName: "Vision") { _ in }
        #expect(try await live.text("SELECT currency AS v FROM accounts WHERE lower(name) = 'riyadh'") == "SAR")
        #expect(try await live.text("SELECT currency AS v FROM accounts WHERE lower(name) = 'mixed'") == "EUR")
    }

    // MARK: - Imports a crash cut off (A03-17)

    /// An import cut off while booking returns to review and can be finished; one cut off earlier
    /// is failed, for bank and portfolio imports.
    @Test func aCutOffImportIsSettledAtTheNextStart() async throws {
        let live = try Live([R4.recipients, R4.account(1)])
        let service = Self.service(live)
        let batch = try Self.parked(
            try await Self.importRows(live, ["2026-01-05,Seeded,-1.00", "2026-01-06,Corner Shop,-3.00"]))
        try await live.database.run { session throws in
            _ = try session.rows("UPDATE import_batches SET status = 'committing'")
            for statement in [
                "INSERT INTO import_batches (id, adapter_name, status) VALUES (90, 'kbc', 'matching')",
                "INSERT INTO portfolio_import_batches (id, adapter_name, status) VALUES (91, 'generic', 'staging'),"
                    + " (92, 'generic', 'committing'), (93, 'generic', 'committing')",
                "INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status) VALUES"
                    + " (1, 92, 0, 'committed'), (2, 92, 1, 'matched'), (3, 93, 0, 'committed'), (4, 93, 1, 'error')",
            ] { _ = try session.rows(statement) }
            InterruptedImports.settle(session)
        }
        let portfolio = try await live.database.run { session throws in
            try session.rows("SELECT status FROM portfolio_import_batches ORDER BY id").map { try $0.text("status") }
        }
        #expect(portfolio == ["failed", "awaiting_review", "complete_with_errors"])
        #expect(try await live.text("SELECT status AS v FROM import_batches WHERE id = 90") == "failed")
        #expect(try await service.importPreview(batchId: batch).rows.count == 2)
        #expect(try await service.commitImportBatch(batchId: batch).imported == 2)
    }
}

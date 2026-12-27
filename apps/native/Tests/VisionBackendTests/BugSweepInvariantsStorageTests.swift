import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// What the storage promises whatever goes wrong: a write that fails half-way leaves the database
/// as it was, an undone import leaves the database as before it, and a file that was imported
/// already adds nothing.
@Suite struct BugSweepInvariantsStorageTests {
    typealias Seed = BugSweepAccountsTests
    typealias Holdings = BugSweepSnapshotsTests
    typealias Broker = BugSweepPortfolioImportTests

    /// Computed from the other tables, by timers after a write.
    static let derived: Set<String> = [
        "agg_split_outstanding", "mv_category_totals", "mv_monthly_summary", "portfolio_performance_snapshots",
        "portfolio_broker_snapshots", "portfolio_snapshot_accounts", "provider_health", "provider_quota",
        "cashflow_forecast_mc", "cashflow_forecast_mc_rolling", "insight_digest_state", "vision_sequences", "vision_migrations", "write_fault",
    ]
    static let batches: Set<String> = [
        "import_batches", "import_staging_rows", "portfolio_import_batches", "portfolio_import_staging_rows",
    ]

    static func tables(_ session: BackendSession) throws -> [String] {
        try session.rows("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name")
            .map { try $0.text("name") }.filter { !derived.contains($0) }
    }

    /// Every stored row of every table, less the computed ones and `ignoring`.
    static func dump(
        _ session: BackendSession, ignoring: Set<String> = [], columns ignored: Set<String> = []
    ) throws -> [String: [String]] {
        var result: [String: [String]] = [:]
        for table in try tables(session) where !ignoring.contains(table) {
            let columns = try session.rows("SELECT name FROM pragma_table_info('\(table)')").map { try $0.text("name") }
                .filter { !ignored.contains($0) }
            let row = columns.map { "quote(\"\($0)\")" }.joined(separator: " || '|' || ")
            result[table] = try session.rows("SELECT \(row) AS v FROM \"\(table)\" ORDER BY 1").map { try $0.text("v") }
        }
        return result
    }

    static func difference(_ before: [String: [String]], _ after: [String: [String]]) -> String {
        before.keys.sorted().filter { before[$0] != after[$0] }.map { table in
            let old = Set(before[table] ?? []), new = Set(after[table] ?? [])
            return "\(table): -\(old.subtracting(new).sorted()) +\(new.subtracting(old).sorted())"
        }.joined(separator: "; ")
    }

    // MARK: - An error in the middle of a write

    /// One database, and a counter that makes the write after `left` more writes fail, and every
    /// one after it.
    struct Faults {
        let database: BackendDatabase

        init(_ database: BackendDatabase) async throws {
            self.database = database
            try await database.run { session in
                try session.write("CREATE TABLE write_fault (left INTEGER NOT NULL)")
                try session.write("INSERT INTO write_fault VALUES (-1)")
                for table in try BugSweepInvariantsStorageTests.tables(session) {
                    for event in ["INSERT", "UPDATE", "DELETE"] {
                        try session.write(
                            """
                            CREATE TRIGGER fault_\(event)_\(table) BEFORE \(event) ON "\(table)" BEGIN
                            SELECT RAISE(ABORT, 'injected write error') FROM write_fault WHERE left = 0;
                            UPDATE write_fault SET left = left - 1 WHERE left > 0; END
                            """)
                    }
                }
            }
        }

        /// Runs `operation` with an error at its first write, then at its second, and so on, until
        /// it goes through; from the eighth write on in bigger steps.
        func check(
            _ name: String, ignoring: Set<String> = [], _ operation: () async throws -> Void
        ) async throws {
            var left = 0
            while true {
                let allowed = left
                let before = try await database.run { session in
                    let rows = try BugSweepInvariantsStorageTests.dump(session, ignoring: ignoring)
                    try session.write("UPDATE write_fault SET left = \(allowed)")
                    return rows
                }
                var failure: (any Error)?
                do { try await operation() } catch { failure = error }
                let after = try await database.run { session in
                    try session.write("UPDATE write_fault SET left = -1")
                    return try BugSweepInvariantsStorageTests.dump(session, ignoring: ignoring)
                }
                if failure == nil {
                    #expect(before != after, "\(name) changed nothing with \(left) writes allowed")
                    return
                }
                let changed = BugSweepInvariantsStorageTests.difference(before, after)
                #expect(changed.isEmpty, "\(name) failed after \(left) writes and left \(changed)")
                left += max(1, left / 4)
                guard changed.isEmpty, left < 2000 else {
                    Issue.record("\(name) never went through: \(String(describing: failure))")
                    return
                }
            }
        }
    }

    static let ledger =
        [
            Seed.account(1), Seed.account(2), Seed.account(3, currency: "USD"), Seed.account(4, type: "brokerage"),
            Seed.account(5, type: "brokerage"), Seed.rate("USD", "2023-01-02", "0.9"), Seed.rate("USD", "2026-06-12", "0.92", latest: true),
            "INSERT INTO categories (id, general, detail, name, created_at, updated_at) VALUES"
                + " (910, 'Home', 'Rent', 'Rent', \(Seed.stamp), \(Seed.stamp)),"
                + " (920, 'Home', 'Repairs', 'Repairs', \(Seed.stamp), \(Seed.stamp)),"
                + " (930, 'Fun', 'Cinema', 'Cinema', \(Seed.stamp), \(Seed.stamp))",
            "INSERT INTO recipients (id, name, normalized_name, is_active, created_at, updated_at) VALUES"
                + " (3, 'Shop', 'SHOP', 1, \(Seed.stamp), \(Seed.stamp)), (4, 'Shop 2', 'SHOP 2', 1, \(Seed.stamp), \(Seed.stamp))",
            "INSERT INTO tags (slug) VALUES ('a'), ('b'), ('c'), ('trip'), ('bill')",
            Holdings.investment(1, price: "10"), Holdings.investment(2, currency: "USD", price: "20"),
            "UPDATE investments SET symbol = 'AAPL' WHERE id = 1",
            Holdings.trade(1, "buy", "2025-01-06", "100", units: "10", account: 4),
            Holdings.trade(2, "buy", "2025-02-06", "150", units: "10", account: 4),
            Holdings.trade(3, "sell", "2025-03-06", "80", units: "5", account: 4),
            Holdings.trade(4, on: 2, "buy", "2025-01-06", "100", units: "10", currency: "USD", account: 5),
            "UPDATE vision_sequences SET last_value = 300 WHERE name = 'portfolio_transactions_id_seq'",
        ]
        + (1...30).map { Seed.transaction($0, "2026-0\(1 + $0 % 5)-1\($0 % 9)", "-\($0).25", account: 1 + $0 % 2, category: 910 + 10 * ($0 % 2)) }

    static let bankFile = ["2026-05-02,Seeded,-10.00,one", "2026-05-03,Seeded,-20.00,two", "2026-05-04,Friend,30.00,three"]

    static func broker(_ fields: [String: PortfolioWriteValue]) -> PortfolioEditingPayload { PortfolioEditingPayload(fields) }

    /// Each write of the money pages, with an error at every one of its statements: it either goes
    /// through or leaves every table as it was.
    @Test func aFailedLedgerWriteLeavesNothingBehind() async throws {
        let database = try Seed.database(Self.ledger, today: "2026-06-15")
        let faults = try await Faults(database)
        let dependencies = InProcessBackend.AppDependencies(database: database, fetcher: ParityTests.StubFetcher(stubs: [:]))
        let transactions = BackendTransactionsService(dependencies: dependencies)
        let accounts = BackendAccountsService(dependencies: dependencies)
        let categories = BackendCategoriesService(dependencies: dependencies)
        let payees = BackendRecipientsService(dependencies: dependencies)
        let planned = BackendPlannedService(dependencies: dependencies)
        let splits = BackendSplitsService(database: database)
        let eur = try #require(CurrencyCode(rawValue: "EUR"))
        func ids(_ values: Int...) -> [TransactionID] { values.map(TransactionID.init(rawValue:)) }

        try await faults.check("create transaction") {
            _ = try await transactions.createTransaction(
                .init(
                    transactionDate: try #require(CalendarDay(year: 2026, month: 5, day: 7)), accountId: AccountID(rawValue: 1),
                    recipientId: RecipientID(rawValue: 1), memo: "x", amount: -12, tags: ["a", "b"]))
        }
        try await faults.check("edit transaction") {
            var patch = TransactionPatch()
            patch.amount = -99
            patch.tags = ["b", "c"]
            _ = try await transactions.updateTransaction(id: TransactionID(rawValue: 1), patch: patch)
        }
        try await faults.check("bulk tag") {
            _ = try await transactions.bulkTag(ids: ids(2, 3, 4), add: ["trip", "a"], remove: ["b"])
        }
        try await faults.check("bulk edit") {
            _ = try await transactions.bulkUpdate(.ids(ids(2, 3, 4)), fields: .init(categoryId: .some(CategoryID(rawValue: 930))))
        }
        try await faults.check("split") {
            try await splits.createSplits(
                transactionId: TransactionID(rawValue: 5),
                shares: [
                    .init(recipientId: RecipientID(rawValue: 2), amount: 2, note: nil),
                    .init(recipientId: RecipientID(rawValue: 3), amount: 1, note: "half"),
                ])
        }
        try await faults.check("split many") {
            _ = try await splits.bulkSplit(transactionIds: ids(6, 7, 8), recipientId: RecipientID(rawValue: 2), mode: .equal)
        }
        try await faults.check("repayment") { try await splits.recordPayment(splitId: SplitID(rawValue: 1), amount: 1) }
        try await faults.check("settle all") { _ = try await splits.settleAll(recipientId: RecipientID(rawValue: 2)) }
        try await faults.check("delete transactions") { _ = try await transactions.bulkDelete(.ids(ids(6, 9))) }
        try await faults.check("delete a split transaction") {
            _ = try await transactions.deleteTransaction(id: TransactionID(rawValue: 5))
        }
        try await faults.check("create planned payment") {
            _ = try await planned.createPlannedPayment(
                .init(
                    plannedDate: try #require(CalendarDay(year: 2026, month: 6, day: 20)), accountId: AccountID(rawValue: 1),
                    recipientId: RecipientID(rawValue: 3), amount: -50, categoryId: CategoryID(rawValue: 910), isRecurring: true,
                    recurrencePattern: "monthly", tags: ["bill"]))
        }
        let payment = try #require(try await planned.plannedPayments(includePaused: true).first)
        try await faults.check("execute planned payment") {
            _ = try await planned.executePlannedPayment(
                id: payment.id, transactionId: TransactionID(rawValue: 10), executionDate: "2026-06-15")
        }
        try await faults.check("payee rule") {
            try await payees.createMatchRule(
                recipientId: RecipientID(rawValue: 3),
                body: .init(pattern: "SHOP", kind: .literalPrefix, caseSensitive: false, priority: nil, notes: nil))
        }
        try await faults.check("merge payees") {
            _ = try await payees.mergePayees(primaryId: RecipientID(rawValue: 1), aliasIds: [RecipientID(rawValue: 3)])
        }
        try await faults.check("unmerge payee") { try await payees.unmergePayee(id: RecipientID(rawValue: 3)) }
        let fun = try await database.run { session in
            Int(try #require(try session.row("SELECT parent_id FROM categories WHERE id = 930")).int64("parent_id"))
        }
        try await faults.check("move category") {
            try await categories.updateCategoryNode(
                id: CategoryID(rawValue: 920), body: .init(name: "Upkeep", parentId: CategoryID(rawValue: fun), description: "d"))
        }
        try await faults.check("merge category") {
            try await categories.mergeCategoryNode(sourceId: CategoryID(rawValue: 920), targetId: CategoryID(rawValue: 910))
        }
        try await faults.check("opening balance") {
            _ = try await accounts.setOpeningBalance(id: AccountID(rawValue: 1), balance: 500, date: "2025-12-31", currency: eur)
        }
        try await faults.check("statement balance") {
            try await accounts.setStatementBalance(id: AccountID(rawValue: 1), currency: eur, balance: 321, date: "2026-06-14")
        }
        try await faults.check("reconcile") { try await accounts.reconcile(id: AccountID(rawValue: 1), mode: .adjustment, currency: eur, reading: nil) }
        try await faults.check("merge accounts") {
            _ = try await accounts.merge(targetId: AccountID(rawValue: 1), sourceIds: [AccountID(rawValue: 2)])
        }
        try await faults.check("close account") {
            try await accounts.closeAccount(id: AccountID(rawValue: 1), balanceHandling: .adjustment)
        }

        try await Self.checkBankImport(database)
        let imports = BackendImportsService(dependencies: dependencies)
        let batch = try await database.run { session in
            ImportBatchID(rawValue: String(try #require(try session.row("SELECT max(id) AS id FROM import_batches")).int64("id")))
        }
        try await faults.check("undo bank import") { _ = try await imports.rollbackImportBatch(id: batch) }
    }

    /// A bank import books in parts, so an error leaves what was booked, and the same file then
    /// adds the rest once. The undo of both imports leaves nothing.
    static func checkBankImport(_ database: BackendDatabase) async throws {
        let owned = batches.union(["accounts", "account_import_labels"])
        for allowed in stride(from: 0, through: 60, by: 3) {
            try await database.run { session in
                let before = try dump(session, ignoring: owned)
                let newest = try session.row("SELECT COALESCE(max(id), 0) AS id FROM import_batches")?.int64("id") ?? 0
                try session.write("UPDATE write_fault SET left = \(allowed)")
                let first = Result { try Seed.importBank(session, label: "BE68539007547034", rows: bankFile) }
                try session.write("UPDATE write_fault SET left = -1")
                if case .success(let result) = first { #expect(result.imported == 3, "\(allowed) writes") }
                // The next start settles an import that could not even note its failure.
                InterruptedImports.settle(session)
                let again = try Seed.importBank(session, label: "BE68539007547034", rows: bankFile)
                #expect(again.errors == 0 && !again.requiresReview)
                let booked = try dump(session, ignoring: owned)["transactions"]?.count ?? 0
                #expect(booked == (before["transactions"]?.count ?? 0) + 3, "\(allowed) writes")
                for row in try session.rows("SELECT id FROM import_batches WHERE id > ?", [.integer(newest)]) {
                    _ = try ImportBatchesArea.delete(session, id: Int(try row.int64("id")), root: nil)
                }
                let left = difference(before, try dump(session, ignoring: owned))
                #expect(left.isEmpty, "\(allowed) writes: \(left)")
            }
        }
        _ = try await database.run { session in try Seed.importBank(session, label: "BE68539007547034", rows: bankFile) }
    }

    @Test func aFailedPortfolioWriteLeavesNothingBehind() async throws {
        let database = try Seed.database(Self.ledger, today: "2026-06-15")
        let faults = try await Faults(database)
        let service = BackendPortfolioService(
            dependencies: InProcessBackend.AppDependencies(database: database, fetcher: ParityTests.StubFetcher(stubs: [:])))
        let first = InvestmentID(1)

        try await faults.check("create investment") {
            _ = try await service.portfolioCreateInvestment(
                Self.broker(["name": .string("New"), "asset_class": .string("stock"), "currency": .string("EUR")]),
                firstPurchase: nil)
        }
        try await faults.check("edit investment") {
            _ = try await service.portfolioUpdateInvestment(id: first, payload: Self.broker(["current_price": .number(12)]))
        }
        try await faults.check("create trade") {
            _ = try await service.portfolioCreateTransaction(
                investmentId: first,
                payload: Self.broker([
                    "type": .string("buy"), "date": .string("2025-04-01"), "amount": .number(70), "units": .number(5),
                    "currency": .string("EUR"), "account_id": .number(4),
                ]))
        }
        try await faults.check("edit trade") {
            _ = try await service.portfolioUpdateTransaction(
                id: PortfolioTransactionID(rawValue: 2), payload: Self.broker(["amount": .number(200), "units": .number(10)]))
        }
        try await faults.check("move trades") {
            _ = try await service.portfolioRetagLots(Self.broker([
                "transaction_ids": .array([.number(1), .number(2), .number(3)]), "from_account_id": .number(4),
                "to_account_id": .number(5), "idempotency_key": .string("00000000-0000-4000-8000-000000000001"),
            ]))
        }
        try await faults.check("delete trade") { try await service.portfolioDeleteTransaction(id: PortfolioTransactionID(rawValue: 3)) }
        try await faults.check("delete investment") { try await service.portfolioDeleteInvestment(id: InvestmentID(2)) }
        try await faults.check("broker import", ignoring: Self.batches) {
            try await database.run { session in
                let staged = try Broker.importFile(session, Broker.twoTrades, account: 4)
                let result = try PortfolioImportCommitArea.commitReviewedPortfolioImport(session, staged.batchId, nil)
                // A row that cannot be booked is counted, and the others are booked.
                guard result.imported == 2 else { throw BackendHTTPError.conflict("\(result)") }
            }
        }
        let batch = try await database.run { session in
            Int(try #require(try session.row("SELECT max(id) AS id FROM portfolio_import_batches")).int64("id"))
        }
        try await faults.check("undo broker import") {
            _ = try await database.run { session in try PortfolioImportBatchesArea.delete(session, batch) }
        }
    }

    /// The saved work of the other pages: analyses, dossiers, charts, parsers, settings.
    @Test func aFailedLibraryWriteLeavesNothingBehind() async throws {
        let database = try Seed.database(Self.ledger, today: "2026-06-15")
        let faults = try await Faults(database)
        let dependencies = InProcessBackend.AppDependencies(database: database, fetcher: ParityTests.StubFetcher(stubs: [:]))
        let analyses = BackendAnalysisService(dependencies: dependencies)
        let research = BackendResearchService(dependencies: dependencies)
        let statistics = BackendHomeService(dependencies: dependencies)
        let planned = BackendPlannedService(dependencies: dependencies)
        let transactions = BackendTransactionsService(dependencies: dependencies)

        func analysis(_ name: String) throws -> TaxValue {
            try BugSweepAnalysisLibraryTests.value(
                #"{"name":"\#(name)","workspace":"budgeting","refreshMode":"frozen","sourceReferences":[],"#
                    + #""parameters":{},"charts":[],"querySpec":{"mode":"visual","plan":{"datasetId":"transactions","#
                    + #""fields":["currency"],"groups":["currency"],"measures":["sum_amount"],"limit":50,"filters":[]}}}"#)
        }
        try await faults.check("save analysis") { _ = try await analyses.analysisSave(id: nil, input: try analysis("A")) }
        let saved = try #require(try await analyses.analysisSaved(workspace: nil).first).id
        try await faults.check("change analysis") { _ = try await analyses.analysisSave(id: saved, input: try analysis("B")) }
        // A run notes its state as it goes; one that was cut off is settled at the next start.
        _ = try await analyses.analysisRunSaved(id: saved)
        try await faults.check("restore analysis") {
            _ = try await analyses.analysisRestore(id: saved, version: 1, expectedVersion: 2)
        }
        try await faults.check("delete analysis") { try await analyses.analysisDeleteSaved(id: saved) }

        var content = ResearchDossierContent()
        content.title = "Apple"
        content.question = "Keep it?"
        let first = content
        try await faults.check("create dossier") { _ = try await research.createDossier(first) }
        let dossier = try #require(try await research.listDossiers(offset: 0).items.first).id
        content.conclusion = "Yes"
        let second = content
        try await faults.check("change dossier") {
            _ = try await research.updateDossier(id: dossier, content: second, expectedVersion: 1)
        }
        try await faults.check("restore dossier") {
            _ = try await research.restoreDossier(id: dossier, version: 1, expectedVersion: 2)
        }
        try await faults.check("delete dossier") { try await research.deleteDossier(id: dossier) }

        var chart = CustomChartDraft()
        chart.name = "Rent"
        chart.categoryIds = [CategoryID(rawValue: 910), CategoryID(rawValue: 920)]
        chart.recipientIds = [RecipientID(rawValue: 1)]
        let draft = chart
        try await faults.check("save chart") { _ = try await statistics.saveChart(id: nil, draft: draft) }
        let chartId = try #require(try await statistics.savedCharts().first).id
        chart.categoryIds = [CategoryID(rawValue: 930)]
        chart.recipientIds = [RecipientID(rawValue: 2), RecipientID(rawValue: 3)]
        let changed = chart
        try await faults.check("change chart") { _ = try await statistics.saveChart(id: chartId, draft: changed) }

        try await faults.check("plan a loan") {
            _ = try await planned.createPlannedPayment(
                .init(
                    plannedDate: try #require(CalendarDay(year: 2026, month: 7, day: 1)), accountId: AccountID(rawValue: 1),
                    recipientId: RecipientID(rawValue: 3), amount: -50, isRecurring: true, recurrencePattern: "monthly",
                    isLoan: true, loanType: .amortizing, loanPrincipal: 1000, loanAnnualInterestRate: 4, loanTermMonths: 24,
                    loanStartDate: CalendarDay(year: 2026, month: 6, day: 1), loanPaymentDay: 1, tags: ["bill", "a"]))
        }
        let loan = try #require(try await planned.plannedPayments(includePaused: true).first).id
        try await faults.check("change the loan") {
            var patch = PlannedPaymentPatch()
            patch.loanTermMonths = 12
            _ = try await planned.updatePlannedPayment(id: loan, patch: patch)
        }
        try await faults.check("delete the loan") { try await planned.deletePlannedPayment(id: loan) }

        try await faults.check("settings") {
            try await database.run { session in
                let body = WireValue(try BugSweepAnalysisLibraryTests.value(
                    #"{"settings":{"onboarding_complete":true,"includeTransfers":true},"#
                        + #""expected":{"onboarding_complete":{"exists":false},"includeTransfers":{"exists":false}}}"#))
                let (settings, expected) = try SettingsArea.bulkBody(body)
                try SettingsArea.replaceMany(session, settings, expected: expected)
            }
        }
        try await database.run { session in
            try session.write("UPDATE transactions SET amount = vision_numeric('2.25', 18, 4) WHERE id = 1")
        }
        try await faults.check("mark a transfer") {
            try await transactions.markTransfer(TransactionID(rawValue: 1), TransactionID(rawValue: 2))
        }
    }

    // MARK: - Import, undo, import again

    static let tradesFile = """
        Date,Type,Symbol,Quantity,Price,Currency
        2025-10-02,Buy,AAPL,10,9,EUR
        2025-10-02,Buy,AAPL,10,9,EUR
        2025-10-03,Sell,AAPL,5,9.5,EUR
        2025-10-06,Buy,AAPL,3,9,USD

        """

    /// A broker file and a bank file: undone they leave every table as before, a second import of
    /// the same file adds nothing, and after an undo the file imports in full again.
    @Test(arguments: [nil, 4]) func anUndoneImportLeavesNothing(account: Int?) async throws {
        let database = try Seed.database(Self.ledger, today: "2026-06-15")
        try await database.run { session in
            func importTrades() throws -> (batch: Int, imported: Int, duplicates: Int) {
                let staged = try Broker.importFile(session, Self.tradesFile, account: account)
                guard staged.requiresReview else { return (staged.batchId, staged.imported ?? 0, staged.duplicates ?? 0) }
                let result = try PortfolioImportCommitArea.commitReviewedPortfolioImport(session, staged.batchId, nil)
                return (staged.batchId, result.imported, result.duplicates)
            }
            let before = try Self.dump(session, ignoring: Self.batches)
            let first = try importTrades()
            #expect(first.imported == 4)
            let booked = try Self.dump(session, ignoring: Self.batches)
            #expect(before["portfolio_transactions"]?.count == 4 && booked["portfolio_transactions"]?.count == 8)
            let again = try importTrades()
            #expect(again.imported == 0 && again.duplicates == 4)
            var changed = Self.difference(booked, try Self.dump(session, ignoring: Self.batches))
            #expect(changed.isEmpty, "the same file again: \(changed)")
            _ = try PortfolioImportBatchesArea.delete(session, first.batch)
            changed = Self.difference(before, try Self.dump(session, ignoring: Self.batches))
            #expect(changed.isEmpty, "undone: \(changed)")
            #expect(try importTrades().imported == 4)

            // A bank file, whose own account is made with it.
            let owned = Self.batches.union(["accounts", "account_import_labels"])
            let ledger = try Self.dump(session, ignoring: owned)
            let bank = try Seed.importBank(session, label: "BE68539007547034", rows: Self.bankFile)
            #expect(bank.imported == 3)
            let after = try Self.dump(session, ignoring: Self.batches)
            let twice = try Seed.importBank(session, label: "BE68539007547034", rows: Self.bankFile)
            #expect(twice.imported == 0 && twice.duplicates == 3)
            changed = Self.difference(after, try Self.dump(session, ignoring: Self.batches))
            #expect(changed.isEmpty, "the same bank file again: \(changed)")
            _ = try ImportBatchesArea.delete(session, id: bank.batchId, root: nil)
            changed = Self.difference(ledger, try Self.dump(session, ignoring: owned))
            #expect(changed.isEmpty, "undone bank file: \(changed)")
        }
    }

    // MARK: - Settings from two screens

    /// The pages that keep their visible widgets in one setting, and two windows on one page: each
    /// loaded before the others saved, and every choice is kept. A setting that is written whole
    /// refuses the second save instead.
    @Test @MainActor func settingsFromTwoScreensAreNotLost() async throws {
        let database = try Seed.database([], today: "2026-06-15")
        let service = BackendPortfolioService(
            dependencies: InProcessBackend.AppDependencies(database: database, fetcher: ParityTests.StubFetcher(stubs: [:])))
        let portfolio = PortfolioWidgetsModel(service: service)
        let otherWindow = PortfolioWidgetsModel(service: service)
        let tax = PortfolioTaxWidgetsModel(service: service)
        await portfolio.load()
        await otherWindow.load()
        await tax.load()
        let hidden = try #require(PortfolioTaxWidgetsModel.definitions.first).id
        await portfolio.setVisible("news", false)
        await tax.setVisible(hidden, false)
        await otherWindow.setVisible("ticker", false)
        await portfolio.setVisible("exposure", false)
        #expect(portfolio.error == nil && otherWindow.error == nil && tax.error == nil)
        await otherWindow.load()
        await tax.load()
        for widget in ["news", "ticker", "exposure"] { #expect(!otherWindow.isVisible(widget), "\(widget)") }
        #expect(otherWindow.isVisible("breakdown") && !tax.isVisible(hidden))

        let settings = BackendSettingsService(database: database)
        let read = try await settings.readNativeSetting(.includeTransfers)
        _ = try await settings.saveNativeSetting(.includeTransfers, value: .bool(true), expected: read.expected)
        await #expect(throws: (any Error).self) {
            _ = try await settings.saveNativeSetting(.includeTransfers, value: .bool(false), expected: read.expected)
        }
        #expect(try await settings.readNativeSetting(.includeTransfers).value == .bool(true))
    }
}

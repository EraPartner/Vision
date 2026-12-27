import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Regression tests for the transactions part of the Swift bug sweep (A01-4 to A01-13), each
/// against a freshly migrated database.
@Suite struct BugSweepTransactionsTests {
    typealias Seed = BugSweepAccountsTests
    typealias Statistics = BugSweepStatisticsTests
    typealias Payees = BugSweepPayeesTests

    /// The ids of the first page, lowest first.
    static func found(_ database: BackendDatabase, _ query: TransactionListQuery) async throws -> [Int] {
        try await Payees.transactions(database).transactionPage(query, offset: 0).items.map(\.id.rawValue).sorted()
    }

    static func ids(_ values: [Int]) -> BulkSelector { .ids(values.map { TransactionID(rawValue: $0) }) }

    // MARK: - A01-8

    /// The app's text of a key.
    static func text(_ key: String, _ language: String) throws -> String {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("apps/native/Sources/VisionNativeUI/Resources/Strings/\(language).json")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
        return try #require(object?[key] as? String)
    }

    /// A bulk delete takes the open debt of a split along, and its question says so.
    @Test func aBulkDeleteNamesTheDebtsItRemoves() async throws {
        let database = try Seed.database(
            [Seed.account(1), Payees.payee(3, "ANNA"), Payees.transaction(1, "2026-06-01", "-120")], today: "2026-06-15")
        let splits = BackendSplitsService(database: database)
        try await splits.createSplits(
            transactionId: TransactionID(rawValue: 1), shares: [SplitShare(recipientId: RecipientID(rawValue: 3), amount: 60, note: nil)])
        #expect(try await splits.owedSummary(currency: .eur).items.map(\.totalOwed) == [60])
        _ = try await Payees.transactions(database).bulkDelete(Self.ids([1]))
        #expect(try await splits.owedSummary(currency: .eur).items.isEmpty)
        for form in ["one", "other"] {
            let key = "txPage.bulk.confirmDeleteBody.\(form)"
            #expect(try Self.text(key, "en").contains("attachments and splits are removed too, including what people still owe you"))
            #expect(try Self.text(key, "nl").contains("bijlagen en splitsingen verdwijnen, inclusief wat anderen je nog verschuldigd zijn"))
        }
    }

    // MARK: - A01-5 and A01-13

    /// "café" finds the stored CAFÉ, in the payee, the memo, the category and the account.
    @Test(arguments: ["café", "Café", "CAFÉ", "rené", "René ", "société", "épargne", "caf"])
    func aSearchFindsAccentedLetters(search: String) async throws {
        let database = try Seed.database(
            [
                Seed.account(1, name: "Épargne"), Statistics.category(80, "SOCIÉTÉ"), Payees.payee(9, "CAFÉ DU COIN"),
                Payees.transaction(1, "2026-06-01", "-20", payee: 9, category: 80),
                "UPDATE transactions SET memo = 'DÉJEUNER RENÉ'",
            ], today: "2026-06-15")
        #expect(try await Self.found(database, TransactionListQuery(search: search)) == [1])
        #expect(try await Self.found(database, TransactionListQuery(search: "cafe")).isEmpty)
    }

    /// The search takes the text as typed: a space after the word changes nothing, and `%`, `_`
    /// and a backslash stand for themselves, in the list, the bulk actions and the payees.
    @Test(arguments: [("heijn ", [1]), ("100%", [2]), ("REF_1", [3]), ("a\\b", [4]), (" x", [1, 2, 3, 4, 5])])
    func aSearchTakesTheTextAsTyped(search: String, rows: [Int]) async throws {
        var seed = [Seed.account(1), Payees.payee(9, "ALBERT HEIJN"), Payees.payee(10, "HEIJNEN")]
        for (index, memo) in ["", "100% COTTON", "REF_1", "A\\B", "1000 REF 1 AB"].enumerated() {
            seed.append(Payees.transaction(index + 1, "2026-06-01", "-5", payee: index == 0 ? 9 : 1))
            seed.append("UPDATE transactions SET memo = '\(memo)' WHERE id = \(index + 1)")
        }
        let database = try Seed.database(seed, today: "2026-06-15")
        // One letter is no search.
        #expect(try await Self.found(database, TransactionListQuery(search: search)) == rows)
        let filter = BulkFilterSelection(filters: TransactionFilters(), search: search, active: true)
        let file = try await Payees.transactions(database).bulkExport(.filter(filter, expectedCount: rows.count), format: .csv)
        #expect(file.exportedCount == rows.count)
        let payees = try await Payees.recipients(database).payeePage(
            PayeePageQuery(active: true, search: "HEIJN_"), offset: 0, limit: 10)
        #expect(payees.items.isEmpty)
    }

    // MARK: - A01-4

    /// Amount equals finds amounts with cents, in the list, the file and the bulk actions.
    @Test(arguments: ["49.99", "19.99", "0.07", "0.57", "1.15", "12.34", "10"])
    func amountEqualsFindsTheAmount(text: String) async throws {
        let amounts = ["-49.99", "19.99", "0.07", "-0.57", "1.15", "12.34", "10"]
        let database = try Seed.database(
            [Seed.account(1)] + amounts.enumerated().map { Payees.transaction($0 + 1, "2026-06-01", $1) }, today: "2026-06-15")
        let amount = try Statistics.decimal(text)
        var query = TransactionListQuery()
        query.filters.amountMin = amount
        query.filters.amountMax = amount
        let service = Payees.transactions(database)
        let row = try #require(amounts.firstIndex { $0.hasSuffix(text) }) + 1
        #expect(try await Self.found(database, query) == [row])
        let file = try await service.exportFilteredTransactions(.csv, query: TransactionExportQuery(filters: query.filters, search: ""))
        #expect(String(decoding: file, as: UTF8.self).split(separator: "\n").count == 2)
        let filter = BulkFilterSelection(filters: query.filters, search: "", active: true)
        #expect(try await service.bulkExport(.filter(filter, expectedCount: 1), format: .csv).exportedCount == 1)
    }

    // MARK: - A01-6

    /// Every row of a long list can be changed at once: 620 ticked rows, 5300 matching ones.
    @Test func aBulkActionTakesALongSelection() async throws {
        let rows = "WITH RECURSIVE n(value) AS (SELECT 1 UNION ALL SELECT value + 1 FROM n WHERE value < 5300)"
            + " INSERT INTO transactions (id, date, amount, currency, recipient_id, account_id, is_active, is_transfer,"
            + " created_at, updated_at) SELECT value, '2026-06-01', '-1.0000', 'EUR', 1, 1, 1, 0, \(Seed.stamp), \(Seed.stamp)"
            + " FROM n"
        let database = try Seed.database([Seed.account(1), Statistics.category(80, "FOOD"), rows], today: "2026-06-15")
        let service = Payees.transactions(database)
        let category = BulkUpdateFields(categoryId: .some(CategoryID(rawValue: 80)))
        #expect(try await service.bulkUpdate(Self.ids(Array(1...620)), fields: category).updated == 620)
        let all = BulkSelector.filter(
            BulkFilterSelection(filters: TransactionFilters(), search: "", active: true), expectedCount: 5300)
        #expect(try await service.bulkExport(all, format: .csv).exportedCount == 5300)
        let deleted = try await service.bulkDelete(all)
        #expect(deleted.deleted == 5300 && deleted.matched == 5300)
    }

    // MARK: - A01-11

    /// The file of the filter banner holds the rows of the list.
    @Test(arguments: [(false, false, [1, 2]), (true, false, [2]), (false, true, [1, 2, 3]), (true, true, [2])])
    func theExportHoldsTheRowsOfTheList(uncategorised: Bool, excluded: Bool, rows: [Int]) async throws {
        let database = try Seed.database(
            [
                Seed.account(1), Seed.account(2), Statistics.category(80, "FOOD"),
                Payees.transaction(1, "2026-06-01", "-1", category: 80), Payees.transaction(2, "2026-06-02", "-2"),
                Payees.transaction(3, "2026-06-03", "-3", active: false), Payees.transaction(4, "2026-06-04", "-4", account: 2),
            ], today: "2026-06-15")
        var filters = TransactionFilters()
        filters.accountId = AccountID(rawValue: 1)
        filters.uncategorised = uncategorised
        #expect(try await Self.found(database, TransactionListQuery(filters: filters, includeExcluded: excluded)) == rows)
        let file = try await Payees.transactions(database).exportFilteredTransactions(
            .csv, query: TransactionExportQuery(filters: filters, search: "", includeExcluded: excluded))
        let lines = String(decoding: file, as: UTF8.self).split(separator: "\n").dropFirst()
        #expect(lines.map { String($0.prefix(10)) } == rows.map { "2026-06-0\($0)" })
    }

    // MARK: - A01-10

    /// An opening balance is changed in Accounts, not through its row in the list: the edit is
    /// refused with the reason and the balance stays. Its other fields can be edited.
    @Test func anOpeningBalanceIsChangedInAccounts() async throws {
        let database = try Seed.database([Seed.account(1), Seed.account(2)], today: "2026-06-15")
        try await database.run { session in
            for account in [1, 2] {
                _ = try AccountsArea.openingBalance(
                    session, id: Seed.id(account), balance: 500, day: "2026-06-01", currency: "EUR")
            }
        }
        let row = try #require(try await Self.found(database, TransactionListQuery()).first)
        let refusal = DomainError.validation(
            "This is the account's opening balance. Change it in Accounts, with Set opening balance.")
        let changes: [@Sendable (inout TransactionPatch) -> Void] = [
            { $0.amount = 1500 }, { $0.accountId = .some(Seed.id(2)) }, { $0.currency = CurrencyCode(rawValue: "USD") },
        ]
        for change in changes {
            await #expect(throws: refusal) { try await Payees.edit(database, row, change) }
        }
        try await Payees.edit(database, row) {
            $0.amount = 0
            $0.accountId = .some(Seed.id(1))
            $0.memo = .some("Start")
            $0.transactionDate = "2026-06-02"
        }
        #expect(try await Payees.balance(database) == 500)
    }

    // MARK: - A01-12

    /// Everything stored of the transactions and their tags.
    static func stored(_ database: BackendDatabase) async throws -> [SQLRow] {
        try await database.run { session in
            try session.rows("SELECT * FROM transactions ORDER BY id")
                + session.rows("SELECT * FROM transaction_tags ORDER BY transaction_id, tag_id")
        }
    }

    /// Two bank rows of one day: 4900 is the bank's balance after both.
    static let bankDay = [
        Seed.account(1), Seed.account(2),
        Payees.transaction(1, "2026-12-01", "5000", balance: "5000", sequence: 1),
        Payees.transaction(2, "2026-12-10", "-40", balance: "4960", sequence: 2),
        Payees.transaction(3, "2026-12-10", "-60", balance: "4900", sequence: 3),
        Payees.transaction(4, "2026-12-11", "-7", active: false), Payees.transaction(5, "2026-12-11", "7", account: 2),
        "INSERT INTO tags (id, slug, is_active) VALUES (1, 'food', 1), (2, 'old', 0)",
        "INSERT INTO transaction_tags (transaction_id, tag_id) VALUES (2, 1), (2, 2)",
        "UPDATE transactions SET source_record_hash = '\(String(repeating: "a", count: 64))' WHERE id = 2",
    ]

    /// Undo of a sent delete puts the stored row back, so the account keeps the bank's balance.
    @Test(arguments: [1, 2, 3, 4])
    func undoOfADeletedBankRowKeepsTheBalance(id: Int) async throws {
        let database = try Seed.database(Self.bankDay, today: "2026-12-15")
        let before = try await Self.stored(database)
        #expect(try await Payees.balance(database) == 4900)
        let restore = try await Payees.transactions(database).deleteTransaction(id: TransactionID(rawValue: id))
        #expect(try await Self.stored(database) != before)
        try await restore()
        #expect(try await Payees.balance(database) == 4900)
        #expect(try await Self.stored(database) == before)
    }

    /// A deleted leg comes back linked to the other one, before and after the reconcile released
    /// that one. Its account closed in between, it stays away.
    @Test(arguments: [false, true])
    func undoLinksATransferAgain(reconciled: Bool) async throws {
        let transfer = "UPDATE transactions SET is_active = 1, is_transfer = 1, transfer_source = 'manual', transfer_peer_id = "
        let database = try Seed.database(
            Self.bankDay + [transfer + "5 WHERE id = 4", transfer + "4 WHERE id = 5"], today: "2026-12-15")
        let links = "SELECT id || ':' || is_transfer || ':' || transfer_source || ':' || transfer_peer_id AS v"
            + " FROM transactions WHERE id > 3 ORDER BY id"
        let service = Payees.transactions(database)
        let restore = try await service.deleteTransaction(id: TransactionID(rawValue: 4))
        if reconciled { try await database.run { session in _ = try TransferReconciliation.reconcile(session) } }
        try await restore()
        try await database.run { session in _ = try TransferReconciliation.reconcile(session) }
        #expect(try await Payees.texts(database, links) == ["4:1:manual:5", "5:1:manual:4"])
        let late = try await service.deleteTransaction(id: TransactionID(rawValue: 4))
        try await database.run { session in
            _ = try session.write("UPDATE accounts SET is_active = 0, closed_at = now() WHERE id = 1")
        }
        await #expect(throws: DomainError.validation("Reopen the account before changing its ledger balance")) {
            try await late()
        }
        #expect(try await Payees.texts(database, "SELECT CAST(id AS TEXT) AS v FROM transactions ORDER BY id") == ["1", "2", "3", "5"])
    }

    // MARK: - A01-9

    /// A photo from an iPhone and a TIFF scan are kept as attachments, whatever the case of the
    /// extension.
    @Test(arguments: [
        ("IMG_0412.HEIC", Data([0, 0, 0, 24]) + Data("ftypheic".utf8), "image/heic"),
        ("photo.heif", Data([0, 0, 0, 24]) + Data("ftypmif1".utf8), "image/heic"),
        ("scan.tif", Data([0x49, 0x49, 0x2a, 0, 8]), "image/tiff"), ("scan.tiff", Data([0x4d, 0x4d, 0, 0x2a, 0]), "image/tiff"),
    ])
    func aPhotoFromAnIPhoneIsKept(name: String, data: Data, type: String) async throws {
        typealias R4 = AstraReport4BackendTests
        let live = try R4.Live([R4.recipients, R4.account(1), R4.transaction(id: 900, date: "2026-01-05", amount: "-25")])
        let service = Payees.transactions(live.database)
        let id = TransactionID(rawValue: 900)
        let stored = try await service.uploadAttachment(
            transactionId: id, file: AttachmentUpload(name: name, contentType: type, data: data))
        #expect(try await service.attachments(transactionId: id).map(\.mimeType) == [type])
        #expect(try await service.downloadAttachment(id: stored.id) == data)
        await #expect(
            throws: DomainError.validation("File extension .png does not match content (\(type)).")
        ) {
            _ = try await service.uploadAttachment(
                transactionId: id, file: AttachmentUpload(name: "photo.png", contentType: "image/png", data: data))
        }
    }
}

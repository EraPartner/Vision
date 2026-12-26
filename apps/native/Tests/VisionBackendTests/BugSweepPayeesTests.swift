import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Regression tests for the payees, categories, recurring payments and transactions part of the
/// Swift bug sweep (A01 and A04 findings), each against a freshly migrated database.
@Suite struct BugSweepPayeesTests {
    typealias Seed = BugSweepAccountsTests
    typealias Statistics = BugSweepStatisticsTests

    static func payee(_ id: Int, _ name: String, category: Int? = nil) -> String {
        "INSERT INTO recipients (id, name, normalized_name, default_category_id, is_active, created_at, updated_at) VALUES"
            + " (\(id), '\(name)', '\(name)', \(category.map(String.init) ?? "NULL"), 1, \(Seed.stamp), \(Seed.stamp))"
    }

    static func transaction(
        _ id: Int, _ date: String, _ amount: String, payee: Int = 1, account: Int = 1, currency: String = "EUR",
        category: Int? = nil, balance: String? = nil, sequence: Int? = nil, active: Bool = true, transfer: Bool = false
    ) -> String {
        "INSERT INTO transactions (id, date, amount, currency, recipient_id, account_id, category_id, balance,"
            + " bank_sequence, is_active, is_transfer, created_at, updated_at) VALUES (\(id), '\(date)',"
            + " vision_numeric('\(amount)', 18, 4), '\(currency)', \(payee), \(account),"
            + " \(category.map(String.init) ?? "NULL"), \(balance.map { "vision_numeric('\($0)', 18, 4)" } ?? "NULL"),"
            + " \(sequence.map { "vision_numeric('\($0)', 18, 0)" } ?? "NULL"), \(active ? 1 : 0), \(transfer ? 1 : 0),"
            + " \(Seed.stamp), \(Seed.stamp))"
    }

    static func transactions(_ database: BackendDatabase) -> BackendTransactionsService {
        let views = MaterializedViewRefresher(database: database)
        return BackendTransactionsService(
            database: database, followUps: LedgerFollowUps(database: database, views: views), views: views)
    }

    static func recipients(_ database: BackendDatabase) -> BackendRecipientsService {
        BackendRecipientsService(database: database, views: MaterializedViewRefresher(database: database))
    }

    static func texts(_ database: BackendDatabase, _ sql: String) async throws -> [String?] {
        try await database.run { session in try Seed.texts(session, sql) }
    }

    // MARK: - A04-1

    /// A payee someone still owes money through is not deleted, and neither is the debt; an unused
    /// payee goes.
    @Test func deletingAPayeeKeepsWhatIsOwed() async throws {
        let database = try Seed.database(
            [
                Seed.account(1), Self.payee(3, "JAN"), Self.payee(4, "UNUSED"), Self.transaction(1, "2026-06-01", "-80"),
                "INSERT INTO transaction_splits (id, transaction_id, recipient_id, amount) VALUES"
                    + " (1, 1, 3, vision_numeric('40', 18, 4))",
            ], today: "2026-06-15")
        let service = Self.recipients(database)
        await #expect(
            throws: DomainError.conflict(
                "This payee has shared expenses, so it cannot be deleted. Merge it into another payee, or delete its splits first.")
        ) { try await service.deletePayee(id: RecipientID(rawValue: 3)) }
        #expect(try await Self.texts(database, "SELECT amount AS v FROM transaction_splits") == ["40.0000"])
        // A payee with transactions says why too, instead of an internal error.
        await #expect(
            throws: DomainError.conflict(
                "This payee is still used by transactions, planned payments or bank accounts, so it cannot be deleted. Reassign those or merge the payee first.")
        ) { try await service.deletePayee(id: RecipientID(rawValue: 1)) }
        try await service.deletePayee(id: RecipientID(rawValue: 4))
        #expect(try await Self.texts(database, "SELECT name AS v FROM recipients ORDER BY id") == ["Seeded", "Friend", "JAN"])
    }

    // MARK: - A01-1

    /// Checking: 5000 after the salary, 4960 after the baker, 4900 after the shop. Savings: 300.
    static let imported = [
        Seed.account(1), Seed.account(2),
        transaction(1, "2026-12-01", "2000", balance: "5000", sequence: 1),
        transaction(2, "2026-12-10", "-40", balance: "4960", sequence: 2),
        transaction(3, "2026-12-20", "-60", balance: "4900", sequence: 3),
        transaction(4, "2026-12-05", "100", account: 2, balance: "300", sequence: 1),
    ]

    static func edit(_ database: BackendDatabase, _ id: Int, _ change: (inout TransactionPatch) -> Void) async throws {
        var patch = TransactionPatch()
        change(&patch)
        _ = try await transactions(database).updateTransaction(id: TransactionID(rawValue: id), patch: patch)
    }

    static func balance(_ database: BackendDatabase, _ account: Int = 1, _ currency: String = "EUR") async throws -> Double? {
        try await database.run { session in try Seed.balance(session, account, currency) }
    }

    @Test func movingAnImportedRowToItsAccountMovesItsAmount() async throws {
        let database = try Seed.database(Self.imported, today: "2026-12-23")
        try await Self.edit(database, 3) { $0.accountId = .some(AccountID(rawValue: 2)) }
        #expect(try await Self.balance(database, 1) == 4960)
        #expect(try await Self.balance(database, 2) == 240)
        try await Self.edit(database, 3) { $0.accountId = .some(AccountID(rawValue: 1)) }
        #expect(try await Self.balance(database, 1) == 4900)
        #expect(try await Self.balance(database, 2) == 300)
    }

    /// The account's balance stays 4900 whichever row changes day, and moving it back restores the
    /// bank balances.
    @Test(arguments: [
        (row: 3, day: "2026-12-09", back: "2026-12-20"), (row: 2, day: "2026-12-22", back: "2026-12-10"),
        (row: 1, day: "2026-12-21", back: "2026-12-01"), (row: 3, day: "2026-11-30", back: "2026-12-20"),
        (row: 3, day: "2026-12-21", back: "2026-12-20"),
    ])
    func anImportedRowOnAnotherDayKeepsTheBalance(row: Int, day: String, back: String) async throws {
        let database = try Seed.database(Self.imported, today: "2026-12-23")
        let stored = "SELECT balance AS v FROM transactions ORDER BY id"
        let before = try await Self.texts(database, stored)
        try await Self.edit(database, row) { $0.transactionDate = day }
        #expect(try await Self.balance(database) == 4900)
        try await Self.edit(database, row) { $0.transactionDate = back }
        #expect(try await Self.balance(database) == 4900)
        #expect(try await Self.texts(database, stored) == before)
    }

    /// The only bank balance of an account is not lost when its row changes day, past rows typed by hand.
    @Test(arguments: ["2026-12-02", "2026-12-12"])
    func theOnlyBankBalanceStays(day: String) async throws {
        let database = try Seed.database(
            [
                Seed.account(1), Self.transaction(1, "2026-12-05", "-10"),
                Self.transaction(2, "2026-12-08", "2000", balance: "5000"), Self.transaction(3, "2026-12-10", "-25"),
            ], today: "2026-12-23")
        #expect(try await Self.balance(database) == 4975)
        try await Self.edit(database, 2) { $0.transactionDate = day }
        #expect(try await Self.balance(database) == 4975)
    }

    @Test func aCorrectedCurrencyKeepsOnlyTheAmount() async throws {
        let database = try Seed.database(Self.imported, today: "2026-12-23")
        let dollar = try #require(CurrencyCode(rawValue: "USD"))
        try await Self.edit(database, 3) { $0.currency = dollar }
        #expect(try await Self.balance(database, 1, "USD") == -60)
        #expect(try await Self.balance(database) == 4960)
    }

    // MARK: - A04-2

    /// The category each transaction counts in, by id: its own, else its payee's default.
    static func categories(_ database: BackendDatabase) async throws -> [String?] {
        let page = try await transactions(database).transactionPage(TransactionListQuery(), offset: 0)
        return page.items.sorted { $0.id.rawValue < $1.id.rawValue }.map(\.categoryName)
    }

    static func merge(_ database: BackendDatabase, _ aliases: [Int], into primary: Int) async throws {
        _ = try await recipients(database).mergePayees(
            primaryId: RecipientID(rawValue: primary), aliasIds: aliases.map { RecipientID(rawValue: $0) })
    }

    /// Merging a payee changes no category, whether or not the kept payee has a default of its own.
    @Test(arguments: [nil, 71])
    func aMergeKeepsTheCategories(primary: Int?) async throws {
        let database = try Seed.database(
            [
                Seed.account(1), Statistics.category(70, "GROCERIES"), Statistics.category(71, "SHOPPING"),
                Self.payee(10, "DELHAIZE", category: primary), Self.payee(11, "DELHAIZE LEUVEN", category: 70),
                Self.transaction(1, "2026-06-01", "-20", payee: 11), Self.transaction(2, "2026-06-02", "-30", payee: 11, category: 71),
                Self.transaction(3, "2026-06-03", "-40", payee: 10, category: 71),
                "INSERT INTO planned_transactions (id, planned_date, amount, currency, recipient_id) VALUES"
                    + " (1, '2026-07-01', vision_numeric('-5', 18, 4), 'EUR', 11)",
            ], today: "2026-06-15")
        let before = try await Self.categories(database)
        #expect(before == ["GROCERIES", "SHOPPING", "SHOPPING"])
        try await Self.merge(database, [11], into: 10)
        #expect(try await Self.categories(database) == before)
        #expect(
            try await Self.texts(
                database,
                "SELECT CAST(COALESCE(p.category_id, r.default_category_id) AS TEXT) AS v FROM planned_transactions p"
                    + " JOIN recipients r ON r.id = p.recipient_id") == ["70"])
    }

    /// A default the kept payee takes over would give its own waiting rows a category (A04-15).
    @Test(arguments: [true, false])
    func aMergeGivesTheKeptPayeesRowsNoCategory(planned: Bool) async throws {
        let waiting =
            planned
            ? "INSERT INTO planned_transactions (id, planned_date, amount, currency, recipient_id) VALUES"
                + " (1, '2026-07-01', vision_numeric('-5', 18, 4), 'EUR', 10)"
            : Self.transaction(2, "2026-06-02", "-30", payee: 10)
        let database = try Seed.database(
            [
                Seed.account(1), Statistics.category(70, "BOOKS"), Self.payee(10, "AMAZON"),
                Self.payee(11, "AMAZON BOOKS", category: 70), Self.transaction(1, "2026-06-01", "-20", payee: 11), waiting,
            ], today: "2026-06-15")
        let before = try await Self.categories(database)
        #expect(before == (planned ? ["BOOKS"] : ["BOOKS", nil]))
        try await Self.merge(database, [11], into: 10)
        #expect(try await Self.categories(database) == before)
        #expect(
            try await Self.texts(database, "SELECT CAST(default_category_id AS TEXT) AS v FROM recipients WHERE id = 10")
                == [nil])
    }

    // MARK: - A04-4

    static func categories(_ database: BackendDatabase) -> BackendCategoriesService {
        BackendCategoriesService(database: database, views: MaterializedViewRefresher(database: database))
    }

    static func mergeCategory(_ database: BackendDatabase, _ source: Int, into target: Int) async throws {
        try await categories(database).mergeCategoryNode(
            sourceId: CategoryID(rawValue: source), targetId: CategoryID(rawValue: target))
    }

    /// The recorded income per year on the tax page.
    static func taxIncome(_ database: BackendDatabase) async throws -> [String: Decimal] {
        let data = try await Statistics.home(database).taxDashboard(year: nil, query: try Statistics.query("2026-06-15"))
        return Dictionary(uniqueKeysWithValues: data.yearlyIncome.map { ($0.year, $0.income) })
    }

    /// The income category of the tax profile, also of a filed year, follows a merge; once it is
    /// deleted the page falls back to all income, as without a selection.
    @Test func theTaxProfileFollowsAMergedCategory() async throws {
        let profile = #"{"grossAnnualIncome":60000,"profileConfigured":true,"taxIncomeCategoryIds":[80]}"#
        let database = try Seed.database(
            [
                Seed.account(1), Statistics.category(80, "SALARY"), Statistics.category(81, "WAGES"),
                Statistics.category(82, "OTHER"), Statistics.setting("belgian_tax_profile", profile),
                Statistics.setting("belgian_tax_profile_snapshots_v1", #"{"2025":\#(profile)}"#),
                Self.transaction(1, "2025-03-01", "900", category: 80), Self.transaction(2, "2026-03-01", "1000", category: 80),
                Self.transaction(3, "2026-03-02", "50", category: 82),
            ], today: "2026-06-15")
        let before = try await Self.taxIncome(database)
        #expect(before["2026"] == 1000)
        #expect(before["2025"] == 900)
        try await Self.mergeCategory(database, 80, into: 81)
        #expect(try await Self.taxIncome(database) == before)
        try await Self.categories(database).deleteCategoryNode(id: CategoryID(rawValue: 81))
        #expect(try await Self.taxIncome(database)["2026"] == 1050)
    }

    /// Excluded money stays excluded, and the interest of a broker file keeps its category.
    @Test func theOtherSettingsFollowAMergedCategory() async throws {
        let database = try Seed.database(
            [
                Seed.account(1), Seed.account(2, type: "brokerage"), Statistics.category(80, "GIFTS"),
                Statistics.category(81, "PRESENTS"), Statistics.category(82, "OTHER"),
                Statistics.setting("dashboard_settings", #"{"excludedCategoryIds":[80],"exclusionScope":"everywhere"}"#),
                Statistics.setting("brokerage_cash_category_ids", #"{"dividend":82,"interest":80,"fee":null,"tax":null}"#),
                Self.transaction(1, "2026-06-01", "-70", category: 80), Self.transaction(2, "2026-06-02", "-5", category: 82),
            ], today: "2026-06-15")
        func spent() async throws -> Decimal? {
            let home = Statistics.home(database)
            return try await home.homeMonthly(currency: .eur, exclusions: try await home.homeExclusions(scope: "dashboard"))
                .months.last?.total_spending
        }
        #expect(try await spent() == -5)
        try await Self.mergeCategory(database, 80, into: 81)
        #expect(try await spent() == -5)
        let imported = try await database.run { session in
            try Seed.importBroker(session, account: 2, rows: ["2026-03-02,interest,,12,first"]).imported
        }
        #expect(imported == 1)
        #expect(
            try await Self.texts(database, "SELECT CAST(category_id AS TEXT) AS v FROM transactions WHERE account_id = 2")
                == ["81"])
    }

    // MARK: - A04-3

    /// Unlink makes the payee its own again and leaves what the merge moved, as its notice says.
    @Test func unlinkingLeavesWhatTheMergeMoved() async throws {
        let database = try Seed.database(
            [Seed.account(1), Self.payee(10, "DELHAIZE"), Self.payee(11, "BOL"), Self.transaction(1, "2026-06-01", "-20", payee: 11)],
            today: "2026-06-15")
        try await Self.merge(database, [11], into: 10)
        try await Self.recipients(database).unmergePayee(id: RecipientID(rawValue: 11))
        let page = try await Self.recipients(database).payeePage(
            PayeePageQuery(active: true, search: "BOL"), offset: 0, limit: 10)
        #expect(page.items.map(\.primaryRecipientId) == [nil])
        #expect(try await Self.texts(database, "SELECT CAST(recipient_id AS TEXT) AS v FROM transactions") == ["10"])
    }

    // MARK: - A04-6

    /// A payees or categories file that names a category made on the Categories page uses it, also
    /// below a renamed root and at the third level.
    @Test func filesFindTheCategoriesMadeInTheApp() async throws {
        let database = try Seed.database([Seed.account(1), Statistics.category(70, "FOOD")], today: "2026-06-15")
        let service: BackendCategoriesService = Self.categories(database)
        let food = CategoryID(rawValue: 70)
        try await service.createCategoryNode(CategoryNodeBody(name: "SNACKS", parentId: food, description: nil))
        let snacks = try #require(
            try await service.categoryTree().first { $0.name == "SNACKS" }?.id)
        try await service.createCategoryNode(CategoryNodeBody(name: "CHIPS", parentId: snacks, description: nil))
        let imports = BackendImportsService(database: database, views: MaterializedViewRefresher(database: database))
        func file(_ rows: [String]) -> ImportFile {
            ImportFile(name: "file.csv", data: Data(rows.joined(separator: "\n").utf8), mimeType: "text/csv")
        }
        _ = try await imports.importRecipientsCSV(
            file: file(["Name;Category", "Shop;FOOD:SNACKS", "Bar;Food:Snacks:Chips", "Plain;"]), separator: ";", encoding: "utf-8")
        #expect(
            try await Self.texts(
                database,
                "SELECT c.path_name AS v FROM recipients r LEFT JOIN categories c ON c.id = r.default_category_id"
                    + " WHERE r.name IN ('SHOP', 'BAR', 'PLAIN') ORDER BY r.name")
                == ["FOOD:SNACKS:CHIPS", nil, "FOOD:SNACKS"])
        let result = try await imports.importCategoriesCSV(
            file: file(["Category", "FOOD:SNACKS", "FOOD:FRUIT"]), separator: ";", encoding: "utf-8")
        #expect(result.imported == 1 && result.skipped == 1)
        #expect(
            try await Self.texts(database, "SELECT path_name AS v FROM categories ORDER BY path_name")
                == ["FOOD", "FOOD:FRUIT", "FOOD:SNACKS", "FOOD:SNACKS:CHIPS"])
    }

    /// A payees file finds a top-level category too, by its name or the one it had. A category it
    /// cannot find counts as an error, and the rest of that row is kept (A04-18).
    @Test func aPayeesFileFindsTopLevelCategories() async throws {
        let database = try Seed.database(
            [
                Seed.account(1), Statistics.category(70, "SALARY"), Statistics.category(71, "GIFTS"),
                "INSERT INTO category_root_aliases (general, target_category_id) VALUES ('PRESENTS', 71)",
            ], today: "2026-06-15")
        let imports = BackendImportsService(database: database, views: MaterializedViewRefresher(database: database))
        let rows = [
            "Name;Category;Bank_account", "Acme;Salary;", "Shop;presents;", "Bar;Unknown;BE10", "Baz;:Nothing;", "Plain;;",
        ]
        let result = try await imports.importRecipientsCSV(
            file: ImportFile(name: "file.csv", data: Data(rows.joined(separator: "\n").utf8), mimeType: "text/csv"),
            separator: ";", encoding: "utf-8")
        #expect(result.imported == 3 && result.errors == 2)
        #expect(
            try await Self.texts(
                database,
                "SELECT r.name || ' ' || COALESCE(c.path_name, '-') || ' ' || COALESCE(b.account_number, '-') AS v"
                    + " FROM recipients r LEFT JOIN categories c ON c.id = r.default_category_id"
                    + " LEFT JOIN recipient_bank_accounts b ON b.recipient_id = r.id WHERE r.id > 2 ORDER BY r.name")
                == ["ACME SALARY -", "BAR - BE10", "BAZ - -", "PLAIN - -", "SHOP GIFTS -"])
    }

    // MARK: - A04-12 to A04-14

    static let names = "SELECT r.name || COALESCE(' > ' || p.name, '') AS v FROM recipients r"
        + " LEFT JOIN recipients p ON p.id = r.primary_recipient_id WHERE r.id > 2 ORDER BY r.name"

    static func rename(_ database: BackendDatabase, _ id: Int, _ name: String, notes: String? = nil) async throws {
        try await recipients(database).updatePayee(id: RecipientID(rawValue: id), patch: PayeePatch(name: name, notes: notes))
    }

    /// The bank's text keeps leading to the payee the user renamed, also when the payee gets the
    /// bank's text back as its name.
    @Test func theNextImportFindsARenamedPayee() async throws {
        typealias R4 = AstraReport4BackendTests
        typealias Imports = BugSweepBankImportTests
        let live = try R4.Live([R4.recipients, R4.account(1), Statistics.category(70, "GROCERIES")])
        let database = live.database
        let batch = try Imports.parked(try await Imports.importRows(live, ["2026-01-05,Colruyt 4123 Hasselt,-25.00"]))
        _ = try await Imports.service(live).commitImportBatch(batchId: batch)
        let id = try #require(
            try await Self.texts(database, "SELECT CAST(id AS TEXT) AS v FROM recipients WHERE name = 'COLRUYT 4123 HASSELT'")
                .first?.flatMap(Int.init))
        try await Self.recipients(database).updatePayee(
            id: RecipientID(rawValue: id), patch: PayeePatch(defaultCategoryId: .some(CategoryID(rawValue: 70))))
        for (day, name) in [(1, "Colruyt"), (2, "Colruyt 4123 Hasselt"), (3, "Supermarkt"), (4, "Colruyt")] {
            try await Self.rename(database, id, name)
            guard
                case .completed(let result) = try await Imports.importRows(live, ["2026-02-0\(day),Colruyt 4123 Hasselt,-30.00"])
            else {
                Issue.record("the import made a new payee after the name \(name)")
                return
            }
            #expect(result.imported == 1)
        }
        #expect(try await Self.categories(database) == Array(repeating: "GROCERIES", count: 5))
        #expect(try await Self.texts(database, "SELECT DISTINCT CAST(recipient_id AS TEXT) AS v FROM transactions") == [String(id)])
        #expect(
            try await Self.texts(database, Self.names)
                == ["COLRUYT", "COLRUYT 4123 HASSELT > COLRUYT", "SUPERMARKT > COLRUYT"])
    }

    /// A payee no import knows is just renamed; a merged one leaves its old name with the payee it
    /// was merged into.
    @Test func aRenameKeepsOnlyTheNamesOfImports() async throws {
        let database = try Seed.database(
            [Seed.account(1), Self.payee(10, "COLRYT"), Self.payee(11, "BOL BE"), Self.transaction(1, "2026-06-01", "-20", payee: 10)],
            today: "2026-06-15")
        try await Self.rename(database, 10, "Colruyt")
        #expect(try await Self.texts(database, Self.names) == ["BOL BE", "COLRUYT"])
        try await Self.merge(database, [11], into: 10)
        try await Self.rename(database, 11, "Bol.com")
        #expect(try await Self.texts(database, Self.names) == ["BOL BE > COLRUYT", "BOL.COM > COLRUYT", "COLRUYT"])
    }

    /// A payee needs a name: a space or a full stop is none.
    @Test(arguments: ["", " ", "."])
    func aPayeeNeedsAName(name: String) async throws {
        let database = try Seed.database([Seed.account(1), Self.payee(10, "DELHAIZE")], today: "2026-06-15")
        await #expect(throws: DomainError.validation("Payee name is required")) { try await Self.rename(database, 10, name) }
        await #expect(throws: DomainError.self) { _ = try await Self.recipients(database).createPayee(name: name, notes: nil) }
        await #expect(throws: DomainError.self) { _ = try await Self.transactions(database).createRecipient(name: name) }
        #expect(try await Self.texts(database, Self.names) == ["DELHAIZE"])
    }

    /// A name in use says so. A note is saved on a payee whose own name stands for another one
    /// since A03-18.
    @Test func aNameInUseSaysSo() async throws {
        let database = try Seed.database(
            [
                Seed.account(1), Self.payee(10, "DELHAIZE"), Self.payee(11, "DELHAIZE 123"), Self.payee(12, "C&A"),
                "INSERT INTO recipients (id, name, normalized_name, is_active) VALUES (13, 'C & A', '&', 1)",
            ], today: "2026-06-15")
        await #expect(throws: DomainError.conflict("Another payee already has this name. Merge the two instead.")) {
            try await Self.rename(database, 11, "Delhaize")
        }
        try await Self.rename(database, 13, "C & A", notes: "clothes")
        #expect(
            try await Self.texts(database, "SELECT name || COALESCE(' ' || notes, '') AS v FROM recipients WHERE id > 2 ORDER BY id")
                == ["DELHAIZE", "DELHAIZE 123", "C&A", "C & A clothes"])
    }

    // MARK: - A04-16, A04-17

    /// A case-sensitive rule matches the text as the bank writes it, and a rule in capitals as before.
    @Test(arguments: [("Bakkerij", "Bakkerij Peeters", true), ("BAKKERIJ", "Bakkerij Peeters", true), ("bakkerij", "Bakkerij Peeters", false)])
    func aCaseSensitiveRuleMatchesTheBanksText(pattern: String, text: String, matches: Bool) async throws {
        typealias R4 = AstraReport4BackendTests
        let live = try R4.Live([R4.recipients, R4.account(1), Self.payee(10, "BAKKERIJ")])
        let service = Self.recipients(live.database)
        try await service.createMatchRule(
            recipientId: RecipientID(rawValue: 10),
            body: MatchRuleBody(pattern: pattern, kind: .literalPrefix, caseSensitive: true, priority: 100, notes: nil))
        #expect(
            try await service.previewMatchRule(
                recipientId: RecipientID(rawValue: 10), pattern: pattern, kind: .literalPrefix, caseSensitive: true) == 1)
        _ = try await BugSweepBankImportTests.importRows(live, ["2026-01-05,\(text),-25.00"])
        #expect(
            try await Self.texts(live.database, "SELECT match_source AS v FROM import_staging_rows") == [matches ? "pattern" : "new"])
    }

    /// A rule that repeats a repetition at any depth could keep the app busy without end: it is
    /// refused, and one an earlier version stored is shown for review.
    @Test func aRuleWithNestedRepetitionIsRefused() async throws {
        for risky in ["^(([A-Z]+) ?)+BV$", "((a+))+", "(?:x(a|b)c)*", "(([A-Z]{2,} ?))+", "((a)+b){2}"] {
            #expect(RecipientPatternRegex.hasRedosRisk(risky), "\(risky)")
        }
        for safe in ["^(SNCB|NMBS) ", "^((SNCB|NMBS) )?[0-9]+", "([0-9]{4} )+", #"\(a+\)(b)+"#, "((SHOP)|(STORE)) [A-Z]+", "([+*])+"] {
            #expect(!RecipientPatternRegex.hasRedosRisk(safe), "\(safe)")
        }
        let database = try Seed.database(
            [
                Seed.account(1), Self.payee(10, "BAKER"),
                "INSERT INTO recipient_match_patterns (id, recipient_id, pattern, pattern_kind) VALUES"
                    + " (1, 10, '^(([A-Z]+) ?)+BV$', 'regex'), (2, 10, '^BAKER', 'regex')",
                "DELETE FROM recipient_pattern_reviews",
            ], today: "2026-06-15")
        try await database.run { session in try RecipientPatternReview.run(session) }
        #expect(
            try await Self.recipients(database).matchRules(recipientId: RecipientID(rawValue: 10)).map(\.needsReview)
                == [true, nil])
    }

    // MARK: - A04-7 to A04-11

    static func patterns(_ seed: [String], today: String) async throws -> [PlannedRecurringPattern] {
        let database = try Seed.database([Seed.account(1), payee(9, "GYM")] + seed, today: today)
        return try await BackendPlannedService(database: database, caches: BackendResponseCaches()).recurringPatterns()
    }

    static func series(_ days: [String], _ amount: String = "-30", currency: String = "EUR", from id: Int = 1, transfer: Bool = false)
        -> [String]
    {
        days.enumerated().map { transaction(id + $0, $1, amount, payee: 9, currency: currency, transfer: transfer) }
    }

    /// The next payment is expected on its usual day, not a number of days after the last one.
    @Test(arguments: [
        (["2026-09-01", "2026-10-01", "2026-11-01", "2026-12-01", "2027-01-01", "2027-02-01"], "2027-02-10", "2027-03-01"),
        (["2026-01-31", "2026-02-28", "2026-03-31", "2026-04-30"], "2026-05-03", "2026-05-31"),
        // Paid a day early for the first of February.
        (["2026-10-01", "2026-11-01", "2026-12-01", "2027-01-01", "2027-01-31"], "2027-02-10", "2027-03-01"),
        // Moved from the first to the fifteenth.
        (["2026-08-01", "2026-09-01", "2026-10-01", "2026-11-01", "2026-12-15", "2027-01-15"], "2027-01-20", "2027-02-15"),
        (["2026-01-15", "2026-04-15", "2026-07-15", "2026-10-15"], "2026-10-20", "2027-01-15"),
        (["2024-01-15", "2025-01-15", "2026-01-15"], "2026-02-01", "2027-01-15"),
        (["2026-06-01", "2026-06-08", "2026-06-15"], "2026-06-16", "2026-06-22"),
    ])
    func theNextPaymentKeepsItsDay(days: [String], today: String, next: String) async throws {
        #expect(try await Self.patterns(Self.series(days), today: today).map(\.predictedNext) == [next])
    }

    static let halfYear = ["2026-01-01", "2026-02-01", "2026-03-01", "2026-04-01", "2026-05-01", "2026-06-01"]

    /// A series that stopped is not suggested; one whose payment is just late still is.
    @Test(arguments: [("2028-02-01", 0), ("2026-07-10", 1)])
    func aCancelledSubscriptionIsNoPattern(today: String, count: Int) async throws {
        #expect(try await Self.patterns(Self.series(Self.halfYear), today: today).count == count)
    }

    /// A transfer to the own savings account counts as in every total: only when the user says so.
    @Test func ownTransfersAreNoSubscription() async throws {
        let transfers = Self.series(Self.halfYear, "-500", transfer: true)
        #expect(try await Self.patterns(transfers, today: "2026-06-10").isEmpty)
        #expect(try await Self.patterns(transfers + [Statistics.setting("includeTransfers", "true")], today: "2026-06-10").count == 1)
    }

    /// A payee that changed its currency is a new series in that currency, without a price change.
    @Test func eachCurrencyIsItsOwnSeries() async throws {
        let dollars = Self.series(Array(Self.halfYear.prefix(3)), "-10.99", currency: "USD")
        let euros = Self.series(Array(Self.halfYear.suffix(3)), "-9.99", from: 4)
        let found = try await Self.patterns(dollars + euros, today: "2026-06-10")
        #expect(found.map(\.currency.rawValue) == ["EUR"])
        #expect(found.map(\.latestAmount) == [try Statistics.decimal("9.99")])
        #expect(found.allSatisfy { $0.amountChanges.isEmpty })
        // Two running series of one payee are told apart.
        let both = try await Self.patterns(Self.series(Self.halfYear, "-10.99", currency: "USD") + Self.series(Self.halfYear, from: 10), today: "2026-06-10")
        #expect(Set(both.map(\.id)).count == 2)
    }

    /// A one-off plan that was paid does not hide the monthly bill; an open plan does.
    @Test(arguments: [true, false])
    func aPaidPlanDoesNotHideTheSeries(executed: Bool) async throws {
        let plan = "INSERT INTO planned_transactions (id, planned_date, amount, currency, recipient_id, is_executed, is_active)"
            + " VALUES (1, '2025-05-01', vision_numeric('-60', 18, 4), 'EUR', 9, \(executed ? 1 : 0), 1)"
        let found = try await Self.patterns(Self.series(Self.halfYear) + [plan], today: "2026-06-10")
        #expect(found.map(\.isAlreadyPlanned) == [!executed])
    }

    // MARK: - A04-5

    /// Two categories in one saved chart, with a dismissed notice of the same month, merge.
    @Test func categoriesOfOneChartMerge() async throws {
        func dismissal(_ category: Int, _ month: String) -> String {
            "INSERT INTO insight_dismissals (kind, category_id, month_start, deviation_at_dismiss) VALUES"
                + " ('category_outlier', \(category), '\(month)', 80)"
        }
        let database = try Seed.database(
            [
                Seed.account(1), Statistics.category(80, "COFFEE"), Statistics.category(81, "RESTAURANTS"),
                dismissal(80, "2026-05-01"), dismissal(81, "2026-05-01"), dismissal(80, "2026-04-01"),
                "INSERT INTO saved_charts (id, name) VALUES (1, 'Eating'), (2, 'Coffee')",
                "INSERT INTO saved_chart_categories (saved_chart_id, category_id) VALUES (1, 80), (1, 81), (2, 80)",
            ], today: "2026-06-15")
        try await Self.mergeCategory(database, 80, into: 81)
        #expect(
            try await Self.texts(
                database, "SELECT category_id || ' ' || month_start AS v FROM insight_dismissals ORDER BY month_start")
                == ["81 2026-04-01", "81 2026-05-01"])
        #expect(
            try await Self.texts(
                database, "SELECT saved_chart_id || ' ' || category_id AS v FROM saved_chart_categories ORDER BY saved_chart_id")
                == ["1 81", "2 81"])
    }

    /// Only a subcategory of the same name stops a merge, and the message names it.
    @Test func aSubcategoryNameStopsAMerge() async throws {
        let database = try Seed.database(
            [Seed.account(1), Statistics.category(80, "CAR"), Statistics.category(81, "TRANSPORT")], today: "2026-06-15")
        for parent in [80, 81] {
            try await Self.categories(database).createCategoryNode(
                CategoryNodeBody(name: "FUEL", parentId: CategoryID(rawValue: parent), description: nil))
        }
        await #expect(
            throws: DomainError.conflict(
                "The target already has a subcategory named FUEL. Rename or merge one of the two first.")
        ) { try await Self.mergeCategory(database, 80, into: 81) }
    }

    // MARK: - A01-2

    static func runningBalances(_ database: BackendDatabase, _ query: TransactionListQuery, offset: Int = 0) async throws
        -> [Int: Decimal?]
    {
        let page = try await transactions(database).transactionPage(query, offset: offset)
        return Dictionary(uniqueKeysWithValues: page.items.map { ($0.id.rawValue, $0.runningBalance) })
    }

    /// Cash 1000, -100, -20 and -30, an excluded -500, and a second account with a bank balance.
    static let ledger = [
        Seed.account(1), Seed.account(2), Statistics.category(80, "GROCERIES"), payee(9, "BAKER"),
        transaction(1, "2026-01-01", "1000", category: 80), transaction(2, "2026-11-10", "-100", payee: 9),
        transaction(3, "2026-12-05", "-20", payee: 9), transaction(4, "2026-12-10", "-30"),
        transaction(5, "2026-12-06", "-500", balance: "7", sequence: 9, active: false),
        transaction(6, "2026-12-01", "-1", account: 2, category: 80, balance: "300", sequence: 1),
        transaction(7, "2026-12-02", "-2", payee: 9, account: 2),
    ]

    /// Each row keeps its running balance, whatever the list shows.
    @Test func aFilterKeepsTheRunningBalance() async throws {
        let database = try Seed.database(Self.ledger, today: "2026-12-23")
        let all = try await Self.runningBalances(database, TransactionListQuery())
        #expect(all == [1: 1000, 2: 900, 3: 880, 4: 850, 6: 300, 7: 298])
        var month = TransactionListQuery()
        month.filters.startDate = CalendarDay("2026-12-01")
        #expect(try await Self.runningBalances(database, month) == [3: 880, 4: 850, 6: 300, 7: 298])
        #expect(try await Self.runningBalances(database, TransactionListQuery(search: "baker")) == [2: 900, 3: 880, 7: 298])
        // The excluded row shows the balance without itself, and changes no other.
        let excluded = try await Self.runningBalances(database, TransactionListQuery(includeExcluded: true))
        #expect(excluded == all.merging([5: 880]) { kept, _ in kept })
        var uncategorised = TransactionListQuery()
        uncategorised.filters.uncategorised = true
        #expect(try await Self.runningBalances(database, uncategorised) == [2: 900, 3: 880, 4: 850, 7: 298])
        uncategorised.pageSize = 2
        #expect(try await Self.runningBalances(database, uncategorised) == [3: 880, 4: 850])
        #expect(try await Self.runningBalances(database, uncategorised, offset: 2) == [2: 900, 7: 298])
    }

    // MARK: - A01-3

    /// A transaction always has a payee: clearing it is refused with a reason.
    @Test func thePayeeOfATransactionCannotBeCleared() async throws {
        let database = try Seed.database(
            [Seed.account(1), Self.transaction(1, "2026-06-01", "-20")], today: "2026-06-15")
        await #expect(throws: DomainError.validation("recipient_id: recipient_id cannot be cleared")) {
            try await Self.edit(database, 1) { $0.recipientId = .some(nil) }
        }
        #expect(try await Self.texts(database, "SELECT CAST(recipient_id AS TEXT) AS v FROM transactions") == ["1"])
    }
}

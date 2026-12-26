import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Regression tests for the bank file findings of the December 2026 bug sweep (A03): what each
/// adapter reads, and what the account and the payees show after the import.
@Suite struct BugSweepBankFormatsTests {
    typealias Live = AstraReport4BackendTests.Live
    typealias Accounts = BugSweepAccountsTests

    static func parse(_ bank: BankAdapters.Bank, _ lines: [String]) throws -> ParsedBankTransactions {
        try BankAdapters.parse(bank, Array(lines.joined(separator: "\n").utf8))
    }

    /// Imports a statement as the app does; one that waits for review is confirmed.
    static func book(_ live: Live, _ bank: String, _ lines: [String]) async throws -> (imported: Int, duplicates: Int) {
        let file = ImportFile(
            name: "statement.csv", data: Data(lines.joined(separator: "\n").utf8), mimeType: "text/csv")
        let service = BugSweepBankImportTests.service(live)
        switch try await service.importStream(file: file, bankName: bank, onProgress: { _ in }) {
        case .completed(let result): return (result.imported, result.duplicates)
        case .reviewRequired(let batch):
            let result = try await service.commitImportBatch(batchId: ImportBatchID(rawValue: String(batch.rawValue)))
            return (result.imported, result.duplicates)
        }
    }

    /// The balance the account named `name` shows.
    static func balance(_ live: Live, _ name: String, _ currency: String = "EUR") async throws -> Double? {
        try await live.database.run { session throws in
            guard let id = try session.row("SELECT id FROM accounts WHERE name = ?", [.text(name)])?.integerId("id")
            else { return nil }
            return try Accounts.balance(session, id, currency)
        }
    }

    // MARK: - Row order (A03-2)

    static let kbcHeader =
        "Rekeningnummer;Rubrieknaam;Naam;Munt;Afschriftnummer;Datum;Omschrijving;Valuta;Bedrag;Saldo;credit;debet;"
        + "rekeningnummer tegenpartij;BIC tegenpartij;Naam tegenpartij;Adres tegenpartij;gestructureerde mededeling;"
        + "Vrije mededeling"

    static func kbc(
        _ day: String, _ amount: String, _ balance: String, account: String = "BE61734041478017", payee: String = "Shop"
    ) -> String {
        "\(account);;IE;EUR;02026001;\(day);INSTANTOVERSCHRIJVING;\(day);\(amount);\(balance);;;BE89650965825185;;\(payee);;;"
    }

    /// The project's own KBC sample, newest first: money comes in and goes out on one day, and the
    /// account is empty after it.
    @Test func aKbcDayEndsOnItsLastBalance() async throws {
        let live = try Live([])
        let file = [
            Self.kbcHeader, Self.kbc("03/01/2026", "-775,08", "0,00"), Self.kbc("03/01/2026", "775,08", "775,08"),
            Self.kbc("02/01/2026", "-1000,00", "500,00", account: "BE34744010767090"),
        ]
        #expect(try Self.parse(.kbc, file).rows.map(\.amount) == [775.08, -775.08, -1000])
        #expect(try await Self.book(live, "KBC", file).imported == 3)
        #expect(try await Self.balance(live, "BE61734041478017") == 0)
        #expect(try await Self.balance(live, "BE34744010767090") == 500)
    }

    /// Three coffees of the same price: a later file that adds the newest of them gives the account
    /// that coffee's balance, and importing it again adds nothing.
    @Test func aLaterFileOfTheSameDayMovesTheBalance() async throws {
        let live = try Live([])
        let coffee = { (balance: String) in Self.kbc("05/01/2026", "-3,00", balance, payee: "Coffee") }
        #expect(try await Self.book(live, "KBC", [Self.kbcHeader, coffee("94,00"), coffee("97,00")]) == (2, 0))
        #expect(try await Self.balance(live, "BE61734041478017") == 94)
        let later = [Self.kbcHeader, coffee("91,00"), coffee("94,00"), coffee("97,00")]
        #expect(try await Self.book(live, "KBC", later) == (1, 2))
        #expect(try await Self.balance(live, "BE61734041478017") == 91)
        #expect(try await Self.book(live, "KBC", later) == (0, 3))
        #expect(try await Self.balance(live, "BE61734041478017") == 91)
    }

    /// The direction comes from each account's own rows. An oldest-first file stays as it is, and
    /// so does one day whose balances fit neither way.
    @Test func eachAccountOfAFileHasItsOwnDirection() throws {
        let other = "BE34744010767090"
        let mixed = [
            Self.kbcHeader, Self.kbc("05/01/2026", "-5,00", "90,00"), Self.kbc("05/01/2026", "-5,00", "95,00"),
            Self.kbc("07/01/2026", "10,00", "10,00", account: other),
            Self.kbc("08/01/2026", "20,00", "30,00", account: other),
        ]
        #expect(try Self.parse(.kbc, mixed).rows.map(\.balance) == [95, 90, 10, 30])
        let neither = [
            Self.kbcHeader, Self.kbc("05/01/2026", "-1,00", "50,00"), Self.kbc("05/01/2026", "-2,00", "80,00"),
        ]
        #expect(try Self.parse(.kbc, neither).rows.map(\.balance) == [50, 80])
        // Rows left out by a filter break the chain; the days still tell.
        let filtered = [
            Self.kbcHeader, Self.kbc("06/01/2026", "-1,00", "50,00"), Self.kbc("05/01/2026", "-2,00", "80,00"),
        ]
        #expect(try Self.parse(.kbc, filtered).rows.map(\.balance) == [80, 50])
    }

    static let revolutHeader =
        "Type,Product,Started Date,Completed Date,Description,Amount,Fee,Currency,State,Balance"

    /// Revolut rows are ordered by the second they completed, whichever way the file runs, and
    /// each currency keeps its own balance.
    @Test(arguments: [false, true]) func aRevolutDayEndsOnItsLastBalance(oldestFirst: Bool) async throws {
        let live = try Live([])
        let rows = [
            "Card Payment,Current,2026-02-01 21:27:32,2026-02-02 11:28:17,Shop,-39.50,0.00,EUR,COMPLETED,63.74",
            "Exchange,Current,2026-02-02 10:06:00,2026-02-02 10:06:00,To USD,55.00,0.00,USD,COMPLETED,55.00",
            "Exchange,Current,2026-02-02 10:06:00,2026-02-02 10:06:00,To USD,-50.00,0.00,EUR,COMPLETED,103.24",
            "Transfer,Current,2026-02-02 10:00:00,2026-02-02 10:05:30,John Doe,50.00,0.00,EUR,COMPLETED,153.24",
        ]
        let file = [Self.revolutHeader] + (oldestFirst ? rows.reversed() : rows)
        #expect(try await Self.book(live, "Revolut", file).imported == 4)
        #expect(try await Self.balance(live, "REVOLUT CURRENT") == 63.74)
        #expect(try await Self.balance(live, "REVOLUT CURRENT", "USD") == 55)
    }

    /// A custom file with a balance column follows the same rule.
    @Test func aCustomFileWithBalancesIsReadOldestFirst() throws {
        let config = CustomBankParserConfig(
            dateFormat: "%Y-%m-%d",
            columns: .init(date: "Date", recipient: "Payee", amount: "Amount", balance: "Balance"))
        let file = "Date,Payee,Amount,Balance\n2026-01-05,Shop,-5.00,90.00\n2026-01-05,Shop,-5.00,95.00"
        #expect(try BankAdapters.parse(custom: config, Array(file.utf8)).rows.map(\.balance) == [95, 90])
    }

    // MARK: - Wise (A03-4, A03-5)

    static let wiseHeader =
        "ID,Status,Direction,Created on,Finished on,Source fee amount,Source fee currency,Source name,"
        + "Source amount (after fees),Source currency,Target name,Target amount (after fees),Target currency,"
        + "Exchange rate,Reference,Batch,Category,Note"

    static func wise(
        _ id: String, _ direction: String, source: String, target: String, fee: String = "0.00,EUR", rate: String = "1.0"
    ) -> String {
        "\(id),COMPLETED,\(direction),2026-03-01 09:00:00,2026-03-01 10:00:00,\(fee),Tor,\(source),Landlord,\(target),\(rate),,,,"
    }

    /// A conversion leaves one balance, with its fee, and reaches the other.
    @Test func aWiseConversionBooksBothSides() async throws {
        let live = try Live([])
        let file = [
            Self.wiseHeader,
            Self.wise("BALANCE-1", "NEUTRAL", source: "100.00,EUR", target: "108.00,USD", fee: "0.40,EUR", rate: "1.08"),
        ]
        #expect(try await Self.book(live, "Wise", file) == (2, 0))
        #expect(try await Self.balance(live, "WISE EUR") == -100.4)
        #expect(try await Self.balance(live, "WISE USD", "USD") == 108)
        #expect(try await Self.book(live, "Wise", file) == (0, 2))
        // A move within one currency has no other side.
        let move = try Self.parse(.wise, [Self.wiseHeader, Self.wise("W-2", "NEUTRAL", source: "-7.25,EUR", target: "-7.25,EUR")])
        #expect(move.rows.map(\.amount) == [-7.25])
    }

    /// The fee of an outgoing transfer leaves the account too, when it was paid from it.
    @Test func aWiseFeeLeavesTheAccount() async throws {
        let live = try Live([])
        let paid = Self.wise("W-1", "OUT", source: "97.50,EUR", target: "97.50,EUR", fee: "2.50,EUR")
        #expect(try await Self.book(live, "Wise", [Self.wiseHeader, paid]).imported == 1)
        #expect(try await Self.balance(live, "WISE EUR") == -100)
        #expect(try await live.text("SELECT comment AS v FROM transactions")?.contains("Fee: 2.50 EUR") == true)
        func amounts(_ row: String) throws -> [Double] { try Self.parse(.wise, [Self.wiseHeader, row]).rows.map(\.amount) }
        #expect(try amounts(Self.wise("W-2", "OUT", source: "97.50,EUR", target: "97.50,EUR", fee: "2.50,GBP")) == [-97.5])
        #expect(try amounts(Self.wise("W-3", "OUT", source: "97.50,EUR", target: "97.50,EUR", fee: "2.50,")) == [-100])
        #expect(try amounts(Self.wise("W-4", "IN", source: "97.50,EUR", target: "97.50,EUR", fee: "2.50,EUR")) == [97.5])
        // Without an ID the amount tells the row from others, so it stays what it was.
        #expect(try amounts(Self.wise("", "OUT", source: "97.50,EUR", target: "97.50,EUR", fee: "2.50,EUR")) == [-97.5])
    }

    /// A transfer booked by an earlier version, without its fee, is still the same transfer: by
    /// its ID, and by its fields when it was booked before the fingerprints.
    @Test(arguments: [true, false]) func aWiseTransferBookedWithoutItsFeeIsADuplicate(fingerprint: Bool) async throws {
        let live = try Live([])
        let file = [
            Self.wiseHeader, Self.wise("W-1", "OUT", source: "97.50,EUR", target: "97.50,EUR", fee: "2.50,EUR"),
        ]
        #expect(try await Self.book(live, "Wise", file).imported == 1)
        try await live.database.run { session throws in
            _ = try session.rows("UPDATE transactions SET amount = vision_numeric('-97.5', 18, 4)")
            if !fingerprint {
                _ = try session.rows(
                    "UPDATE transactions SET dedup_fingerprint = NULL, dedup_fingerprint_version = NULL")
            }
        }
        #expect(try await Self.book(live, "Wise", file) == (0, 1))
        #expect(try await live.count("SELECT count(*) AS n FROM transactions") == 1)
    }

    // MARK: - Belfius periods (A03-3)

    static let belfiusHeader =
        "Rekening;Boekingsdatum;Rekeninguittrekselnummer;Transactienummer;Rekening tegenpartij;"
        + "Naam tegenpartij bevat;Straat en nummer;Postcode en plaats;Transactie;Valutadatum;Bedrag;Devies;BIC;"
        + "Landcode;Mededelingen"

    static func belfius(_ day: String, _ number: Int, _ amount: String) -> String {
        "BE81 0637 5694 4024;\(day);00010;\(number);;Shop;;;AANKOOP;\(day);\(amount);EUR;;BE;"
    }

    static let belfiusRows = [
        belfiusHeader, belfius("31/12/2025", 52, "-20,00"), belfius("30/12/2025", 51, "-10,00"),
    ]

    /// The first twelve lines of an export made on 19/02/2026, with the filters given.
    static func preamble(_ filters: [String: String] = [:]) -> [String] {
        let names = [
            "Boekingsdatum vanaf", "Boekingsdatum tot en met", "Bedrag vanaf", "Bedrag tot en met",
            "Rekeninguittrekselnummer vanaf", "Rekeninguittrekselnummer tot en met", "Mededeling",
            "Naam tegenpartij bevat", "Rekening tegenpartij",
        ]
        return names.map { "\($0);\(filters[$0] ?? "")" }
            + ["Laatste saldo;1.234,56 EUR", "Datum/uur van het laatste saldo;19/02/2026 12:46:57", ";"]
    }

    /// The balance of the export day belongs to the last row only when the export runs up to that
    /// day and leaves nothing out.
    @Test(arguments: [
        ([:], true),
        (["Boekingsdatum vanaf": "01/12/2025"], true),
        (["Boekingsdatum tot en met": "19/02/2026"], true),
        (["Boekingsdatum tot en met": "31/12/2025"], false),
        (["Bedrag vanaf": "10,00"], false),
        (["Naam tegenpartij bevat": "Shop"], false),
    ] as [([String: String], Bool)])
    func aBelfiusExportOfAPartHasNoBalances(filters: [String: String], stamped: Bool) throws {
        let parsed = try Self.parse(.belfius, Self.preamble(filters) + Self.belfiusRows)
        #expect(parsed.rows.map(\.amount) == [-10, -20])
        #expect(parsed.rows.map(\.balance) == (stamped ? [1254.56, 1234.56] : [nil, nil]))
    }

    /// The same filters written as one line of names with the values below it.
    @Test func theBelfiusFilterNamesCanShareALine() throws {
        let names =
            "Boekingsdatum vanaf; Boekingsdatum tot en met; Bedrag vanaf; Bedrag tot en met; "
            + "Rekeninguittrekselnummer vanaf; Rekeninguittrekselnummer tot en met; Mededeling; "
            + "Naam tegenpartij bevat; Rekening tegenpartij;"
        func balances(_ values: String) throws -> [Double?] {
            let preamble = [names, values] + [String](repeating: ";;;;;;;;;", count: 7) + Array(Self.preamble().dropFirst(9))
            return try Self.parse(.belfius, preamble + Self.belfiusRows).rows.map(\.balance)
        }
        #expect(try balances(";;;;;;;;;") == [1254.56, 1234.56])
        #expect(try balances(";31/12/2025;;;;;;;;") == [nil, nil])
    }

    // MARK: - Files without the column names (A03-16)

    /// A French export, or another bank's file, is refused with the reason, not imported as nothing.
    @Test func aFileOfAnotherLanguageOrBankIsRefused() async throws {
        let french =
            "Numéro de compte;Nom du compte;Compte partie adverse;Numéro du mouvement;Date comptable;Date valeur;"
            + "Montant;Devise;Libellés;Détails du mouvement;Message\n"
            + "BE68539007547034;Tor;;1;05/01/2026;05/01/2026;-12,50;EUR;Achat;Shop;"
        let live = try Live([])
        let dutch = { (bank: String) in
            "This is not a Dutch \(bank) export: the row with its column names was not found. Check the chosen bank."
                + " For an export in another language, export it again in Dutch or use a custom CSV setup."
        }
        for bank in ["ING", "BNP Paribas Fortis"] {
            await #expect(throws: ImportStreamFailure(detail: dutch(bank))) {
                _ = try await Self.book(live, bank == "ING" ? bank : "BNP", [french])
            }
        }
        for (bank, lines) in [
            (BankAdapters.Bank.belfius, [french]), (.wise, [Self.revolutHeader, "Topup,Current,a,b,c,1,0,EUR,COMPLETED,1"]),
            (.revolut, [Self.wiseHeader, Self.wise("W-1", "OUT", source: "1.00,EUR", target: "1.00,EUR")]),
        ] {
            #expect(throws: StatementImportError.self) { try Self.parse(bank, lines) }
        }
    }

    /// A statement with the column names and no rows, and an empty file, stay an import of nothing.
    @Test func anEmptyStatementIsNoError() throws {
        let headers: [(BankAdapters.Bank, String)] = [
            (.ing, "Rekeningnummer;Naam van de rekening;Rekening tegenpartij;Omzetnummer;Boekingsdatum"),
            (.bnp, "Volgnummer;Uitvoeringsdatum;Valutadatum;Bedrag;Valuta rekening"),
            (.belfius, (Self.preamble() + [Self.belfiusHeader]).joined(separator: "\n")),
            (.revolut, Self.revolutHeader), (.wise, Self.wiseHeader),
        ]
        for (bank, header) in headers {
            #expect(try Self.parse(bank, [header]).rows.isEmpty)
            #expect(try Self.parse(bank, [""]).rows.isEmpty)
        }
    }

    /// A Belfius file saved again without its first lines keeps every row, with or without the
    /// column names.
    @Test func aBelfiusFileWithoutItsFirstLinesKeepsItsRows() throws {
        #expect(try Self.parse(.belfius, Self.belfiusRows).rows.map(\.amount) == [-10, -20])
        #expect(try Self.parse(.belfius, Array(Self.belfiusRows.dropFirst())).rows.map(\.amount) == [-10, -20])
    }

    // MARK: - Custom column names (A03-15)

    /// Spaces around the column names do not hide the columns, whichever side has them.
    @Test(arguments: ["Date, Description, Amount", "Date,\" Description\",\" Amount \""])
    func aSpaceInTheHeaderDoesNotHideAColumn(header: String) async throws {
        let live = try Live([AstraReport4BackendTests.recipients, AstraReport4BackendTests.account(1)])
        let file = ImportFile(
            name: "statement.csv", data: Data("\(header)\n2026-01-05, Seeded, -12.50".utf8), mimeType: "text/csv")
        var config = BugSweepBankImportTests.config
        config.recipientColumn = "Description"
        let outcome = try await BugSweepBankImportTests.service(live)
            .importCustom(file: file, bankName: "Account 1", config: config)
        guard case .completed(let result) = outcome else {
            Issue.record("the import waited for review")
            return
        }
        #expect(result.imported == 1)
        #expect(try await Self.balance(live, "Account 1") == -12.5)
    }

    /// A tab is a separator before it is a space: empty and quoted cells of such a file stay in place.
    @Test func aTabSeparatedFileKeepsItsEmptyCells() throws {
        let config = CustomBankParserConfig(
            dateFormat: "%Y-%m-%d", separator: "\t",
            columns: .init(date: "Date", recipient: "Payee", amount: "Amount", memo: "Memo"))
        let file = "Memo\tDate\t\"Payee\"\tAmount\n\t2026-01-05\t\"Shop\"\t-5.00\n\" a \"\t2026-01-06\tShop\t-6.00"
        let parsed = try BankAdapters.parse(custom: config, Array(file.utf8))
        #expect(parsed.rows.map(\.amount) == [-5, -6])
        #expect(parsed.rows.map(\.recipient) == ["Shop", "Shop"])
        #expect(parsed.skipped == 0)
    }

    // MARK: - Payees with an ampersand (A03-18)

    @Test(arguments: [
        ("C & A", "C&A"), ("H & M GENT", "GENT H&M"), ("H&M Gent", "GENT H&M"), ("H. & M.", "H&M"),
        ("A & B & C", "A&B&C"), ("Q 8", "8 Q"), ("John F Doe", "DOE JOHN"), ("J K", "J K"),
        ("Marks & Spencer", "& MARKS SPENCER"), ("R&D & IT", "& IT R&D"), ("&", "&"),
    ])
    func payeesOfTwoLettersKeepTheirName(name: String, form: String) {
        #expect(RecipientText.normalizeForMatching(name) == form)
    }

    /// Two shops whose names are single letters are two payees, and only the first is known to the
    /// second import.
    @Test func twoShopsOfSingleLettersAreTwoPayees() async throws {
        let live = try Live([])
        let first = [Self.kbcHeader, Self.kbc("05/01/2026", "-20,00", "80,00", payee: "C & A GENT")]
        #expect(try await Self.book(live, "KBC", first).imported == 1)
        #expect(
            try await Self.book(
                live, "KBC",
                [
                    Self.kbcHeader, Self.kbc("07/01/2026", "-5,00", "25,05", payee: "C&A Gent"),
                    Self.kbc("06/01/2026", "-49,95", "30,05", payee: "H & M GENT"),
                ]
            ).imported == 2)
        let booked = try await live.database.run { session throws in
            try session.rows(
                "SELECT r.name || ' ' || t.amount AS v FROM transactions t JOIN recipients r ON r.id = t.recipient_id"
                    + " ORDER BY t.date"
            ).map { try $0.text("v") }
        }
        #expect(booked == ["C & A GENT -20.0000", "H & M GENT -49.9500", "C & A GENT -5.0000"])
    }

    /// The start of the app stores the payees of earlier versions under their new form, once. A
    /// payee whose new form is taken stays apart, and a form of another origin is left alone.
    @Test func storedPayeesGetTheirNewFormOnce() throws {
        let file = try ParityTests.migratedDatabase(seed: [
            "INSERT INTO recipients (id, name, normalized_name, is_active) VALUES (1, 'C & A', '&', 1),"
                + " (2, 'H & M GENT', '& GENT', 1), (3, 'H&M Gent', 'GENT H&M', 1), (4, 'Q 8', 'FUEL', 1),"
                + " (5, 'Seeded', 'SEEDED', 1)"
        ])
        func start() throws -> [String] {
            let applied = try DatabaseFile.Operations().migrate(
                databaseFile: file.path, migrationsDirectory: PersistenceTests.migrations.path)
            #expect(applied.isEmpty)
            return try MigrationRunner.open(file.path).rows("SELECT normalized_name AS v FROM recipients ORDER BY id")
                .map { try $0.text("v") }
        }
        #expect(try start() == ["C&A", "& GENT", "GENT H&M", "FUEL", "SEEDED"])
        try MigrationRunner.open(file.path).execute("UPDATE recipients SET normalized_name = '&' WHERE id = 1")
        #expect(try start().first == "&")
    }
}

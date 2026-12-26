import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Regression tests for Astra report 12 (2026-12-15, audited commit 034f0d4d3), each finding named
/// by its number. The statements and rows are synthetic.
@Suite struct AstraReport12Tests {
    typealias R4 = AstraReport4BackendTests
    typealias Live = AstraReport4BackendTests.Live

    static func day(_ text: String) throws -> Int { try #require(BankImportText.dayMonthYear(text)) }

    // MARK: - KBC (1, 2)

    static let kbcHeader =
        "Rekeningnummer;Rubrieknaam;Naam;Munt;Afschriftnummer;Datum;Omschrijving;Valuta;Bedrag;Saldo;credit;debet;"
        + "rekeningnummer tegenpartij;BIC tegenpartij;Naam tegenpartij;Adres tegenpartij;"
        + "gestructureerde mededeling;Vrije mededeling"

    static func kbcRow(date: String = "05/01/2026", description: String = "OK", free: String = "") -> String {
        "BE68539007547034;;Tester;EUR;1;\(date);\(description);05/01/2026;-12,50;87,50;;-12,50;"
            + "BE71096123456769;GKCCBEBB;Shop;Street 1;;\(free)"
    }

    /// Finding 1: a KBC statement has Belfius-shaped rows (a Belgian account number, more than 12
    /// fields) but is detected as KBC, and the detected parser reads its rows.
    @Test func aKbcStatementIsNotDetectedAsBelfius() throws {
        let file = [Self.kbcHeader, Self.kbcRow()].joined(separator: "\r\n")
        #expect(BankAdapters.detectAll(file) == [.kbc])
        let bank = try #require(BankAdapters.detect(file))
        #expect(try BankAdapters.parse(bank, Array(file.utf8)).rows.map(\.amount) == [-12.5])
        // A Belfius statement stays Belfius, with and without its balance line.
        let belfius = "BE68539007547034;05/01/2026;1;1;;Shop;;;OK;05/01/2026;-12,50;EUR;;;"
        #expect(BankAdapters.detectAll("Rekening;Boekingsdatum\n\(belfius)") == [.belfius])
        #expect(BankAdapters.detectAll("Laatste saldo;10,00 EUR\n\(belfius)") == [.belfius])
    }

    /// Finding 2: a payment whose text names a header column is a transaction; one that cannot be
    /// read is counted as skipped, not dropped in silence.
    @Test func aKbcPaymentNamingAHeaderColumnIsKept() throws {
        func parse(_ rows: String...) throws -> ParsedBankTransactions {
            try BankAdapters.parse(.kbc, Array(([Self.kbcHeader] + rows).joined(separator: "\n").utf8))
        }
        let kept = try parse(
            Self.kbcRow(description: "Vrije Mededeling: Shop"), Self.kbcRow(free: "Vrije Mededeling"), Self.kbcRow())
        #expect(kept.rows.count == 3)
        #expect(kept.skipped == 0)
        let unreadable = try parse(Self.kbcRow(date: "99/99/2026", description: "Vrije Mededeling: Shop"))
        #expect(unreadable.rows.isEmpty)
        #expect(unreadable.skipped == 1)
        // The capitalised header of older exports is still a header.
        let older = [Self.kbcHeader.replacingOccurrences(of: "Vrije mededeling", with: "Vrije Mededeling")
            .replacingOccurrences(of: "Rekeningnummer;", with: "Rekening;"), Self.kbcRow()].joined(separator: "\n")
        let parsed = try BankAdapters.parse(.kbc, Array(older.utf8))
        #expect(parsed.rows.count == 1)
        #expect(parsed.skipped == 0)
    }

    // MARK: - Wise (3)

    static func wise(
        direction: String = "OUT", source: (String, String), target: (String, String)
    ) throws -> ParsedBankTransactions {
        let file = """
            ID,Status,Direction,Created on,Finished on,Source name,Source amount (after fees),Source currency,\
            Target name,Target amount (after fees),Target currency,Exchange rate
            T1,COMPLETED,\(direction),2026-01-05 10:00:00,2026-01-05 10:00:00,Me,\(source.0),\(source.1),\
            Shop,\(target.0),\(target.1),1.2
            """
        return try BankAdapters.parse(.wise, Array(file.utf8))
    }

    /// Finding 3: an amount is never booked in the other side's currency.
    @Test func aWiseAmountKeepsItsOwnCurrency() throws {
        // The EUR amount that left the account is missing: 120 USD is not 120 EUR.
        for parsed in [
            try Self.wise(source: ("", "EUR"), target: ("120", "USD")),
            try Self.wise(source: ("100", ""), target: ("120", "USD")),
            try Self.wise(direction: "IN", source: ("100", "EUR"), target: ("", "USD")),
        ] {
            #expect(parsed.rows.isEmpty)
            #expect(parsed.skipped == 1)
            #expect(parsed.excluded == 0)
        }
        func booked(_ parsed: ParsedBankTransactions) -> String {
            parsed.rows.map { "\($0.amount) \($0.currency ?? "-") \($0.bankAccount)" }.joined()
        }
        #expect(booked(try Self.wise(source: ("100", "EUR"), target: ("120", "USD"))) == "-100.0 EUR WISE EUR")
        // One side stands in for the other where both are in one currency, or only one is named.
        #expect(booked(try Self.wise(source: ("", "EUR"), target: ("120", "EUR"))) == "-120.0 EUR WISE EUR")
        #expect(booked(try Self.wise(source: ("", ""), target: ("120", "USD"))) == "-120.0 USD WISE USD")
        #expect(booked(try Self.wise(source: ("120", ""), target: ("120", "USD"))) == "-120.0 USD WISE USD")
    }

    // MARK: - Belfius (4)

    static func belfius(_ rows: [(date: String, statement: Int, transaction: Int, amount: String)]) throws -> [Double?] {
        let preamble = (1...13).map { $0 == 10 ? "Laatste saldo;120,00 EUR" : "Header \($0);" }
        let lines = rows.map {
            "BE68539007547034;\($0.date);\($0.statement);\($0.transaction);;Shop;;;Text;\($0.date);\($0.amount);EUR;;;"
        }
        return try BankAdapters.parse(.belfius, Array((preamble + lines).joined(separator: "\n").utf8)).rows.map(\.balance)
    }

    /// Finding 4: statement numbers restart each year, so the walk back orders by year first. The
    /// rows come out oldest first, whichever way the file runs.
    @Test func belfiusBalancesCrossAStatementNumberReset() throws {
        #expect(
            try Self.belfius([("31/12/2025", 99, 1, "10,00"), ("01/01/2026", 1, 1, "20,00")]) == [100, 120])
        #expect(
            try Self.belfius([("01/01/2026", 1, 1, "20,00"), ("31/12/2025", 99, 1, "10,00")]) == [100, 120])
        // Numbers that carry on over the new year, and a day booked late, keep the statement order.
        #expect(
            try Self.belfius([
                ("30/12/2025", 7, 1, "10,00"), ("02/01/2026", 8, 1, "20,00"), ("31/12/2025", 8, 2, "5,00"),
            ]) == [95, 115, 120])
        // A statement that straddles the new year stays in one piece on either side of the reset.
        #expect(
            try Self.belfius([
                ("30/12/2025", 52, 1, "10,00"), ("31/12/2025", 1, 1, "20,00"), ("02/01/2026", 1, 2, "5,00"),
            ]) == [95, 115, 120])
        #expect(
            try Self.belfius([
                ("30/12/2025", 52, 1, "10,00"), ("01/01/2026", 52, 2, "20,00"), ("02/01/2026", 1, 1, "5,00"),
            ]) == [95, 115, 120])
        // The new year reaching the old year's last number again is no straddling statement.
        #expect(
            try Self.belfius([
                ("31/12/2025", 2, 1, "10,00"), ("05/03/2026", 1, 1, "20,00"), ("05/03/2026", 2, 1, "5,00"),
            ]) == [95, 115, 120])
    }

    // MARK: - Vision CSV (5)

    /// Finding 5: detection ignores the case of the header, so the parser does too.
    @Test func aVisionCsvKeepsItsCurrencyWhateverTheHeaderCase() throws {
        for header in [
            "Date,Bank Account,Recipient,Memo,Amount,currency", "date,bank account,recipient,memo,amount,CURRENCY",
        ] {
            let file = "\(header)\n2026-01-05,Main,Shop,Lunch,-12.50,USD\n"
            #expect(BankAdapters.detect(file) == .vision)
            let parsed = try BankAdapters.parse(.vision, Array(file.utf8))
            #expect(parsed.rows.map(\.currency) == ["USD"])
            #expect(parsed.rows.map(\.amount) == [-12.5])
            #expect(parsed.rows.map(\.bankAccount) == ["MAIN"])
        }
    }

    // MARK: - Trades (7)

    static func rate(_ day: String, _ rate: String) -> String {
        "INSERT INTO exchange_rates (currency_code, rate_date, rate_to_eur, is_latest, fetched_at, updated_at) VALUES"
            + " ('USD', '\(day)', vision_numeric('\(rate)', 20, 10), 0, \(R4.stamp), \(R4.stamp))"
    }

    /// Finding 7: a trade moved to another day takes that day's stored rate; with none stored the
    /// old day's rate is cleared, and a rate sent with the date is kept.
    @Test func movingATradeTakesTheNewDaysRate() async throws {
        let live = try Live([
            R4.stock, Self.rate("2026-01-05", "0.9"), Self.rate("2026-02-05", "0.8"),
            R4.trade(
                id: 1, type: "buy", date: "2026-01-05", amount: "100", units: "10", price: "10", currency: "USD",
                fx: "0.9"),
        ])
        func patched(_ body: String) async throws -> Double? {
            let (status, _) = try await live.send(.patch, "/api/investments/transactions/1", body)
            #expect(status == 200)
            return try await live.text("SELECT fx_rate_to_eur AS v FROM portfolio_transactions WHERE id = 1")
                .flatMap(Double.init)
        }
        #expect(try await patched(#"{"date":"2026-02-05"}"#) == 0.8)
        #expect(try await patched(#"{"date":"2026-02-06","fx_rate_to_eur":0.85}"#) == 0.85)
        #expect(try await patched(#"{"date":"2026-02-06","note":"same day"}"#) == 0.8)
        #expect(try await patched(#"{"date":"2026-06-01"}"#) == nil)
    }

    // MARK: - Settings and duplicates (10, 11)

    static func transactionsService(_ live: Live) -> BackendTransactionsService {
        BackendTransactionsService(
            dependencies: InProcessBackend.AppDependencies(
                database: live.database, fetcher: ParityTests.StubFetcher(stubs: [:])))
    }

    /// Finding 10 (report 9 #6): one save is one write, so it succeeds and can be repeated on the
    /// value it answered.
    @Test func savingASettingTwiceReportsNoConflict() async throws {
        let live = try Live([])
        let service = Self.transactionsService(live)
        let key = TransactionColumnVisibility.settingKey
        var expected = JSONValue.object(["exists": .bool(false)])
        for shown in [true, false] {
            let value = JSONValue.object(["memo": .bool(shown)])
            let saved = try await service.saveSetting(key: key, value: value, expected: expected)
            #expect(saved.value == value)
            expected = .object(["exists": .bool(true), "value": saved.value])
        }
    }

    /// Finding 11 (report 9 #17): the backend's duplicate refusal reaches the form as the conflict
    /// that offers "Add anyway", and the confirmed duplicate is stored.
    @Test func aDuplicateIsAConflictTheFormCanConfirm() async throws {
        let live = try Live([R4.recipients, R4.account(1)])
        let service = Self.transactionsService(live)
        func body(_ allow: Bool?) throws -> OpenAPI.TransactionCreate {
            OpenAPI.TransactionCreate(
                transactionDate: try #require(CalendarDay("2026-01-05")), accountId: 1, recipientId: 1, memo: "Lunch",
                amount: -10, currency: .eur, allowDuplicate: allow)
        }
        _ = try await service.createTransaction(try body(nil))
        await #expect {
            _ = try await service.createTransaction(try body(nil))
        } throws: { error in
            if case .conflict? = error as? DomainError { return true }
            return false
        }
        _ = try await service.createTransaction(try body(true))
        #expect(try await live.count("SELECT count(*) AS n FROM transactions") == 2)
    }

    // MARK: - Custom parser named like a bank (14)

    /// Finding 14: a custom parser's own setup is used whatever its name.
    @Test func aCustomParserNamedLikeABankUsesItsSetup() async throws {
        let live = try Live([])
        let csv = "When|Who|How much\n2026-01-05|Shop|-12.50\n"
        let config = CustomBankParserConfig(
            bankName: "KBC", dateFormat: "%Y-%m-%d", separator: "|", encoding: "utf-8", numberFormat: .string("auto"),
            columns: .init(date: "When", recipient: "Who", amount: "How much"))
        let staged = try await live.database.run { session in
            let batch = try ImportUploadsArea.createBatch(
                session, adapterName: "KBC", filename: "a.csv", sizeBytes: csv.utf8.count, customConfig: config)
            return try ImportUploadsArea.stageBatch(
                session, batchId: batch, file: .init(originalName: "a.csv", mimetype: "text/csv", bytes: Array(csv.utf8)), adapterName: "KBC", customConfig: config,
                onProgress: nil
            ).rowsTotal
        }
        #expect(staged == 1)
        #expect(try await live.text("SELECT amount AS v FROM import_staging_rows") == "-12.5000")
    }

    // MARK: - Splits (15, 16)

    /// Finding 15: a whole amount past the cents is split as it is stored.
    @Test func bulkFullSplitTakesAnAmountPastTheCents() async throws {
        let live = try Live([
            R4.recipients, R4.account(1), R4.transaction(id: 1, date: "2026-01-05", amount: "-10"),
            R4.transaction(id: 2, date: "2026-01-06", amount: "-1.006"),
            R4.transaction(id: 3, date: "2026-01-07", amount: "-0.004"),
        ])
        let (status, data) = try await live.send(
            .post, "/api/splits/bulk", #"{"transaction_ids":[1,2,3],"recipient_id":2,"mode":"full"}"#)
        #expect(status == 201)
        #expect(data?.objectValue?["split"]?.wireNumber == 2)
        #expect(data?.objectValue?["skipped_zero_amount"]?.wireNumber == 1)
        #expect(try await live.text("SELECT amount AS v FROM transaction_splits WHERE transaction_id = 1") == "10.0000")
        #expect(try await live.text("SELECT amount AS v FROM transaction_splits WHERE transaction_id = 2") == "1.0060")
    }

    /// Findings 6 and 16 (audit-102 #4 and #9): a split transaction refuses another currency and
    /// an amount below its splits with a 400, repayments included, and nothing moves.
    @Test func aSplitTransactionKeepsItsCurrencyAndCoversItsSplits() async throws {
        let live = try Live([
            R4.recipients, R4.account(1), R4.transaction(id: 1, date: "2026-01-05", amount: "-100"),
            "INSERT INTO transaction_splits (id, transaction_id, recipient_id, amount, created_at) VALUES"
                + " (1, 1, 2, vision_numeric('80', 18, 4), \(R4.stamp))",
            "INSERT INTO split_payments (split_id, amount, paid_at, created_at) VALUES"
                + " (1, vision_numeric('30', 18, 4), '2026-01-06', \(R4.stamp))",
        ])
        #expect(try await live.send(.patch, "/api/transactions/1", #"{"currency":"USD"}"#).0 == 400)
        #expect(try await live.send(.patch, "/api/transactions/1", #"{"amount":-20}"#).0 == 400)
        #expect(
            try await live.text("SELECT amount || ' ' || currency AS v FROM transactions WHERE id = 1") == "-100.0000 EUR")
    }

    // MARK: - Rebalance (17)

    /// Finding 17: rounding never turns a purchase negative, and the parts still sum to the cash.
    @Test func rebalancePurchasesAreNeverNegative() throws {
        let sleeves = ["a", "b", "c", "d", "e"]
        for cents in 1...12 {
            let cash = Double(cents) / 100
            let parts = try CrossWorkspaceAnalytics.rebalanceDeployment(
                actualValues: [], targetWeights: sleeves.map { ($0, 0.2) }, availableCash: cash)
            #expect(parts.allSatisfy { $0.1 >= 0 }, "\(cash): \(parts)")
            #expect(parts.reduce(0) { $0 + Int(($1.1 * 100).rounded()) } == cents, "\(cash): \(parts)")
        }
    }
}

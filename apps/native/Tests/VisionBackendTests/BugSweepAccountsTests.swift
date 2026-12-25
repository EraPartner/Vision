import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Regression tests for the accounts part of the Swift bug sweep (A02 findings, A03-19, A10-7),
/// each against a freshly migrated database.
@Suite struct BugSweepAccountsTests {
    static let stamp = AstraReport4BackendTests.stamp

    static func account(
        _ id: Int, name: String? = nil, type: String = "checking", currency: String = "EUR", inNetWorth: Bool = true
    ) -> String {
        "INSERT INTO accounts (id, name, currency, type, in_net_worth, created_at, updated_at, import_identity) VALUES"
            + " (\(id), '\(name ?? "Account \(id)")', '\(currency)', '\(type)', \(inNetWorth ? 1 : 0), \(stamp), \(stamp),"
            + " '00000000-0000-4000-8000-00000000000\(id)')"
    }

    static func transaction(
        _ id: Int, _ date: String, _ amount: String, account: Int = 1, currency: String = "EUR", category: Int? = nil
    ) -> String {
        "INSERT INTO transactions (id, date, amount, currency, recipient_id, account_id, category_id, is_active,"
            + " is_transfer, created_at, updated_at) VALUES (\(id), '\(date)', vision_numeric('\(amount)', 18, 4),"
            + " '\(currency)', 1, \(account), \(category.map(String.init) ?? "NULL"), 1, 0, \(stamp), \(stamp))"
    }

    static func rate(_ currency: String, _ day: String, _ rate: String, latest: Bool = false) -> String {
        "INSERT INTO exchange_rates (currency_code, rate_date, rate_to_eur, is_latest) VALUES"
            + " ('\(currency)', '\(day)', vision_numeric('\(rate)', 20, 10), \(latest ? 1 : 0))"
    }

    /// A database whose clock stands at noon (Brussels) of `day`.
    static func database(_ seed: [String], today day: String) throws -> BackendDatabase {
        let file = try ParityTests.migratedDatabase(seed: [AstraReport4BackendTests.recipients] + seed)
        let instant = try #require(Instant("\(day)T11:00:00.000Z"))
        let ms = Int64(instant.date.timeIntervalSince1970 * 1000)
        return BackendDatabase(
            path: file.path, time: ParityTests.recorderTime, wall: { SQLTimestamps.Instant(ms: ms) },
            attachmentsDirectory: file.deletingLastPathComponent().path + "/attachments")
    }

    static func id(_ value: Int) -> AccountID { AccountID(rawValue: value) }

    /// The computed balance of an account in one currency.
    static func balance(_ session: BackendSession, _ account: Int, _ currency: String = "EUR") throws -> Double? {
        try AccountsArea.currentBalanceParts(session, id: id(account)).first { $0.currency == currency }?.balance.toNumber
    }

    static func texts(_ session: BackendSession, _ sql: String) throws -> [String?] {
        try session.rows(sql).map { try $0.optionalText("v") }
    }

    // MARK: - A03-19 and A02-7: imports after a merge

    /// A custom bank file for the account label `label`, through the one-shot import.
    static func importBank(
        _ session: BackendSession, label: String, rows: [String]
    ) throws -> ImportUploadsArea.PipelineResult {
        var config = CustomBankParserConfig(
            columns: CustomBankParserConfig.Columns(date: "Date", recipient: "Payee", amount: "Amount", memo: "Memo"))
        config.bankName = label
        config.dateFormat = "%Y-%m-%d"
        let file = ImportUploadsArea.UploadedFile(
            originalName: "bank.csv", mimetype: "text/csv",
            bytes: Array((["Date,Payee,Amount,Memo"] + rows).joined(separator: "\n").utf8))
        return try ImportUploadsArea.runPipeline(
            session, file: file, adapterName: label, customConfig: config, filename: "bank.csv",
            size: file.bytes.count, onProgress: nil)
    }

    /// A03-19: the file of a merged account keeps landing on the account it was merged into,
    /// also after that one is merged on or renamed, and no second account appears.
    @Test func aMergedBankLabelStaysWithTheSurvivor() async throws {
        let label = "BE68539007547034"
        let database = try Self.database(
            [Self.account(1, name: "Belfius checking"), Self.account(2, name: "Household")], today: "2026-06-15")
        try await database.run { session in
            let first = try Self.importBank(session, label: label, rows: ["2026-05-02,Seeded,-10.00,one"])
            #expect(first.imported == 1)
            let minted = try #require(try session.row("SELECT id FROM accounts WHERE name = ?", [.text(label)]))
            _ = try AccountsArea.merge(session, target: Self.id(1), sources: [try minted.integerId("id")])

            let rows = ["2026-05-02,Seeded,-10.00,one", "2026-06-02,Seeded,-20.00,two"]
            let second = try Self.importBank(session, label: label, rows: rows)
            #expect(second.imported == 1)
            #expect(second.duplicates == 1)
            #expect(try Self.texts(session, "SELECT name AS v FROM accounts ORDER BY id") == ["Belfius checking", "Household"])
            #expect(try Self.balance(session, 1) == -30)

            // The review of a file with an unknown payee announces no new account.
            let parked = try Self.importBank(session, label: " \(label.lowercased()) ", rows: ["2026-06-03,Somebody new,-1.00,x"])
            #expect(parked.requiresReview)
            let preview = try ImportReviewArea.preview(session, batch: parked.batchId).data.decode(ImportPreview.self)
            let accounts = try #require(try AccountsArea.list(session, active: nil, page: nil).data["items"])
                .decode([OpenAPI.Account].self)
            let entries = ImportAccountDisclosure.entries(
                rows: preview.rows, accounts: accounts, knownLabels: preview.knownAccountLabels ?? [])
            #expect(entries.map(\.isNew) == [false])

            // Merged on, then renamed: both the first label and the old name are still known.
            _ = try AccountsArea.merge(session, target: Self.id(2), sources: [1])
            var patch = AccountPatch()
            patch.name = "Family"
            _ = try AccountsArea.update(session, id: Self.id(2), try AccountsArea.sanitize(patch))
            for name in [label, "belfius checking", "Household"] {
                let result = try Self.importBank(session, label: name, rows: ["2026-06-04,Seeded,-1.00,\(name)"])
                #expect(result.imported == 1)
            }
            #expect(try Self.texts(session, "SELECT name AS v FROM accounts ORDER BY id") == ["Family"])
            #expect(try Self.balance(session, 2) == -33)
        }
    }

    /// An account that has the label as its own name wins over a stored label.
    @Test func anAccountsOwnNameWinsOverAStoredLabel() async throws {
        let database = try Self.database([Self.account(1, name: "Old bank"), Self.account(2, name: "Main")], today: "2026-06-15")
        try await database.run { session in
            _ = try AccountsArea.merge(session, target: Self.id(2), sources: [1])
            let created = try AccountsArea.create(
                session, try AccountsArea.sanitize(OpenAPI.AccountCreate(name: "Old bank", currency: .eur)))
            let id = try #require(created.data["id"]?.intValue)
            _ = try Self.importBank(session, label: "Old bank", rows: ["2026-06-02,Seeded,-20.00,two"])
            #expect(try Self.balance(session, id) == -20)
            #expect(try Self.balance(session, 2) == nil)
        }
    }

    /// A broker file with one row per `rows` entry, imported into `account` and committed from its
    /// review.
    static func importBroker(
        _ session: BackendSession, account: Int, rows: [String]
    ) throws -> (imported: Int, duplicates: Int, errors: Int) {
        let built = try PortfolioImportUploadsArea.buildConfig(
            PortfolioImportUploadsArea.fields([
                ("date_column", "Date"), ("type_column", "Type"), ("symbol_column", "Symbol"),
                ("amount_column", "Amount"), ("note_column", "Note"), ("default_asset_class", "stock"),
            ]))
        let file = ImportUploadsArea.UploadedFile(
            originalName: "broker.csv", mimetype: "text/csv",
            bytes: Array((["Date,Type,Symbol,Amount,Note"] + rows).joined(separator: "\n").utf8))
        let staged = try PortfolioImportUploadsArea.runPipeline(
            session, file: file, built: built, isBrokerage: true, accountId: account)
        return try PortfolioImportCommitArea.commitReviewedPortfolioImport(session, staged.batchId, account)
    }

    /// A02-7: an overlapping broker file imported into the survivor adds only its new rows.
    @Test func aMergedBrokersCashIsNotImportedTwice() async throws {
        let database = try Self.database(
            [Self.account(1, type: "brokerage"), Self.account(2, type: "brokerage"), Self.account(3, type: "brokerage")],
            today: "2026-06-15")
        try await database.run { session in
            let deposit = "2026-03-02,deposit,,1000,first"
            #expect(try Self.importBroker(session, account: 2, rows: [deposit]).imported == 1)
            _ = try AccountsArea.merge(session, target: Self.id(1), sources: [2])
            let again = try Self.importBroker(session, account: 1, rows: [deposit, "2026-04-02,deposit,,50,second"])
            #expect(again.imported == 1)
            #expect(again.duplicates == 1)
            #expect(try Self.balance(session, 1) == 1050)
            // The identities move on with the next merge.
            _ = try AccountsArea.merge(session, target: Self.id(3), sources: [1])
            let third = try Self.importBroker(session, account: 3, rows: [deposit, "2026-04-02,deposit,,50,second"])
            #expect(third.imported == 0)
            #expect(try Self.balance(session, 3) == 1050)
        }
    }

    // MARK: - A02-2: a second opening balance

    /// The balance typed in Set opening balance is the balance shown, also when the anchor moves
    /// to a day that already has transactions; what hangs on the anchor moves along.
    @Test func aSecondOpeningBalanceShowsTheTypedAmount() async throws {
        let database = try Self.database([Self.account(1)], today: "2026-01-20")
        try await database.run { session in
            func open(_ balance: Double, _ day: String) throws {
                _ = try AccountsArea.openingBalance(session, id: Self.id(1), balance: balance, day: day, currency: "EUR")
            }
            try open(100, "2026-01-10")
            for (amount, row) in [("-20", 11), ("-10", 12)] {
                try session.write(Self.transaction(row, "2026-01-20", amount), [])
            }
            try session.write("UPDATE transactions SET comment = 'counted' WHERE transfer_source = 'opening'", [])
            #expect(try Self.balance(session, 1) == 70)

            try open(75, "2026-01-20")
            #expect(try Self.balance(session, 1) == 75)
            #expect(try Self.texts(session, "SELECT comment AS v FROM transactions WHERE transfer_source = 'opening'") == ["counted"])
            #expect(try Self.texts(session, "SELECT CAST(COUNT(*) AS TEXT) AS v FROM transactions") == ["3"])

            // Before the activity the anchor is changed in place, and the rows count on top of it.
            try open(120, "2026-01-05")
            #expect(try Self.balance(session, 1) == 90)
            let anchor = try #require(try AccountsArea.openingAnchor(session, id: Self.id(1), currency: .eur))
            #expect(anchor.balance == 120)
            #expect(anchor.balanceDate.description == "2026-01-05")
        }
    }

    // MARK: - A02-1 and A02-11: the ledger's daily rates

    /// One ECB history document: euros to dollars per day, written as the ECB does.
    static func feed(_ days: [(String, String)]) -> FxBackfillParityTests.ScriptedAnswer {
        .response(
            status: 200,
            body: days.map { "<Cube time='\($0.0)'><Cube currency='USD' rate='\($0.1)'/></Cube>" }.joined())
    }

    static func rates(
        _ database: BackendDatabase, recent: [(String, String)], full: [(String, String)]
    ) -> (FxBackfill.Deps, FxBackfillParityTests.ScriptedFetcher) {
        let fetcher = FxBackfillParityTests.ScriptedFetcher(answers: [
            FxBackfill.history90dUrl: feed(recent), FxBackfill.historyFullUrl: feed(full),
        ])
        let scenario = FxBackfillParityTests.Scenario()
        scenario.flag.withLock { $0 = true }
        return (FxBackfillParityTests.deps(database, fetcher, scenario), fetcher)
    }

    static func liquid(_ session: BackendSession, on day: String) throws -> Double? {
        try NetWorthSeries.build(session, target: "EUR", liveInvestments: nil)["snapshots"]?.arrayValue?
            .first { $0["date"]?.stringValue == day }?["liquid"]?.doubleValue
    }

    /// A02-1: a dollar row from before the first stored rate counts at the rate of its own day,
    /// and the days after it at theirs. The large history file is read once.
    @Test func anOldForeignRowIsConvertedAtTheRateOfItsDay() async throws {
        let database = try Self.database(
            [
                Self.account(1, currency: "USD"), Self.transaction(1, "2022-09-28", "-100", currency: "USD"),
                Self.rate("USD", "2026-06-15", "0.85", latest: true),
            ], today: "2026-06-15")
        let (deps, fetcher) = Self.rates(
            database, recent: [("2026-06-12", "1.25")],
            full: [("2022-09-28", "0.8"), ("2022-09-29", "1"), ("2021-01-04", "2")])
        #expect(try await database.run { try Self.liquid($0, on: "2022-09-28") } == -85)
        try await FxBackfill.bringUpToDate(state: FxHistoricalCache(), deps: deps)
        try await database.run { session throws in
            #expect(try Self.liquid(session, on: "2022-09-28") == -125)
            #expect(try Self.liquid(session, on: "2022-09-29") == -100)
            #expect(
                try Self.texts(session, "SELECT rate_date AS v FROM exchange_rates ORDER BY rate_date")
                    == ["2022-09-28", "2022-09-29", "2026-06-12", "2026-06-15"])
        }
        try await FxBackfill.bringUpToDate(state: FxHistoricalCache(), deps: deps)
        #expect(fetcher.log.filter { $0 == FxBackfill.historyFullUrl }.count == 1)
    }

    /// A02-1: an import with earlier rows in a foreign currency fetches their rates at once, and
    /// an import within the stored series asks nothing.
    @Test func anImportFetchesTheRatesOfItsDays() async throws {
        let database = try Self.database(
            [Self.account(1, currency: "USD"), Self.transaction(1, "2022-09-28", "-100", currency: "USD")],
            today: "2026-06-15")
        let (deps, fetcher) = Self.rates(database, recent: [("2026-06-12", "1.25")], full: [("2022-09-28", "0.8")])
        let views = MaterializedViewRefresher(database: database, rates: deps)
        try await database.run { LedgerFollowUps.afterImportCommit($0, imported: 1, views: views) }
        var stored: [String?] = []
        for _ in 0..<200 where stored.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
            stored = try await database.run {
                try Self.texts($0, "SELECT rate_to_eur AS v FROM exchange_rates WHERE rate_date = '2022-09-28'")
            }
        }
        #expect(stored == ["1.2500000000"])
        let asked = fetcher.log.count
        #expect(try await FxBackfill.completeLedgerRates(state: FxHistoricalCache(), deps: deps, onlyNew: true) == 0)
        #expect(fetcher.log.count == asked)
    }

    /// A02-11: a past day stored before the ECB published gets that day's rate at the next start,
    /// with the manual trade that was stamped from it. Today's row stays.
    @Test func aStaleRateOfAPastDayIsCorrected() async throws {
        let database = try Self.database(
            [
                Self.account(1, currency: "USD"), Self.transaction(1, "2026-06-10", "100", currency: "USD"),
                Self.rate("USD", "2026-06-10", "0.9"), Self.rate("USD", "2026-06-11", "0.7", latest: true),
                AstraReport4BackendTests.stock,
                AstraReport4BackendTests.trade(
                    id: 1, type: "buy", date: "2026-06-10", amount: "10", units: "1", price: "10", currency: "USD",
                    fx: "0.9"),
                AstraReport4BackendTests.trade(
                    id: 2, type: "buy", date: "2026-06-10", amount: "10", units: "1", price: "10", currency: "USD",
                    fx: "0.95"),
            ], today: "2026-06-11")
        let (deps, _) = Self.rates(database, recent: [("2026-06-10", "1.25"), ("2026-06-11", "1.6")], full: [])
        try await FxBackfill.bringUpToDate(state: FxHistoricalCache(), deps: deps)
        try await database.run { session throws in
            #expect(
                try Self.texts(session, "SELECT rate_to_eur AS v FROM exchange_rates ORDER BY rate_date")
                    == ["0.8000000000", "0.7000000000"])
            #expect(try Self.liquid(session, on: "2026-06-10") == 80)
            #expect(
                try Self.texts(session, "SELECT fx_rate_to_eur AS v FROM portfolio_transactions ORDER BY id")
                    == ["0.8000000000", "0.9500000000"])
        }
    }

    // MARK: - A02-3 and A02-4: closing and reopening

    /// A02-3: closing an emptied account changes no past day, so the month shows no gain; the
    /// closed account is out of every current figure and its chart ends the day before.
    @Test func closingAnAccountKeepsItsPastInNetWorth() async throws {
        let database = try Self.database(
            [
                Self.account(1), Self.account(2), Self.transaction(1, "2026-01-05", "10000"),
                Self.transaction(2, "2026-01-05", "2000", account: 2), Self.transaction(3, "2026-12-03", "-10000"),
                Self.transaction(4, "2026-12-03", "10000", account: 2),
            ], today: "2026-12-04")
        try await database.run { session in
            _ = try AccountsArea.close(session, id: Self.id(1), handling: "adjustment")
            #expect(try Self.liquid(session, on: "2026-12-02") == 12_000)
            let series = try NetWorthSeries.build(session, target: "EUR", liveInvestments: nil)
            #expect(series["monthlyChange"]?.doubleValue == 0)
            #expect(series["current"]?["netWorth"]?.doubleValue == 12_000)
            let banks = try #require(try AggregationsArea.bankBalances(session, target: "EUR").data["data"])
            #expect(banks["accounts"]?.arrayValue?.count == 1)
            #expect(banks["history"]?["Account 1"]?.arrayValue?.last?["date"]?.stringValue == "2026-12-03")
            let rows = try InfoFiguresArea.netWorthByAccount(session, target: "EUR").data["rows"]?.arrayValue
            #expect(rows?.compactMap { $0["accountId"]?.intValue } == [2])
        }
    }

    /// A balance kept at the close leaves net worth on the closing day, in both close paths, and
    /// comes back with the account (A02-4). An excluded account stays excluded.
    @Test func reopeningAnAccountRestoresItsBalance() async throws {
        let database = try Self.database(
            [
                Self.account(1), Self.account(2, inNetWorth: false), Self.transaction(1, "2026-06-01", "5000"),
                Self.transaction(2, "2026-06-01", "70", account: 2),
            ], today: "2026-06-15")
        @Sendable func active(_ value: Bool) -> AccountPatch {
            var patch = AccountPatch()
            patch.isActive = value
            return patch
        }
        try await database.run { session in
            func netCash() throws -> Double? {
                try AccountsArea.accountTotals(session, target: "EUR").data["net_cash"]?["total"]?.doubleValue
            }
            for patched in [false, true] {
                if patched {
                    _ = try AccountsArea.update(session, id: Self.id(1), try AccountsArea.sanitize(active(false)))
                } else {
                    _ = try AccountsArea.close(session, id: Self.id(1), handling: "preserve")
                }
                #expect(try netCash() == 0)
                #expect(try Self.liquid(session, on: "2026-06-14") == 5000)
                #expect(try Self.liquid(session, on: "2026-06-15") == 0)
                for id in [1, 2] {
                    _ = try AccountsArea.update(session, id: Self.id(id), try AccountsArea.sanitize(active(true)))
                }
                #expect(try netCash() == 5000)
                #expect(try Self.liquid(session, on: "2026-06-15") == 5000)
            }
            #expect(
                try Self.texts(session, "SELECT CAST(in_net_worth AS TEXT) AS v FROM accounts ORDER BY id") == ["1", "0"])
        }
    }

    // MARK: - A02-5: tax deductions in euros

    /// Outflows in a foreign currency count in euros at the rate of their day; one without a rate
    /// is left out and named.
    @Test func suggestedDeductionsAreInEuros() async throws {
        let database = try Self.database(
            [
                Self.account(1), "INSERT INTO categories (id, general, detail, name, path_name, updated_at) VALUES"
                    + " (70, 'GIFTS', 'DONATIONS', 'DONATIONS', 'GIFTS/DONATIONS', \(Self.stamp))",
                Self.rate("USD", "2026-03-02", "0.9"), Self.rate("USD", "2026-06-15", "0.5", latest: true),
                Self.transaction(1, "2026-03-02", "-100", category: 70),
                Self.transaction(2, "2026-03-02", "-100", currency: "USD", category: 70),
                Self.transaction(3, "2026-03-02", "-7", currency: "XTS", category: 70),
            ], today: "2026-06-15")
        let answer = try await database.run {
            try DeductionCandidates.deductionCandidates($0, year: 2026).data.decode(TaxDeductionCandidates.self)
        }
        #expect(answer.byDeductionType.map(\.total) == [190])
        #expect(answer.byDeductionType.first?.partnerShares == ["A": 190, "B": 0])
        #expect(answer.unconvertedCount == 1)
        #expect(answer.unconvertedCurrencies == [try #require(CurrencyCode(rawValue: "XTS"))])
    }

    // MARK: - A02-6 and A10-7: the summaries after a merge

    /// The legs a merge releases count in the stored monthly summary without another write.
    @Test func aMergeRefreshesTheSummaries() async throws {
        let database = try Self.database(
            [
                Self.account(1), Self.account(2), Self.transaction(1, "2026-06-01", "-500"),
                Self.transaction(2, "2026-06-01", "500", account: 2),
            ], today: "2026-06-15")
        let views = MaterializedViewRefresher(
            database: database, timing: .init(debounce: .milliseconds(20), maxWait: .milliseconds(50)))
        let followUps = LedgerFollowUps(
            database: database, views: views,
            timing: .init(
                reconcileDebounce: .milliseconds(20), reconcileMaxWait: .milliseconds(50),
                cacheClearDebounce: .milliseconds(20)))
        try await database.run { _ = try TransferReconciliation.reconcile($0) }
        try await views.refresh()
        let stored = "SELECT total_income AS v FROM mv_monthly_summary"
        #expect(try await database.run { try Self.texts($0, stored) } == [])
        let service = BackendAccountsService(database: database, followUps: followUps, caches: BackendResponseCaches())
        _ = try await service.merge(targetId: 1, sourceIds: [2])
        var income: [String?] = []
        for _ in 0..<100 where income.isEmpty {
            try await Task.sleep(for: .milliseconds(20))
            income = try await database.run { try Self.texts($0, stored) }
        }
        #expect(income == ["500.0000"])
    }

    // MARK: - A02-8: closed accounts take no balance

    @Test func aClosedAccountTakesNoNewBalance() async throws {
        let database = try Self.database(
            [
                Self.account(1), Self.account(2), Self.transaction(1, "2026-06-01", "10"),
                Self.transaction(2, "2026-06-01", "5000", account: 2),
            ], today: "2026-06-15")
        try await database.run { session in
            _ = try AccountsArea.setStatementBalance(session, id: Self.id(1), currency: "EUR", balance: 12, date: "2026-06-10")
            _ = try AccountsArea.close(session, id: Self.id(1), handling: "preserve")
            func refused(_ write: () throws -> HandlerResult) {
                #expect {
                    _ = try write()
                } throws: { error in
                    (error as? BackendHTTPError)?.message == "Reopen the account before changing its ledger balance"
                }
            }
            refused {
                try AccountsArea.openingBalance(session, id: Self.id(1), balance: 3, day: "2026-06-15", currency: "EUR")
            }
            refused { try AccountsArea.reconcile(session, id: Self.id(1), mode: "adjustment", currency: "EUR") }
            refused { try AccountsArea.merge(session, target: Self.id(1), sources: [2]) }
            #expect(try Self.balance(session, 1) == 10)
            #expect(try Self.balance(session, 2) == 5000)
            // The other direction moves money into an open account.
            _ = try AccountsArea.merge(session, target: Self.id(2), sources: [1])
            #expect(try Self.balance(session, 2) == 5010)
        }
    }

    // MARK: - A02-9: an empty balance needs no rate

    @Test func anEmptyBalanceWithoutARateLeavesNothingIncomplete() async throws {
        let database = try Self.database(
            [Self.account(1), Self.account(2), Self.transaction(1, "2026-06-01", "100")], today: "2026-06-15")
        try await database.run { session in
            _ = try AccountsArea.openingBalance(session, id: Self.id(1), balance: 0, day: "2026-06-01", currency: "XTS")
            let item = try #require(try AccountsArea.list(session, active: nil, page: nil).data["items"]?.arrayValue?.first)
            #expect(item["computed_balance"]?.doubleValue == 100)
            #expect(item["balance_incomplete"]?.boolValue == false)
            let preview = try AccountsArea.mergePreview(session, source: Self.id(1), target: Self.id(2)).data
            #expect(preview["projectedBalanceIncomplete"]?.boolValue == false)
            let series = try NetWorthSeries.build(session, target: "EUR", liveInvestments: nil)
            #expect(series["unconvertedCurrencies"]?.arrayValue?.isEmpty == true)
            let banks = try AggregationsArea.bankBalances(session, target: "EUR").data["data"]
            #expect(banks?["unconverted_count"]?.intValue == 0)
            let cash = try CrossWorkspaceArea.assembleRebalanceInputs(session, currency: "EUR", rates: nil)
            #expect(cash.availableCash == 100)
            #expect(cash.cashCurrencies == ["EUR"])
        }
    }

    // MARK: - A02-10: transfers at every start

    /// A pair entered just before a quit is matched by the next start, before the summaries are
    /// rebuilt.
    @Test func everyStartMatchesTransfers() async throws {
        let database = try Self.database(
            [
                Self.account(1), Self.account(2), Self.transaction(1, "2026-06-01", "-500"),
                Self.transaction(2, "2026-06-01", "500", account: 2), Self.transaction(3, "2026-06-02", "-30"),
                "INSERT INTO user_settings (key, value, updated_at) VALUES ('transfers_backfilled',"
                    + " vision_jsonb('true'), \(Self.stamp))",
            ], today: "2026-06-15")
        #expect(try await WarmupAdapters.backfillTransfersOnce(database))
        try await MaterializedViewRefresher(database: database).refresh()
        try await database.run { session throws in
            #expect(
                try Self.texts(session, "SELECT CAST(is_transfer AS TEXT) AS v FROM transactions ORDER BY id")
                    == ["1", "1", "0"])
            #expect(
                try Self.texts(session, "SELECT total_spending AS v FROM mv_monthly_summary") == ["-30.0000"])
        }
    }

    // MARK: - Migration 0007

    /// Migration 0007 gives accounts closed before it their in_net_worth default back, and its
    /// rollback writes the exclusion the older builds read.
    @Test func theMigrationRestoresTheFlagOfClosedAccounts() throws {
        let directory = try MigrationRunnerTests.scratchDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("vision.sqlite3").path
        let migrations = PersistenceTests.migrations.path
        var options = MigrationRunnerTests.options(at: MigrationRunnerTests.recordedAtMs)
        options.targetVersion = 6
        _ = try MigrationRunner.run(databaseFile: file, migrationsDirectory: migrations, options: options)
        func flags() throws -> [String?] {
            try MigrationRunner.open(file, role: .reader)
                .rows("SELECT CAST(in_net_worth AS TEXT) AS v FROM accounts ORDER BY id").map { try $0.optionalText("v") }
        }
        do {
            let writer = try MigrationRunner.open(file, role: .writer)
            for statement in [
                Self.account(1), Self.account(2, inNetWorth: false), Self.account(3, inNetWorth: false),
                "UPDATE accounts SET is_active = 0, closed_at = \(Self.stamp) WHERE id = 3",
            ] { try writer.execute(statement) }
        }
        _ = try MigrationRunner.run(
            databaseFile: file, migrationsDirectory: migrations,
            options: MigrationRunnerTests.options(at: MigrationRunnerTests.recordedAtMs))
        #expect(try flags() == ["1", "0", "1"])
        _ = try MigrationRunner.revertLatest(databaseFile: file, migrationsDirectory: migrations)
        #expect(try flags() == ["1", "0", "0"])
    }
}

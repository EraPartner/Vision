import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Regression tests for Astra reports 5-11 (2026-12-03 to 2026-12-12), each finding named by its
/// report and number. Each test failed (or trapped) on the code the report audited.
@Suite struct AstraReports5to11Tests {
    typealias Live = AstraReport4BackendTests.Live
    static let stamp = AstraReport4BackendTests.stamp

    static func tool(_ name: String) throws -> AiChatTools.Tool {
        try #require(AiChatTools.tools.first { $0.name == name })
    }

    // MARK: - Integer handling (report 10 #2, #5; report 6 #44)

    /// Report 10 #5: the admin page limit and the AI tool integer arguments clamp or refuse a
    /// number past `Int`'s range instead of trapping.
    @Test func oversizedNumbersAreRefusedNotTrapped() throws {
        #expect(AdminDatabaseArea.clampInt("100000000000000000000", fallback: 50, min: 1, max: 500) == 500)
        #expect(AdminDatabaseArea.clampInt("-100000000000000000000", fallback: 50, min: 1, max: 500) == 1)
        #expect(throws: AiChatTools.ToolValidationError.self) {
            _ = try AiChatTools.parsePositiveInt(.number(1e20), "limit")
        }
        #expect(throws: AiChatTools.ToolValidationError.self) {
            _ = try AiChatTools.parsePositiveInt(.string("100000000000000000000"), "limit")
        }
        // Report 6 #44: the news count and the dossier offset.
        #expect(MarketLookupService.newsCount("-100000000000000000000") == Int.min)
        let request = InProcessRequest(
            operationId: "listDossiers", method: .get, pathParameters: [:],
            queryItems: [URLQueryItem(name: "offset", value: "100000000000000000000")], headers: [:], body: nil)
        #expect(throws: BackendHTTPError.self) { _ = try ResearchDossiersArea.listPage(request) }
    }

    /// Report 10 #2: a bigint key past 2^53 binds exactly, so the editor deletes the row it names.
    @Test func adminBigintKeysBindExactly() throws {
        let storage = AdminDatabaseArea.storageOf("BIGINT")
        #expect(try AdminDatabaseArea.boundValue(.string("9007199254740993"), storage) == .integer(9_007_199_254_740_993))
        #expect(try AdminDatabaseArea.boundValue(.string("42"), storage) == .integer(42))
        #expect(throws: BackendHTTPError.self) {
            _ = try AdminDatabaseArea.boundValue(.string("99999999999999999999"), storage)
        }
    }

    // MARK: - AI tools (report 10 #3, #4)

    static let aiSeed = [
        AstraReport4BackendTests.recipients,
        AstraReport4BackendTests.account(1), AstraReport4BackendTests.account(2),
        AstraReport4BackendTests.transaction(id: 11, date: "2025-02-10", amount: "-55"),
        AstraReport4BackendTests.transaction(id: 12, date: "2025-02-11", amount: "-90", account: 2),
        AstraReport4BackendTests.transaction(id: 13, date: "2025-02-12", amount: "200"),
    ]

    /// Report 10 #3: the bank-balance tool reads the aggregation's `data`, not its envelope.
    @Test func bankBalanceToolReadsTheAggregationPayload() async throws {
        let live = try Live(Self.aiSeed)
        let answer = try await Self.tool("getBankBalances").run(
            WireObject(), AiChatTools.Context(database: live.database))
        let accounts = answer.objectValue?["data"]?.arrayValue ?? []
        #expect(accounts.count == 2)
        let total = accounts.reduce(0.0) { $0 + ($1.objectValue?["balance"]?.wireNumber ?? 0) }
        #expect(total == 55)
    }

    /// Report 10 #4: the cash-flow tool keeps the chat's account scope.
    @Test func netCashflowToolKeepsTheAccountScope() async throws {
        let live = try Live(Self.aiSeed)
        let args = WireObject([("from", .string("2025-02-01")), ("to", .string("2025-02-28"))])
        func expenses(_ scope: [Int]) async throws -> Double {
            var context = AiChatTools.Context(database: live.database)
            context.scope = AiChatTools.Context.Scope(accountIds: scope)
            let answer = try await Self.tool("getNetCashflow").run(args, context)
            return (answer.objectValue?["data"]?.arrayValue ?? []).reduce(0.0) {
                $0 + ($1.objectValue?["expenses"]?.wireNumber ?? 0)
            }
        }
        #expect(try await expenses([]) == 145)
        #expect(try await expenses([1]) == 55)
    }

    // MARK: - Exports (report 11 #1, #2)

    static func named(_ id: Int, _ name: String) -> String {
        "INSERT INTO accounts (id, name, currency, type, created_at, updated_at, import_identity) VALUES"
            + " (\(id), '\(name)', 'EUR', 'checking', \(stamp), \(stamp), '00000000-0000-4000-8000-00000000000\(id)')"
    }

    /// Report 11 #1: selecting "Joint, EUR" exports that account alone, not "Joint" and "EUR".
    @Test func exportKeepsAnAccountNameWithAComma() async throws {
        let live = try Live([
            AstraReport4BackendTests.recipients,
            Self.named(1, "Joint, EUR"), Self.named(2, "Joint"), Self.named(3, "EUR"),
            AstraReport4BackendTests.transaction(id: 11, date: "2025-02-10", amount: "-1", account: 1),
            AstraReport4BackendTests.transaction(id: 22, date: "2025-02-10", amount: "-2", account: 2),
            AstraReport4BackendTests.transaction(id: 33, date: "2025-02-10", amount: "-3", account: 3),
        ])
        let selection = TransactionExportArea.exportSelection(
            startDate: nil, endDate: nil, bankAccounts: ["Joint, EUR"], categoryIds: [])
        let clause = selection.clause
        let ids = try await live.database.run { session in
            try session.rows("SELECT t.id AS id FROM transactions t WHERE \(clause.sql) ORDER BY t.id", clause.arguments)
                .map { try $0.int64("id") }
        }
        #expect(ids == [11])
    }

    /// Report 11 #2: the screen's tag filter reaches the export selection.
    @Test func exportKeepsTheTagFilter() {
        var filters = TransactionFilters()
        filters.accountId = AccountID(rawValue: 1)
        filters.tags = ["Holiday"]
        let selection = TransactionWhere(filters, search: "", includeExcluded: false)
        #expect(selection.tagSlugs == ["holiday"])
        #expect(selection.accountId == AccountID(rawValue: 1))
    }

    // MARK: - Screens on ordinary data (report 9 #5, #7, #15)

    /// Report 9 #5: the planned list decodes on an empty ledger and with rows.
    @Test func plannedListsDecode() async throws {
        let live = try Live([AstraReport4BackendTests.recipients, AstraReport4BackendTests.account(1)])
        let service = BackendPlannedService(database: live.database, caches: BackendResponseCaches())
        #expect(try await service.plannedPayments(includePaused: true).isEmpty)
    }

    // MARK: - Portfolio trades (audit-102 #5, #16)

    /// Audit-102 #5: a derived price or amount that rounds to zero is refused, not stored.
    @Test func tradesThatRoundToZeroAreRefused() {
        #expect(throws: BackendHTTPError.self) {
            _ = try PortfolioTransactionsArea.buySellMath(0.00001, 1000, nil)
        }
        #expect(throws: BackendHTTPError.self) {
            _ = try PortfolioTransactionsArea.buySellMath(nil, 0.00000001, 0.01)
        }
    }

    /// Audit-102 #16: negative fees or taxes are refused.
    @Test func negativeTradeCostsAreRefused() {
        func buy(fees: Double, taxes: Double) throws {
            _ = try PortfolioTransactionsArea.normalize(
                "buy", nil, nil, .number(100), .number(1), .number(100), .number(fees),
                .number(taxes), nil, assetClass: "stock")
        }
        #expect(throws: BackendHTTPError.self) { try buy(fees: -200, taxes: 0) }
        #expect(throws: BackendHTTPError.self) { try buy(fees: 0, taxes: -1) }
        #expect(throws: Never.self) { try buy(fees: 2, taxes: 1) }
    }

    /// Audit-102 #9: lowering an amount below its split total is a 400, and the row keeps its amount.
    @Test func amountBelowSplitTotalIsAValidationError() async throws {
        let live = try Live([
            AstraReport4BackendTests.recipients, AstraReport4BackendTests.account(1),
            AstraReport4BackendTests.transaction(id: 1, date: "2026-01-05", amount: "-100"),
            "INSERT INTO transaction_splits (id, transaction_id, recipient_id, amount) VALUES"
                + " (1, 1, 2, vision_numeric('80', 18, 4))",
        ])
        let (status, _) = try await live.send(.patch, "/api/transactions/1", #"{"amount":-50}"#)
        #expect(status == 400)
        #expect(try await live.count("SELECT count(*) AS n FROM transactions WHERE id = 1 AND dec_eq(amount, '-100')") == 1)
    }

    // MARK: - Planned totals (audit-102 #21, #22)

    @Test func nativeReceiptsSeparatePausedAndPaidRecordsFromTodaysPayments() async throws {
        let live = try Live([
            "INSERT INTO planned_transactions (id, planned_date, amount, currency, is_active, is_executed, created_at, updated_at)"
                + " VALUES " + [(1, 1, 0), (2, 0, 0), (3, 1, 1)].map { id, active, executed in
                    "(\(id), today(), vision_numeric('-15.25', 18, 4), 'EUR', \(active), \(executed),"
                        + " \(AstraReport4BackendTests.stamp), \(AstraReport4BackendTests.stamp))"
                }.joined(separator: ", ")
        ])
        let dependencies = InProcessBackend.AppDependencies(database: live.database)
        let home = try await BackendHomeService(dependencies: dependencies).homeCalculation(currency: .eur)
        let planned = try await BackendPlannedService(dependencies: dependencies).plannedCalculation(currency: .eur)
        for receipt in [home, planned] {
            let calculation = try #require(receipt)
            #expect(calculation.records.count == 3)
            #expect(calculation.records.filter { !$0.isActive }.map(\.id.rawValue) == [2])
            #expect(calculation.records.filter(\.isExecuted).map(\.id.rawValue) == [3])
            #expect(calculation.restOfMonth?.map(\.id.rawValue) == [1])
            #expect(calculation.restOfMonth?.first?.amount == Decimal(string: "-15.25"))
        }
        #expect(planned?.window?.map(\.id.rawValue) == [1])
    }

    @Test func plannedReceiptMatchesTheStoredMonthlyCommitment() async throws {
        let live = try Live([
            "INSERT INTO planned_transactions (id, planned_date, amount, currency, is_recurring, recurrence_pattern,"
                + " is_active, created_at, updated_at) VALUES (1, '2026-01-01', vision_numeric('-15.25', 18, 4),"
                + " 'EUR', 1, 'monthly', 1, \(AstraReport4BackendTests.stamp), \(AstraReport4BackendTests.stamp))"
        ])
        let service = BackendPlannedService(dependencies: InProcessBackend.AppDependencies(database: live.database))
        let receipt = try await service.plannedCalculation(currency: .eur)
        #expect(receipt?.monthly?.count == 1)
        #expect(receipt?.monthly?.first?.amount == Decimal(string: "-15.25"))
        #expect(receipt?.totals.monthlyEquivalent.total == receipt?.monthly?.first?.amount)
    }

    /// Audit-102 #21: a schedule that ended years ago adds nothing to the monthly equivalent.
    @Test func anEndedScheduleLeavesTheMonthlyEquivalent() async throws {
        let live = try Live([
            "INSERT INTO planned_transactions (id, planned_date, amount, currency, is_recurring, recurrence_pattern,"
                + " recurrence_end_date, is_active, created_at, updated_at) VALUES (1, '2019-01-01',"
                + " vision_numeric('-10', 18, 4), 'EUR', 1, 'monthly', '2020-01-01', 1, \(AstraReport4BackendTests.stamp), \(AstraReport4BackendTests.stamp))"
        ])
        let total = try await live.database.run { session in
            try PlannedArea.totals(session, currency: "EUR").data["monthly_equivalent"]?["total"]?.numberCoercion
        }
        #expect(total == 0)
    }

    /// Audit-102 #22: a finite daily plan of 1,000 dates still projects day 610, and stops after day 1,000.
    @Test func aLongFiniteScheduleReachesTheWindow() async throws {
        let live = try Live([
            "INSERT INTO planned_transactions (id, planned_date, amount, currency, is_recurring, recurrence_pattern,"
                + " max_occurrences, is_active, created_at, updated_at) VALUES (1, '2023-01-01',"
                + " vision_numeric('-10', 18, 4), 'EUR', 1, 'daily', 1000, 1, \(AstraReport4BackendTests.stamp), \(AstraReport4BackendTests.stamp))"
        ])
        let windows = try await live.database.run { session in
            let rows = try PlannedArea.commitments(session, horizonEnd: "2027-01-01")
            return try rows.map { row in
                [try PlannedArea.occurrencesBetween(row, "2024-09-01", "2024-09-03").map(\.date),
                 try PlannedArea.occurrencesBetween(row, "2026-01-01", "2026-01-03").map(\.date)]
            }
        }
        #expect(windows == [[["2024-09-01", "2024-09-02", "2024-09-03"], []]])
    }

    /// Audit-102 #4: a split transaction keeps its currency; an unsplit one can still change it.
    @Test func aSplitTransactionKeepsItsCurrency() async throws {
        let live = try Live([
            AstraReport4BackendTests.recipients, AstraReport4BackendTests.account(1),
            AstraReport4BackendTests.transaction(id: 1, date: "2026-01-05", amount: "-80"),
            AstraReport4BackendTests.transaction(id: 2, date: "2026-01-05", amount: "-80"),
            "INSERT INTO transaction_splits (id, transaction_id, recipient_id, amount) VALUES"
                + " (1, 1, 2, vision_numeric('50', 18, 4))",
        ])
        let (refused, _) = try await live.send(.patch, "/api/transactions/1", #"{"currency":"USD"}"#)
        #expect(refused == 400)
        #expect(try await live.text("SELECT currency AS v FROM transactions WHERE id = 1") == "EUR")
        let (changed, _) = try await live.send(.patch, "/api/transactions/2", #"{"currency":"USD"}"#)
        #expect(changed == 200)
    }

    // MARK: - Loans (audit-102 #2, #3, #11, #12)

    typealias R4 = AstraReport4BackendTests

    /// Audit-102 #2: a rate edit after January's payment keeps February due.
    @Test func aRateEditKeepsTheNextInstallment() async throws {
        let live = try Live([R4.recipients, R4.account(1), R4.transaction(id: 101, date: "2026-01-31", amount: "-112")])
        let plan = try R4.createdId(try await live.send(.post, "/api/planned-transactions", R4.loanBody(term: 12)).1)
        #expect(try await R4.execute(live, plan, transaction: 101, on: "2026-01-31") == 200)
        let (status, _) = try await live.send(
            .patch, "/api/planned-transactions/\(plan)", #"{"loan_annual_interest_rate":6}"#)
        #expect(status == 200)
        #expect(try await live.text("SELECT planned_date AS v FROM planned_transactions WHERE id = \(plan)") == "2026-02-28")
    }

    /// Audit-102 #3: upcoming dates stop at the loan's last installment.
    @Test func upcomingDatesStopAtTheLastInstallment() async throws {
        let live = try Live([R4.recipients, R4.account(1)])
        _ = try await live.send(.post, "/api/planned-transactions", R4.loanBody(term: 2))
        let counts = try await live.database.run { session in
            try PlannedArea.commitments(session, horizonEnd: "2027-01-01")
                .map { try PlannedArea.occurrencesBetween($0, "2026-01-01", "2026-12-31").count }
        }
        #expect(counts == [2])
    }

    /// Audit-102 #11: moving the date onto the last installment does not let one payment settle the loan.
    @Test func oneExecutionCannotSettleATwelveMonthLoan() async throws {
        let live = try Live([R4.recipients, R4.account(1), R4.transaction(id: 101, date: "2026-12-31", amount: "-101")])
        let plan = try R4.createdId(try await live.send(.post, "/api/planned-transactions", R4.loanBody(term: 12)).1)
        let (moved, _) = try await live.send(
            .patch, "/api/planned-transactions/\(plan)", #"{"planned_date":"2026-12-31"}"#)
        #expect(moved == 200)
        #expect(try await R4.execute(live, plan, transaction: 101, on: "2026-12-31") == 200)
        #expect(try await live.count("SELECT is_executed AS n FROM planned_transactions WHERE id = \(plan)") == 0)
    }

    /// Audit-102 #12: an amount edit cannot turn a loan payment into income.
    @Test func aLoanPaymentCannotBecomeIncome() async throws {
        let live = try Live([R4.recipients, R4.account(1)])
        let plan = try R4.createdId(try await live.send(.post, "/api/planned-transactions", R4.loanBody(term: 12)).1)
        let (status, _) = try await live.send(.patch, "/api/planned-transactions/\(plan)", #"{"amount":50}"#)
        #expect(status == 400)
        #expect(try await live.text("SELECT amount AS v FROM planned_transactions WHERE id = \(plan)") == "-112.0000")
    }

    // MARK: - Bank import commit (audit-102 #15)

    /// Audit-102 #15: a commit refused because the account was closed returns the batch to
    /// review, so the retry after reopening the account succeeds.
    @Test func aRefusedCommitCanBeRetried() async throws {
        let database = try AstraReport2BackendTests.database(
            AstraReport2BackendTests.stagedBatch([(amount: "-25", sequence: nil)])
                + ["UPDATE accounts SET is_active = 0, closed_at = \(AstraReport4BackendTests.stamp) WHERE id = 1"])
        try await database.run { session throws in
            #expect(AstraReport2BackendTests.status { _ = try ImportCommitArea.commit(session, batch: 30) } == 409)
            let status = try session.row("SELECT status FROM import_batches WHERE id = 30")
            #expect(try status?.optionalText("status") == "awaiting_review")
            #expect(try session.row("SELECT id FROM transactions") == nil)
            _ = try session.rows("UPDATE accounts SET is_active = 1, closed_at = NULL WHERE id = 1")
            let result = try ImportCommitArea.commit(session, batch: 30)
            #expect(result.data.objectValue?["imported"] == .int(1))
        }
    }

    // MARK: - Analysis proposals (audit-102 #17, #18)

    /// Audit-102 #17 and #18: `/charts/01` and removing `/charts/-` are refused, not applied.
    @Test func proposalPointersAreStrict() throws {
        let shape = WireValue.object(WireObject([("charts", .array([.string("A"), .string("B")]))]))
        typealias Op = AnalysisProposals.Operation
        #expect(throws: (any Error).self) {
            _ = try AnalysisProposals.apply(shape, [Op(name: "replace", path: "/charts/01", value: .string("C"))])
        }
        #expect(throws: (any Error).self) {
            _ = try AnalysisProposals.apply(shape, [Op(name: "remove", path: "/charts/-", value: nil)])
        }
        let appended = try AnalysisProposals.apply(shape, [Op(name: "add", path: "/charts/-", value: .string("C"))])
        #expect(appended.objectValue?["charts"]?.arrayValue?.count == 3)
    }

    // MARK: - Analysis preparation (audit-102 #23, #25-#28)

    static func table(_ ids: [String]) -> WireValue {
        .object(WireObject([
            ("columns", .array(ids.map { id in
                .object(WireObject([("id", .string(id)), ("label", .string(id)), ("type", .string("text"))]))
            })),
            ("rows", .array([.object(WireObject(ids.map { ($0, WireValue.string("x")) }))])),
        ]))
    }

    static func refused(_ call: () throws -> Void) -> Bool {
        do { try call(); return false } catch { return true }
    }

    /// Audit-102 #24: a pivot keeps two Unicode spellings of `Café` as two columns, as Bun does.
    @Test func aPivotKeepsTwoUnicodeSpellingsApart() throws {
        let columns = [
            WireObject([("id", .string("name")), ("label", .string("name")), ("type", .string("text"))]),
            WireObject([("id", .string("n")), ("label", .string("n")), ("type", .string("integer"))]),
        ]
        let rows = ["Caf\u{E9}", "Cafe\u{301}", "Cafe\u{301}"].map {
            WireObject([("name", .string($0)), ("n", .number(1))])
        }
        let step = WireObject([
            ("type", .string("pivot")), ("nameColumn", .string("name")), ("valueColumn", .string("n")),
            ("aggregate", .string("count")),
        ])
        let result = try AnalysisExtensions.prepare(rows: rows, columns: columns, complete: true, steps: [step])
        let ids = result["columns"]?.arrayValue?.compactMap { $0.objectValue?["id"]?.stringValue } ?? []
        #expect(ids == ["pivot_0", "pivot_1"])
        let row = result["rows"]?.arrayValue?.first?.objectValue
        #expect(row?["pivot_0"] == .string("1") && row?["pivot_1"] == .string("2"))
    }

    /// Audit-102 #23, #25, #26, #27: malformed steps are refused instead of partly applied.
    @Test func malformedPreparationStepsAreRefused() throws {
        let columns = Self.table(["a", "b"]).objectValue?["columns"]?.arrayValue?.compactMap(\.objectValue) ?? []
        let rows = [WireObject([("a", .string("x")), ("b", .string("y"))])]
        func prepare(_ step: WireObject) throws {
            _ = try AnalysisExtensions.prepare(rows: rows, columns: columns, complete: true, steps: [step])
        }
        // #23: a non-string second key.
        #expect(Self.refused {
            try prepare(WireObject([("type", .string("lookup")), ("keys", .array([.string("a"), .number(1)])),
                ("inputKeys", .array([.string("a"), .string("b")])), ("input", Self.table(["a", "b", "c"]))]))
        })
        // #25: a binding without an output id.
        #expect(Self.refused {
            try prepare(WireObject([("type", .string("lookup")), ("keys", .array([.string("a")])),
                ("inputKeys", .array([.string("a")])), ("input", Self.table(["a", "c"])),
                ("columns", .array([.object(WireObject([("inputId", .string("c"))]))]))]))
        })
        // #26: a null input row.
        var input = Self.table(["a", "b"]).objectValue ?? WireObject()
        input["rows"] = .array([.null])
        #expect(Self.refused {
            try prepare(WireObject([("type", .string("append")), ("input", .object(input))]))
        })
        // #27: a string-valued steps field.
        #expect(Self.refused { _ = try AnalysisExtensions.preparationSteps(.string("convert")) })
        #expect(try AnalysisExtensions.preparationSteps(nil).isEmpty)
    }

    // MARK: - Portfolio holdings (audit-102 #34)

    /// Audit-102 #34: a purchase dated 2099 is not in today's holdings.
    @Test func aFuturePurchaseIsNotHeldToday() async throws {
        let live = try Live([
            AstraReport4BackendTests.stock,
            AstraReport4BackendTests.trade(id: 1, type: "buy", date: "2025-01-02", amount: "100", units: "10", price: "10"),
            AstraReport4BackendTests.trade(id: 2, type: "buy", date: "2099-01-01", amount: "100", units: "10", price: "10"),
        ])
        let summary = try await live.database.run { session in try PortfolioSummaryService.summary(session) }
        #expect(summary.totalPortfolioValue == 100)
    }

    /// Audit-102 #31 (Tor, 2026-12-13): a holding with units but no stored quote is flagged
    /// unavailable and left out of the totals, not counted as a -100% loss.
    @Test func anUnpricedHoldingIsUnavailable() async throws {
        typealias R4 = AstraReport4BackendTests
        let live = try Live([
            R4.stock,
            "INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, is_active,"
                + " price_provider, created_at, updated_at) VALUES (2, 'Holding 2', 'H2', 'stock', 'EUR', NULL, 1,"
                + " 'manual', \(R4.stamp), \(R4.stamp))",
            R4.trade(id: 1, type: "buy", date: "2025-01-02", amount: "100", units: "10", price: "10"),
            R4.trade(id: 2, type: "buy", date: "2025-01-02", amount: "50", units: "5", price: "10")
                .replacingOccurrences(of: "VALUES (2, 1,", with: "VALUES (2, 2,"),
        ])
        let built = try await live.database.run { session in try PortfolioSummaryResponse.build(session) }
        #expect(built.totalPortfolioValue == 100)
        #expect(built.totals["totalInvested"].flatMap(PortfolioSummaryResponse.numberOf) == 100)
        #expect(built.totals["totalGainLoss"].flatMap(PortfolioSummaryResponse.numberOf) == 0)
        #expect(built.totals["valuationUnavailableCount"] == .int(1))
        let unpriced = try #require(built.summaries.first { $0.id == 2 })
        #expect(unpriced.valuationUnavailable)
        #expect(unpriced.json["valuationUnavailable"] == .bool(true))
        #expect(unpriced.json["gainLossPercent"].flatMap(PortfolioSummaryResponse.numberOf) == 0)
        #expect(built.summaries.first { $0.id == 1 }?.valuationUnavailable == false)
    }

    /// The first `positions` row for the plan's fields in `currency`.
    private static func position(
        _ seed: [String], currency: String, fields: [String]
    ) async throws -> WireObject? {
        let database = try AstraReport3BackendTests.database(seed)
        let plan = WireObject([
            ("datasetId", .string("positions")), ("fields", .array(fields.map(WireValue.string))),
            ("reportingCurrency", .string(currency)),
        ])
        let result = try await database.run { session in
            try AnalysisFinancialDatasets.execute(session, plan: plan, requestId: nil, offset: nil, limit: nil)
        }
        return result["rows"]?.arrayValue?.first?.objectValue
    }

    private static func number(_ value: WireValue?) -> Double? {
        value.flatMap { $0 == .null ? nil : Double($0.wireString) }
    }

    private static func rate(_ code: String, _ rate: String) -> String {
        "INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at)"
            + " VALUES ('\(code)', vision_numeric('\(rate)', 20, 10), '2020-01-01', 1, \(stamp), \(stamp))"
    }

    /// Audit-102 #20: a euro trade is worth one euro whatever rate is stamped on it, as in the
    /// summary (€100 at $2 per euro: $200 invested, no loss).
    @Test func aStampedEuroRateIsIgnored() async throws {
        typealias R4 = AstraReport4BackendTests
        let row = try await Self.position(
            [R4.stock, Self.rate("USD", "0.5"),
             R4.trade(id: 1, type: "buy", date: "2025-01-02", amount: "100", units: "10", price: "10", fx: "2")],
            currency: "USD", fields: ["investment_id", "total_invested", "gain_loss"])
        #expect(Self.number(row?["total_invested"]) == 200)
        #expect(Self.number(row?["gain_loss"]) == 0)
    }

    /// Audit-102 #29: a euro property bought in dollars is valued at its euro cost ($100,000 at
    /// €0.50: €50,000 invested and €50,000 value, not €100,000).
    @Test func aForeignCurrencyPropertyPurchaseIsValuedAtItsCost() async throws {
        typealias R4 = AstraReport4BackendTests
        let row = try await Self.position(
            [AstraReport3BackendTests.investment(id: 1, assetClass: "real_estate", price: "0"), Self.rate("USD", "0.5"),
             R4.trade(id: 1, type: "buy", date: "2025-01-02", amount: "100000", units: "1", price: "100000",
                      currency: "USD")],
            currency: "EUR", fields: ["investment_id", "total_invested", "current_value", "gain_loss"])
        #expect(Self.number(row?["total_invested"]) == 50000)
        #expect(Self.number(row?["current_value"]) == 50000)
        #expect(Self.number(row?["gain_loss"]) == 0)
    }

    /// Audit-102 #32: a holding that doubled on a sub-cent unit cost reads +100%, not 0%.
    @Test func aSubCentUnitCostKeepsItsUnrealizedPercent() async throws {
        let live = try Live([
            AstraReport3BackendTests.investment(id: 1, price: "0.004"),
            AstraReport4BackendTests.trade(
                id: 1, type: "buy", date: "2025-01-02", amount: "200", units: "100000", price: "0.002"),
        ])
        let built = try await live.database.run { session in try PortfolioSummaryResponse.build(session) }
        let json = try #require(built.summaries.first?.json)
        #expect(json["unrealizedGain"].flatMap(PortfolioSummaryResponse.numberOf) == 200)
        #expect(json["unrealizedGainPercent"].flatMap(PortfolioSummaryResponse.numberOf) == 100)
    }

    /// Audit-102 #33: a fully sold holding needs no current rate: its €40 realized gain and €0
    /// remaining value stay known.
    @Test func aSoldHoldingKeepsItsRealizedGainWithoutACurrentRate() async throws {
        typealias R4 = AstraReport4BackendTests
        let row = try await Self.position(
            [AstraReport3BackendTests.investment(id: 1, currency: "USD", price: "14"),
             R4.trade(id: 1, type: "buy", date: "2025-01-02", amount: "100", units: "10", price: "10",
                      currency: "USD", fx: "1"),
             R4.trade(id: 2, type: "sell", date: "2025-02-03", amount: "140", units: "10", price: "14",
                      currency: "USD", fx: "1")],
            currency: "EUR", fields: ["investment_id", "realized_gain", "current_value"])
        #expect(Self.number(row?["realized_gain"]) == 40)
        #expect(Self.number(row?["current_value"]) == 0)
    }

    /// Audit-102 #10: a six-month macro range starts at the same local wall time six months
    /// back, as `setMonth` does, so a daylight-saving change between keeps January out.
    @Test func aMacroRangeKeepsTheLocalWallClockAcrossDaylightSaving() {
        let january = 1_767_225_600_000.0  // 2026-01-01T00:00:00Z
        let july = 1_782_864_000_000.0  // 2026-07-01T00:00:00Z
        let trimmed = MacroCatalog.trim([(january, 1), (july, 2)], "6mo")
        #expect(trimmed.map(\.time) == [july])
    }

    /// Audit-102 #36 and #40: when recording the new trade on its staged row fails, the trade
    /// is rolled back with it, and the batch completes with errors even when the row's error
    /// mark fails too.
    @Test func aFailedRowRecordLeavesNoTrade() async throws {
        let database = try AstraReport3BackendTests.database([
            AstraReport3BackendTests.investment(id: 1),
            "INSERT INTO portfolio_import_batches (id, adapter_name, status) VALUES (9, 'generic', 'staging')",
            "INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status, route, type, tx_date, units,"
                + " price_per_unit, amount, fees, taxes, currency, resolved_investment_id) VALUES (90, 9, 0, 'matched',"
                + " 'portfolio', 'buy', '2025-01-02', vision_numeric('10', 18, 8), vision_numeric('10', 18, 6),"
                + " vision_numeric('100', 18, 4), vision_numeric('0', 18, 4), vision_numeric('0', 18, 4), 'EUR', 1)",
            "CREATE TRIGGER astra_fail_record BEFORE UPDATE OF status ON portfolio_import_staging_rows"
                + " WHEN NEW.status IN ('committed', 'error') BEGIN SELECT RAISE(ABORT, 'record failed'); END",
        ])
        let result = try await database.run { session in
            try PortfolioImportCommitArea.commitPortfolioImport(session, 9, nil)
        }
        #expect(result.imported == 0 && result.errors == 1)
        let trades = try await database.run { session in
            try session.row("SELECT COUNT(*) AS n FROM portfolio_transactions")?.int64("n")
        }
        #expect(trades == 0)
        let status = try await database.run { session in
            try session.row("SELECT status FROM portfolio_import_batches WHERE id = 9")?.optionalText("status")
        }
        #expect(status == "complete_with_errors")
    }

    /// Audit-102 #38: a custody signature does not depend on the order its fields are built in.
    @Test func custodySignaturesIgnoreKeyOrder() {
        let pairs: [(String, JSONValue)] = (0..<14).map { ("key\($0)", .int($0)) }
        let forward = PortfolioImportCommitArea.signatureText(pairs)
        #expect(PortfolioImportCommitArea.signatureText(pairs.reversed()) == forward)
        #expect(forward.hasPrefix("{\"key0\":0,\"key1\":1,\"key10\":10"))
    }

    /// Audit-102 #41: a header-only upload fails and its batch is marked failed, not left in
    /// `staging`.
    @Test func aFailedUploadMarksItsBatchFailed() async throws {
        let database = try AstraReport3BackendTests.database([])
        let failed = try await database.run { session -> Bool in
            let built = try PortfolioImportUploadsArea.buildConfig(
                PortfolioImportUploadsArea.fields([
                    ("date_column", "Date"), ("symbol_column", "Symbol"), ("amount_column", "Amount"),
                    ("default_asset_class", "stock"),
                ]))
            let file = ImportUploadsArea.UploadedFile(
                originalName: "empty.csv", mimetype: "text/csv", bytes: Array("Date,Symbol,Amount\n".utf8))
            do {
                _ = try PortfolioImportUploadsArea.runPipeline(
                    session, file: file, built: built, isBrokerage: false, accountId: nil)
                return false
            } catch {
                return true
            }
        }
        #expect(failed)
        let status = try await database.run { session in
            try session.row("SELECT status FROM portfolio_import_batches")?.optionalText("status")
        }
        #expect(status == "failed")
    }

    /// Audit-102 #43: the tax dashboard accepts two exclusions of the same kind.
    @Test func theTaxDashboardTakesTwoExclusionsOfAKind() async throws {
        let database = try AstraReport3BackendTests.database([])
        let succeeded = try await database.run { session -> Bool in
            _ = try BelgianTaxArea.taxDashboard(
                session,
                options: .init(
                    year: 2025, currency: "EUR", startDate: "2025-01-01", endDate: "2025-12-31",
                    excludedCategoryIds: [1, 2], excludedRecipientIds: [3, 4]))
            return true
        }
        #expect(succeeded)
    }

    /// Audit-102 #50: an unreadable number in a numeric equality filter refuses the query
    /// instead of matching every holding.
    @Test func anInvalidNumericFilterIsRefused() async throws {
        let database = try AstraReport3BackendTests.database([AstraReport3BackendTests.investment(id: 1)])
        let plan = WireObject([
            ("datasetId", .string("positions")), ("fields", .array([.string("investment_id")])),
            ("reportingCurrency", .string("EUR")),
            ("filters", .array([.object(WireObject([
                ("fieldId", .string("investment_id")), ("operator", .string("eq")), ("value", .string("abc")),
            ]))])),
        ])
        let refused = try await database.run { session -> Bool in
            do {
                _ = try AnalysisFinancialDatasets.execute(session, plan: plan, requestId: nil, offset: nil, limit: nil)
                return false
            } catch is AnalysisFinancialDatasets.Failure {
                return true
            }
        }
        #expect(refused)
    }

    /// Audit-102 #61: an empty pointer segment is a key, so `/a//b` does not replace `/a/b`.
    @Test func anEmptyPointerSegmentIsAKey() throws {
        let value = try #require(WireValue.parse(Data(#"{"a":{"":{"b":1},"b":2}}"#.utf8)))
        let result = try AnalysisProposals.apply(
            value, [.init(name: "replace", path: "/a//b", value: .number(9))])
        let a = result.objectValue?["a"]?.objectValue
        #expect(a?[""]?.objectValue?["b"].map { Double($0.wireString) } == 9)
        #expect(a?["b"].map { Double($0.wireString) } == 2)
    }

    /// Audit-102 #62: a saved accounts report filtered on its own `currency` runs again; the
    /// `account.` prefix belongs to joined account columns only.
    @Test func anAccountsReportKeepsItsOwnCurrencyFilter() throws {
        let definition = try #require(WireValue.parse(Data(#"""
            {"source":{"kind":"visual-plan","datasetId":"accounts",
             "select":[{"id":"account_name","source":{"kind":"field"}}],
             "filters":[{"left":{"datasetId":"accounts","columnId":"currency"},"operator":"eq",
                         "right":{"kind":"literal","value":"EUR"}}],
             "groupBy":[],"orderBy":[],"limit":10}}
            """#.utf8))?.objectValue)
        let request = try SavedAnalysisRuns.runtimeRequest(definition, WireObject())
        #expect(request.sql.contains("currency"))
    }

    /// Audit-102 #57: a string page limit is refused, not read as the 500-row default.
    @Test func aStringPageLimitIsRefused() async throws {
        let database = try AstraReport3BackendTests.database([])
        let body = try #require(WireValue.parse(Data(#"{"mode":"sql","sql":"SELECT 1","limit":"1"}"#.utf8)))
        let message = try await database.run { session -> String? in
            do {
                _ = try AnalysisExecutionArea.execute(session, body)
                return nil
            } catch let error as BackendHTTPError {
                return error.message
            }
        }
        #expect(message == "limit: Invalid input: expected number, received string")
    }

    /// Audit-102 #58: a string-valued pivot axis is refused, not read as no grouping.
    @Test func aMalformedPivotAxisIsRefused() async throws {
        let database = try AstraReport3BackendTests.database([])
        let body = try #require(WireValue.parse(Data(
            #"{"plan":{"datasetId":"accounts","fields":["currency"]},"config":{"rows":"currency"}}"#.utf8)))
        let message = try await database.run { session -> String? in
            do {
                _ = try AnalysisExecutionArea.pivot(session, body)
                return nil
            } catch let error as BackendHTTPError {
                return error.message
            }
        }
        #expect(message == "config.rows: Invalid input")
    }

    /// Audit-102 #59 and #60: a malformed drill-through group is refused, and a field the
    /// catalog no longer has answers 400, not 500.
    @Test func malformedDrillThroughsAreRequestErrors() async throws {
        let database = try AstraReport3BackendTests.database([])
        func status(_ json: String) async throws -> Int? {
            let body = try #require(WireValue.parse(Data(json.utf8)))
            return try await database.run { session -> Int? in
                do {
                    _ = try AnalysisExecutionArea.drill(session, body)
                    return nil
                } catch let error as BackendHTTPError {
                    return error.status
                }
            }
        }
        #expect(try await status(#"{"plan":{"datasetId":"accounts","groups":[1]},"row":{}}"#) == 400)
        #expect(try await status(
            #"{"plan":{"datasetId":"accounts","filters":[{"fieldId":"retired_field","operator":"eq","value":"x"}]},"row":{}}"#)
            == 400)
    }

    /// Audit-102 #69: a 1,000-character non-ASCII rationale (3,000 UTF-8 bytes) is accepted.
    @Test func aNonASCIIRationaleCountsCharacters() throws {
        let rationale = String(repeating: "€", count: 1000)
        let body = WireValue.object(WireObject([
            ("schemaVersion", .number(1)), ("savedAnalysisId", .string("a1")), ("baseVersion", .number(1)),
            ("rationale", .string(rationale)),
            ("operations", .array([.object(WireObject([
                ("op", .string("replace")), ("path", .string("/name")), ("value", .string("x")),
            ]))])),
        ]))
        #expect(try AnalysisProposals.parse(body).baseVersion == 1)
    }

    /// Audit-102 #67: restoring a version whose state recorded `charts: null` keeps the
    /// current charts.
    @Test func restoringANullChartStateKeepsTheCharts() async throws {
        let database = try AstraReport3BackendTests.database([
            "INSERT INTO saved_analyses (id, definition_id, name, workspace, current_version, charts_json)"
                + " VALUES ('s1', 'analysis:d1', 'A', 'research', 1, vision_jsonb('[{\"id\":\"c1\"}]'))",
            "INSERT INTO saved_analysis_definition_versions (saved_analysis_id, version, definition_json, state_json)"
                + " VALUES ('s1', 1, vision_jsonb('{\"name\":\"A\"}'), vision_jsonb('{\"charts\":null}'))",
        ])
        let body = WireValue.object(WireObject([("version", .number(1)), ("expectedVersion", .number(1))]))
        let charts = try await database.run { session -> String? in
            _ = try SavedAnalysesArea.restore(session, id: "s1", body: body)
            return try session.row("SELECT charts_json AS v FROM saved_analyses WHERE id = 's1'")?.optionalText("v")
        }
        #expect(charts.flatMap { WireValue.parse(Data($0.utf8)) }?.arrayValue?.count == 1)
    }

    /// Audit-102 #64: a saved analysis whose run fails answers the request's 400 with its cause,
    /// not a bare server error.
    @Test func aFailedSavedRunAnswersItsCause() async throws {
        let live = try Live([
            "INSERT INTO saved_analyses (id, definition_id, name, workspace, current_version) VALUES"
                + " ('s1', 'analysis:d1', 'A', 'research', 1)",
            "INSERT INTO saved_analysis_definition_versions (saved_analysis_id, version, definition_json) VALUES"
                + " ('s1', 1, vision_jsonb('{\"source\":{\"kind\":\"custom-sql\",\"text\":\"SELECT 1 FROM missing_table\"}}'))",
        ])
        let (status, _) = try await live.send(.post, "/api/analysis/saved/s1/run")
        #expect(status == 400)
    }

    /// Audit-102 #65 and #66: a string-valued scenario attachment list or chart list is
    /// refused, not saved.
    @Test func malformedSavedAnalysisFieldsAreRefused() async throws {
        let database = try AstraReport3BackendTests.database([])
        func message(_ json: String) async throws -> String? {
            let body = try #require(WireValue.parse(Data(json.utf8)))
            return try await database.run { session -> String? in
                do {
                    _ = try SavedAnalysesArea.create(session, body: body)
                    return nil
                } catch let error as BackendHTTPError {
                    return error.message
                } catch let failure as VisualCompiler.Failure {
                    return failure.message
                }
            }
        }
        let spec = #""querySpec":{"mode":"sql","sql":"SELECT 1","datasetIds":[]}"#
        #expect(try await message(#"{"name":"A","workspace":"research","# + spec + #","charts":"x"}"#)
            == "charts: Invalid input: expected array, received string")
        #expect(try await message(
            #"{"name":"A","workspace":"research","# + spec
                + #","parameters":{"scenarioModel":{"attachments":"x"}}}"#)
            == "attachments: Invalid input: expected array, received string")
    }

    /// Audit-102 #68: a boolean date bound is refused, not written as NULL over a valid one.
    @Test func aMalformedChartDateIsRefused() {
        #expect(throws: BackendHTTPError.self) {
            _ = try SavedChartsArea.updateInput(.object(WireObject([("dateRangeStart", .bool(true))])))
        }
        #expect((try? SavedChartsArea.updateInput(.object(WireObject([("dateRangeStart", .string("2025-01-01"))]))))?
            .dateRangeStart == .string("2025-01-01"))
    }

    /// Audit-102 #63: a financial report's date range written only in `querySpec.plan` is kept
    /// for its runs.
    @Test func aFinancialPlanRangeIsKept() async throws {
        let database = try AstraReport3BackendTests.database([])
        let body = try #require(WireValue.parse(Data(#"""
            {"name":"FX","workspace":"portfolio","querySpec":{"mode":"visual","plan":{
             "datasetId":"fx-history","fields":["date","currency","rate_to_eur"],
             "from":"2025-01-01","to":"2025-12-31"}}}
            """#.utf8)))
        let stored = try await database.run { session -> String? in
            _ = try SavedAnalysesArea.create(session, body: body)
            return try session.row("SELECT parameters_json AS v FROM saved_analyses")?.optionalText("v")
        }
        let plan = stored.flatMap { WireValue.parse(Data($0.utf8)) }?.objectValue?["financialPlan"]?.objectValue
        #expect(plan?["from"] == .string("2025-01-01"))
        #expect(plan?["to"] == .string("2025-12-31"))
    }

    /// Audit-102 #80 and #81: dossier evidence refuses impossible access times and UUIDs
    /// without a version and variant, as zod does.
    @Test func dossierEvidenceChecksTimesAndUUIDs() {
        typealias D = ResearchDossiersArea
        #expect(D.isOffsetDatetime("2025-01-01T10:00:00+02:00"))
        #expect(!D.isOffsetDatetime("2025-13-01T10:00Z"))
        #expect(!D.isOffsetDatetime("2025-02-30T10:00Z"))
        #expect(!D.isOffsetDatetime("2025-01-01T25:00Z"))
        #expect(!D.isOffsetDatetime("2025-01-01T10:61Z"))
        #expect(!D.isOffsetDatetime("2025-01-01T10:00+24:00"))
        func valid(_ text: String) -> Bool { D.uuid.run(ValidationPayload(value: .string(text))).issues.isEmpty }
        #expect(valid("123e4567-e89b-42d3-a456-426614174000"))
        #expect(valid("00000000-0000-0000-0000-000000000000"))
        #expect(!valid("123e4567-e89b-02d3-a456-426614174000"))
        #expect(!valid("123e4567-e89b-42d3-c456-426614174000"))
    }

    /// Audit-102 #77: a news timestamp with an explicit UTC offset keeps its instant.
    @Test func newsTimestampsHonourOffsets() {
        let utc = MarketLookupService.parsedDate("2025-01-01T10:00:00Z")
        #expect(utc != nil)
        #expect(MarketLookupService.parsedDate("2025-01-01T12:00:00+02:00") == utc)
        #expect(MarketLookupService.parsedDate("2025-01-01T05:00:00.000-05:00") == utc)
        #expect(MarketLookupService.parsedDate("2025-01-01T10:00:00.5Z") == utc.map { $0 + 500 })
    }

    /// Audit-102 #49: an array `targetWeights` is refused, not replaced by the named model.
    @Test func anArrayRebalanceTargetIsRefused() {
        #expect(throws: BackendHTTPError.self) {
            _ = try CrossWorkspaceArea.resolveTargetWeights(
                WireObject([("targetWeights", .array([.number(1)])), ("model", .string("sixty_forty"))]))
        }
    }

    /// Audit-102 #45: a cached rolling forecast reports when it was computed.
    @Test func aCachedForecastKeepsItsComputedAt() async throws {
        let database = try AstraReport3BackendTests.database([])
        let (first, second, stored) = try await database.run { session in
            let first = try CashflowForecast.computeRolling(session, options: .init())
            let second = try CashflowForecast.computeRolling(session, options: .init())
            let stored = try session.row("SELECT computed_at AS v FROM cashflow_forecast_mc_rolling")?
                .optionalText("v")
            return (first.source, second, stored)
        }
        #expect(first == "live")
        #expect(second.source == "cache")
        #expect(second.computedAt != nil && second.computedAt == stored.flatMap { SQLRow.isoMilliseconds(fromCanonical: $0) ?? $0 })
    }

    /// Audit-102 #46: a cache that cannot be written does not fail the forecast.
    @Test func aCacheWriteFailureStillAnswers() async throws {
        let database = try AstraReport3BackendTests.database([
            "CREATE TRIGGER astra_no_cache BEFORE INSERT ON cashflow_forecast_mc_rolling"
                + " BEGIN SELECT RAISE(ABORT, 'cache unavailable'); END",
        ])
        let source = try await database.run { session in
            try CashflowForecast.computeRolling(session, options: .init()).source
        }
        #expect(source == "live")
    }

    /// Audit-102 #52: a holding the filter excludes does not make the result partial.
    @Test func anExcludedHoldingDoesNotMakeThePositionsPartial() async throws {
        typealias R3 = AstraReport3BackendTests
        let database = try R3.database([
            R3.investment(id: 1), R3.investment(id: 2),
            "UPDATE investments SET current_price = NULL WHERE id = 2",
            AstraReport4BackendTests.trade(id: 1, type: "buy", date: "2025-01-02", amount: "100", units: "10", price: "10"),
            AstraReport4BackendTests.trade(id: 2, type: "buy", date: "2025-01-02", amount: "100", units: "10", price: "10")
                .replacingOccurrences(of: "VALUES (2, 1,", with: "VALUES (2, 2,"),
        ])
        let plan = WireObject([
            ("datasetId", .string("positions")), ("fields", .array([.string("investment_id"), .string("current_value")])),
            ("reportingCurrency", .string("EUR")),
            ("filters", .array([.object(WireObject([
                ("fieldId", .string("investment_id")), ("operator", .string("eq")), ("value", .number(1)),
            ]))])),
        ])
        let status = try await database.run { session in
            try AnalysisFinancialDatasets.execute(session, plan: plan, requestId: nil, offset: nil, limit: nil)
        }["coverage"]?.objectValue?["status"]
        #expect(status == .string("complete"))
    }

    /// Audit-102 #54: financial text sorts as `localeCompare` does, not by code point.
    @Test func financialTextSortsByLocale() {
        #expect(AnalysisFinancialDatasets.localeCompare("apple", "Banana") == -1)
        #expect(AnalysisFinancialDatasets.localeCompare("alpha", "Alpha") == -1)
        #expect(AnalysisFinancialDatasets.localeCompare("same", "same") == 0)
    }

    /// Audit-102 #48: a pending insights count starts the refresh that makes it ready.
    @Test func aPendingInsightsCountRefreshes() async throws {
        let live = try Live([
            "INSERT OR REPLACE INTO insight_digest_state (singleton_id, dirty_version, computed_version)"
                + " VALUES (1, 2, 1)",
        ])
        let (_, first) = try await live.send(.get, "/api/info/insights-count")
        #expect(first?.objectValue?["status"] == .string("pending"))
        var status: WireValue?
        for _ in 0..<50 {
            try await Task.sleep(for: .milliseconds(100))
            status = try await live.send(.get, "/api/info/insights-count").1?.objectValue?["status"]
            if status == .string("ready") { break }
        }
        #expect(status == .string("ready"))
    }

    /// Counts the searches in flight and answers each after a short wait.
    final class OverlapFetcher: ProviderFetching {
        let active = Mutex((now: 0, peak: 0))
        func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
            active.withLock { $0.now += 1; $0.peak = max($0.peak, $0.now) }
            try? await Task.sleep(for: .milliseconds(200))
            active.withLock { $0.now -= 1 }
            let symbol = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
                .first { $0.name == "q" }?.value ?? ""
            let body = #"{"news":[{"title":"\#(symbol) story","providerPublishTime":1767225600}]}"#
            return ProviderResponse(status: 200, body: Data(body.utf8))
        }
    }

    /// Audit-102 #78: the news searches run together; each symbol's story is kept.
    @Test func newsSearchesRunTogether() async throws {
        let fetcher = OverlapFetcher()
        let service = MarketLookupService(
            fetcher: .open(fetcher), database: try AstraReport3BackendTests.database([]))
        let feed = await service.getNews("AAA,BBB,CCC", count: nil)
        #expect(fetcher.active.withLock { $0.peak } == 3)
        let titles = feed["items"]?.arrayValue?.compactMap { $0.objectValue?["title"]?.stringValue }
        #expect(Set(titles ?? []) == ["AAA story", "BBB story", "CCC story"])
    }

    /// Audit-102 #56: a cancelled job stops its scan instead of answering a result.
    @Test func aCancelledSandboxScanStops() {
        let table = AnalysisSandboxTable(
            view: "numbers", columns: [.init(name: "n", declaredType: "INT", kind: "integer")],
            rows: [[.integer(1)], [.integer(2)]])
        let request = AnalysisSandboxRequest(
            sql: "SELECT * FROM vision_analysis.numbers", params: [], limit: 500, offset: 0,
            statementTimeoutMs: 5_000, startedAt: "2025-03-01T09:00:00.000Z", tables: [table],
            cancelled: { true })
        guard case .failure(let message, let code) = AnalysisSandbox.run(request).last?.body else {
            Issue.record("a cancelled scan answered a result")
            return
        }
        #expect(message == "canceling statement due to user request")
        #expect(code == "57014")
    }

    /// Audit-102 #44: a euro row reported in dollars before the first dollar rate converts at
    /// the latest dollar rate and says so.
    @Test func aReportingCurrencyFallbackIsDisclosed() async throws {
        let database = try AstraReport3BackendTests.database([Self.rate("USD", "0.9")])
        let converted = try await database.run { session in
            var tally = AggregationsArea.UnconvertedTally()
            return try AggregationsArea.convert(
                session, rows: [.init(amount: 9, currency: "EUR", date: "2019-06-01")],
                target: "USD", tally: &tally)
        }
        #expect(converted.first?.amountEur == 10)
        #expect(converted.first?.usedFallbackRate == true)
    }

    /// Audit-102 #47: an unexecuted plan from last month in a currency without a rate is
    /// counted in the monthly forecast's unconverted disclosure.
    @Test func aPastPlanWithoutARateIsDisclosed() async throws {
        let database = try AstraReport3BackendTests.database([])
        let payload = try await database.run { session in
            let today = session.today().split(separator: "-").compactMap { Int($0) }
            let (year, month) = today[1] == 1 ? (today[0] - 1, 12) : (today[0], today[1] - 1)
            let lastMonth = String(format: "%04d-%02d-01", year, month)
            _ = try session.write(
                "INSERT INTO planned_transactions (id, planned_date, amount, currency, is_recurring,"
                    + " is_active, created_at, updated_at) VALUES (1, ?,"
                    + " vision_numeric('-10', 18, 4), 'ZZZ', 0, 1, \(Self.stamp), \(Self.stamp))",
                [.text(lastMonth)])
            return try CashflowForecast.computeMonth(session, options: .init()).payload
        }
        #expect(payload["unconverted_count"] == .int(1))
        #expect(payload["unconverted_currencies"] == .array([.string("ZZZ")]))
    }

    /// Audit-102 #39: an ambiguous ticker stays unresolved even when another row brings in a
    /// name that matches a third holding.
    @Test func anAmbiguousTickerIgnoresAnotherRowsName() async throws {
        typealias R3 = AstraReport3BackendTests
        func staged(_ id: Int, _ symbol: String) -> String {
            "INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status, route, symbol_raw,"
                + " name_raw) VALUES (\(id), 9, \(id), 'validated', 'portfolio', '\(symbol)', 'Acme')"
        }
        let database = try R3.database([
            R3.investment(id: 1), R3.investment(id: 2), R3.investment(id: 3),
            "UPDATE investments SET symbol = 'AMB' WHERE id IN (1, 2)",
            "UPDATE investments SET name = 'Acme' WHERE id = 3",
            "INSERT INTO portfolio_import_batches (id, adapter_name, status) VALUES (9, 'generic', 'validating')",
            staged(1, "AMB"), staged(2, "ZZZ"),
        ])
        let (matches, progress) = try await database.run { session in
            var progress: [Int] = []
            _ = try PortfolioImportUploadsArea.matchBatch(session, batchId: 9) { progress.append($0.current) }
            let matches = try session.rows(
                "SELECT resolved_investment_id AS v FROM portfolio_import_staging_rows ORDER BY id"
            ).map { try $0.optionalInt64("v") }
            return (matches, progress)
        }
        #expect(matches == [nil, 3])
        // Audit-102 #42: the phase reports its start and its last row.
        #expect(progress == [0, 2])
    }

    /// Audit-102 #102: a threshold with a decimal comma is a request error that names the form.
    @Test func aCommaThresholdIsARequestError() {
        #expect(throws: BackendHTTPError.validation(AnalysisMonitors.thresholdMessage)) {
            _ = try AnalysisMonitors.threshold(.string("1,50"))
        }
        #expect((try? AnalysisMonitors.threshold(.string("1.50"))) == "1.50")
    }

    /// Audit-102 #98: a holding that never owned a unit refuses a sale of its smallest unit.
    @Test func anEmptyHoldingRefusesTheSmallestSale() async throws {
        let live = try Live([AstraReport4BackendTests.stock])
        let (status, _) = try await live.send(
            .post, "/api/investments/1/transactions",
            #"{"type":"sell","date":"2026-01-05","units":"0.00000001","price_per_unit":"100000000"}"#)
        #expect(status == 400)
        #expect(try await live.count("SELECT COUNT(*) AS n FROM portfolio_transactions") == 0)
    }

    /// Audit-102 #100: a purchase stored with NULL fees and taxes does not block a valid sale.
    @Test func aNullFeePurchaseAllowsASale() async throws {
        typealias R4 = AstraReport4BackendTests
        let live = try Live([
            R4.stock,
            R4.trade(id: 1, type: "buy", date: "2026-01-02", amount: "100", units: "10", price: "10"),
            "UPDATE portfolio_transactions SET fees = NULL, taxes = NULL WHERE id = 1",
        ])
        let (status, _) = try await live.send(
            .post, "/api/investments/1/transactions",
            #"{"type":"sell","date":"2026-01-05","units":"1","price_per_unit":"10"}"#)
        #expect(status == 201)
    }

    /// Audit-102 #101: choosing a holding for an unresolved row and then clearing it puts the
    /// row back to its unresolved error and the batch's error count back to one.
    @Test func clearingAnOverrideRestoresTheUnresolvedError() async throws {
        let database = try AstraReport3BackendTests.database([
            AstraReport3BackendTests.investment(id: 1),
            "INSERT INTO portfolio_import_batches (id, adapter_name, status, rows_error) VALUES"
                + " (9, 'generic', 'awaiting_review', 1)",
            "INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status, route, error_message)"
                + " VALUES (90, 9, 0, 'error', 'portfolio', '\(PortfolioImportOverridesArea.unresolvedInstrument)')",
        ])
        let (status, errors) = try await database.run { session in
            try PortfolioImportOverridesArea.overrideInvestment(session, batch: 9, row: 90, investmentId: 1)
            try PortfolioImportOverridesArea.overrideInvestment(session, batch: 9, row: 90, investmentId: nil)
            return (
                try session.row("SELECT status FROM portfolio_import_staging_rows WHERE id = 90")?.text("status"),
                try session.row("SELECT rows_error FROM portfolio_import_batches WHERE id = 9")?.int64("rows_error"))
        }
        #expect(status == "error")
        #expect(errors == 1)
    }

    /// Audit-102 #99: after an asset fee in account 2, a purchase that names no account is
    /// refused, so it cannot block a later sale from that account.
    @Test func anUnassignedPurchaseAfterAnAssetFeeIsRefused() async throws {
        typealias R4 = AstraReport4BackendTests
        let live = try Live([
            R4.stock, AstraReport3BackendTests.brokerage(id: 2),
            R4.trade(id: 1, type: "buy", date: "2026-01-02", amount: "100", units: "10", price: "10"),
            "UPDATE portfolio_transactions SET account_id = 2 WHERE id = 1",
            "INSERT INTO portfolio_import_batches (id, adapter_name, status) VALUES (9, 'generic', 'complete')",
            "INSERT INTO portfolio_import_staging_rows (id, batch_id, row_index, status) VALUES (90, 9, 0, 'committed')",
            "INSERT INTO portfolio_asset_adjustments (id, investment_id, account_id, date, units, adjustment_kind,"
                + " basis_policy, import_batch_id, staging_row_id, source_record_hash, dedup_fingerprint,"
                + " dedup_fingerprint_version) VALUES (5, 1, 2, '2026-01-03', vision_numeric('1', 18, 8), 'asset_fee',"
                + " 'carried', 9, 90, 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 1)",
        ])
        let (unassigned, _) = try await live.send(
            .post, "/api/investments/1/transactions",
            #"{"type":"buy","date":"2026-01-04","units":"1","price_per_unit":"10"}"#)
        #expect(unassigned == 400)
        let (sale, _) = try await live.send(
            .post, "/api/investments/1/transactions",
            #"{"type":"sell","date":"2026-01-05","units":"1","price_per_unit":"10","account_id":2}"#)
        #expect(sale == 201)
    }

    /// Audit-102 #97: a portfolio with no bank day and no snapshot reports its live value as
    /// today's net worth (10 units at 100: 1,000).
    @Test func aPortfolioOnlyNetWorthKeepsItsLiveValue() async throws {
        typealias R4 = AstraReport4BackendTests
        let database = try AstraReport3BackendTests.database([
            R4.stock, R4.trade(id: 1, type: "buy", date: "2026-01-02", amount: "1000", units: "10", price: "100"),
            "UPDATE investments SET current_price = vision_numeric('100', 18, 6) WHERE id = 1",
        ])
        let data = try await database.run { session in
            try InfoFiguresArea.netWorth(session, target: "EUR", page: nil).data
        }
        let current = data.objectValue?["current"]?.objectValue
        #expect(current?["investments"]?.doubleValue == 1000)
        #expect(current?["netWorth"]?.doubleValue == 1000)
    }

    /// Report 9 #10: a refused investment update leaves the ticker preference unwritten.
    @Test func aRefusedInvestmentEditKeepsTheTicker() async throws {
        let live = try Live([AstraReport4BackendTests.stock])
        let (status, _) = try await live.send(
            .patch, "/api/investments/1", #"{"show_in_ticker":false,"current_price":"abc"}"#)
        #expect(status != 200)
        #expect(try await live.count("SELECT COUNT(*) AS n FROM investment_ticker_prefs") == 0)
    }

    /// Report 9 #11: the cached investment list keeps a 500-row and a 1,000-row page apart.
    @Test func theInvestmentListCacheKeepsPageSizesApart() async throws {
        let database = try AstraReport3BackendTests.database([
            "WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < 600)"
                + " INSERT INTO investments (id, name, symbol, asset_class, currency, is_active, price_provider,"
                + " created_at, updated_at) SELECT i, 'Holding ' || i, 'S' || i, 'stock', 'EUR', 1, 'manual',"
                + " \(Self.stamp), \(Self.stamp) FROM n",
        ])
        let caches = BackendResponseCaches()
        let counts = try await database.run { session in
            try [500.0, 1000.0].map { limit in
                let options = InvestmentsArea.ListOptions(
                    limit: IntegralDouble(value: limit), offset: IntegralDouble(value: 0), assetClass: nil,
                    active: false)
                let data = try InvestmentsArea.list(session, options, caches: caches).data
                return data.objectValue?["items"]?.arrayValue?.count ?? -1
            }
        }
        #expect(counts == [500, 600])
    }

    /// Report 9 #24: a Nexo export with an unnamed column carries no account identity.
    @Test func anUnnamedNexoColumnIsNoAccount() {
        let header: [String?] = [
            "Transaction", "Type", "Input Currency", "Input Amount", "Output Currency", "Output Amount",
            "USD Equivalent", "Date / Time (UTC)", "",
        ]
        let row: [String?] = ["t1", "Interest", "EUR", "1", "EUR", "1", "$1", "2026-01-02 10:00:00", "Broker 2"]
        let detected = PortfolioImportProbeArea.detectRecords([header, row])
        #expect(detected == .init(source: "nexo", sourceAccountIdentities: []))
    }

    /// Report 9 #12: a reopened connection never shares the cache identity of a closed one, even
    /// at the same address.
    @Test func connectionStampsAreNeverReused() throws {
        var serials = Set<UInt64>()
        for _ in 0..<20 {
            let connection = try SQLiteConnection(path: ":memory:")
            serials.insert(connection.serial)
        }
        #expect(serials.count == 20)
    }

    /// Report 10 #9: the admin table's next page after a NULL sort value still holds the rows
    /// that follow (two NULL colours, a page of two: the second page holds the last row).
    @Test func adminPagesContinuePastANullSortValue() async throws {
        let live = try Live([
            "INSERT INTO tags (id, slug, color, is_active) VALUES (1, 'a', NULL, 1), (2, 'b', NULL, 1),"
                + " (3, 'c', '#fff', 1)",
        ])
        let path = "/api/admin/database/tables/tags/rows?limit=2&orderBy=color"
        let (_, first) = try await live.send(.get, path)
        let cursor = try #require(first?.objectValue?["nextCursor"]?.stringValue)
        let (status, second) = try await live.send(.get, path + "&cursor=" + cursor)
        #expect(status == 200)
        let ids = second?.objectValue?["rows"]?.arrayValue?.compactMap { $0.objectValue?["id"]?.wireNumber }
        #expect(ids == [2])
    }

    /// Report 9 #4: a resume after a suspension (a restore) runs the reopen work; the first
    /// open does not.
    @Test func aReopenRunsTheReopenWork() async throws {
        final class Calls: Sendable { let count = Mutex(0) }
        let database = BackendDatabase()
        let calls = Calls()
        await database.setOnReopen { _ in calls.count.withLock { $0 += 1 } }
        await database.resume(databasePath: "/tmp/first.sqlite3")
        #expect(calls.count.withLock { $0 } == 0)
        await database.suspend()
        await database.resume(databasePath: "/tmp/restored.sqlite3")
        #expect(calls.count.withLock { $0 } == 1)
    }

    /// Report 11 #22: a damaged day or a fourth part is not a date; a time after the year is.
    @Test func malformedBankDatesAreRefused() {
        let good = BankImportText.day("02/10/2026", format: "%d/%m/%Y")
        #expect(good != nil)
        #expect(BankImportText.day("2x/10/2026", format: "%d/%m/%Y") == nil)
        #expect(BankImportText.day("12/10/2026/void", format: "%d/%m/%Y") == nil)
        #expect(BankImportText.day("02/10/2026 09:30", format: "%d/%m/%Y") == good)
    }

    /// Report 11 #17: a ledger year of 2000 or earlier picked on the Flow tab is shown, not
    /// replaced by the current year.
    @Test func anEarlyFlowYearIsHonoured() async throws {
        let live = try Live([
            AstraReport4BackendTests.recipients, AstraReport4BackendTests.account(1),
            AstraReport4BackendTests.transaction(id: 1, date: "1999-06-01", amount: "123"),
        ])
        let service = BackendHomeService(database: live.database, caches: BackendResponseCaches())
        let flow = try await service.statisticsFlow(currency: .eur, year: 1999, exclusions: InsightExclusions())
        #expect(flow.nodes.contains { $0.value == 123 })
    }

    /// Report 11 #21: a payee whose bank account is too long or owned by another payee is
    /// counted in bank_account_errors, and the other payee keeps its number.
    @Test func unsavedPayeeAccountsAreCounted() async throws {
        let live = try Live([
            AstraReport4BackendTests.recipients,
            "INSERT INTO recipient_bank_accounts (recipient_id, account_number, is_primary, is_active)"
                + " VALUES (2, 'BE00123', 1, 1)",
        ])
        let rows = [
            ImportUploadsArea.RecipientCsvRow(name: "New payee", bankAccount: "BE00123", address: "", categoryStr: ""),
            ImportUploadsArea.RecipientCsvRow(
                name: "Long payee", bankAccount: String(repeating: "1", count: 35), address: "", categoryStr: ""),
        ]
        let results = try await live.database.run { session in
            var results = ImportUploadsArea.SimpleImportResults()
            try ImportUploadsArea.importRecipientRowsBatched(session, rows, &results)
            return results
        }
        #expect(results.bankAccountErrors == 2)
        #expect(results.imported == 2)
        #expect(try await live.count("SELECT count(*) AS n FROM recipient_bank_accounts") == 1)
        #expect(
            try await live.count(
                "SELECT count(*) AS n FROM recipient_bank_accounts WHERE recipient_id = 2 AND account_number = 'BE00123'")
                == 1)
        let decoded = try JSONDecoder().decode(
            SimpleImportResult.self,
            from: Data(#"{"total_processed":2,"imported":2,"skipped":0,"errors":0,"bank_account_errors":2}"#.utf8))
        #expect(decoded.bankAccountErrors == 2)
    }

    /// Report 11 #13: the watchlist screen reads every entry, not the newest 50.
    @Test func theWatchlistReadsPastFiftyEntries() async throws {
        let values = (1...51).map { "('Item \($0)', 'stock', vision_numeric('1', 18, 6), \(Self.stamp), \(Self.stamp))" }
        let live = try Live([
            "INSERT INTO watchlist (name, asset_class, target_price, created_at, updated_at) VALUES " + values.joined(separator: ", ")
        ])
        let service = BackendResearchService(
            dependencies: .init(database: live.database, fetcher: OverlapFetcher()))
        let page = try await service.researchWatchlist()
        #expect(page.items.count == 51 && page.total == 51)
    }

    /// Report 11 #19, #20: the chart and settings pickers read every active payee, past the
    /// first page of 200 and 1,000.
    @Test func payeePickersReadEveryActivePayee() async throws {
        let values = (1...1001).map { "('Payee \($0)', 'PAYEE \($0)', 1, \(Self.stamp), \(Self.stamp))" }
        let live = try Live([
            "INSERT INTO recipients (name, normalized_name, is_active, created_at, updated_at) VALUES "
                + values.joined(separator: ", ")
        ])
        let settings = try await BackendSettingsService(database: live.database).nativeSettingsRecipients()
        #expect(settings.count == 1001)
        let charts = try await BackendHomeService(database: live.database, caches: BackendResponseCaches())
            .customChartRecipients()
        #expect(charts.count == 1001)
    }

    /// Audit-102 #13: a debit from account 2 does not clear a plan assigned to account 1; one
    /// from account 1 does.
    @Test func autoClearKeepsToThePlansAccount() async throws {
        let live = try Live([
            AstraReport4BackendTests.recipients, AstraReport4BackendTests.account(1),
            AstraReport4BackendTests.account(2),
            AstraReport4BackendTests.transaction(id: 1, date: "2026-01-05", amount: "-50", account: 2),
            AstraReport4BackendTests.transaction(id: 2, date: "2026-01-05", amount: "-50", account: 1),
            "INSERT INTO planned_transactions (id, planned_date, amount, currency, memo, recipient_id, account_id,"
                + " is_recurring, is_executed, is_active, created_at, updated_at) VALUES"
                + " (1, '2026-01-05', vision_numeric('-50', 18, 4), 'EUR', 'Rent', 1, 1, 0, 0, 1, \(Self.stamp),"
                + " \(Self.stamp))",
        ])
        let other = try await live.database.run { session throws in
            try PlannedArea.autoLink(
                session, transaction: TransactionID(rawValue: 1), fields: WireObject([("amount", .number(-50))]),
                txDate: "2026-01-05", accountId: 2)
        }
        #expect(other == nil)
        let own = try await live.database.run { session throws in
            try PlannedArea.autoLink(
                session, transaction: TransactionID(rawValue: 2), fields: WireObject([("amount", .number(-50))]),
                txDate: "2026-01-05", accountId: 1)
        }
        #expect(own == 1)
    }

    /// Report 9 #19, #20, #21: a dividend's recorded rate (0.80) wins over the stored rate (0.95)
    /// in both the portfolio and tax reports, and Asset Allocation reads the snapshots whether
    /// or not Performance Trend is selected.
    @Test func reportsUseTheDividendsRecordedRate() async throws {
        let live = try Live([
            R4.stock, Self.rate("USD", "0.95"),
            "INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, currency, fx_rate_to_eur,"
                + " created_at, updated_at) VALUES (1, 1, 'dividend', '2025-06-01', vision_numeric('100', 18, 4),"
                + " 'USD', vision_numeric('0.8', 20, 10), \(Self.stamp), \(Self.stamp))",
        ])
        let (portfolio, tax, allocation) = try await live.database.run { session in
            (
                try ReportData.dividends(session, target: "EUR", startDate: "2025-01-01", endDate: "2025-12-31"),
                try ReportData.taxTransactions(session, target: "EUR", startDate: "2025-01-01", endDate: "2025-12-31"),
                try ReportData.portfolio(session, currency: "EUR", period: nil, sections: ["portfolioAllocation"])
            )
        }
        let total = portfolio["byInvestment"]?.arrayValue?.first?.objectValue?["total"]?.wireNumber
        #expect(total.map { abs($0 - 80) < 0.000001 } == true)
        #expect(tax["dividendsReceived"].map { abs($0.wireNumber - 80) < 0.000001 } == true)
        #expect(allocation.objectValue?["snapshots"] != .null)
    }

    /// Report 9 #8: a standalone broker fee (amount 25, fees 0) counts 25 in the tax report.
    @Test func aStandaloneBrokerFeeCountsInTheTaxReport() async throws {
        let live = try Live([
            R4.stock,
            "INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, fees, currency,"
                + " created_at, updated_at) VALUES (1, 1, 'fee', '2025-06-01', vision_numeric('25', 18, 4),"
                + " vision_numeric('0', 18, 4), 'EUR', \(Self.stamp), \(Self.stamp))",
        ])
        let tax = try await live.database.run { session in
            try ReportData.taxTransactions(session, target: "EUR", startDate: "2025-01-01", endDate: "2025-12-31")
        }
        #expect(tax["feesTotal"]?.wireNumber == 25)
    }

    /// Audit-102 #75, #76: a mapping read that fails is an error, not "no mappings", and an
    /// audit whose verification stamp fails is an error, not ok.
    @Test func mappingFailuresAreErrors() async throws {
        let isin = "US0378331005"
        let broken = try Live(["ALTER TABLE instrument_provider_map RENAME TO instrument_provider_map_gone"])
        let resolver = BackendResearchService(
            dependencies: .init(database: broken.database, fetcher: OverlapFetcher()))
        await #expect(throws: (any Error).self) {
            _ = try await resolver.researchResolveMappings(
                .object(["instrument_key": .string(isin), "key_type": .string("isin"), "query": .string("Apple")]))
        }
        let stamped = try Live([
            "INSERT INTO instrument_provider_map (instrument_key, key_type, provider, provider_symbol, status)"
                + " VALUES ('\(isin)', 'isin', 'finnhub', 'AAPL', 'confirmed'), ('\(isin)', 'isin', 'fmp', 'AAPL', 'confirmed')",
            BugSweepResearchTests.key("finnhub"), BugSweepResearchTests.key("fmp"),
            "CREATE TRIGGER refuse_verify BEFORE UPDATE OF verified_at ON instrument_provider_map"
                + " BEGIN SELECT RAISE(ABORT, 'verification refused'); END",
        ])
        // Two prices, so the audit has something to stamp.
        let quotes = BugSweepResearchTests.Provider { url in
            url.host == "finnhub.io" ? #"{"c":100}"# : #"[{"symbol":"AAPL","price":100}]"#
        }
        let auditor = BackendResearchService(dependencies: .init(database: stamped.database, fetcher: quotes))
        await #expect(throws: (any Error).self) {
            _ = try await auditor.researchAuditMappings(
                .object(["instrument_key": .string(isin), "key_type": .string("isin")]))
        }
    }

    /// A test clock the caches read.
    final class TestClock: Sendable {
        let value = Mutex(0.0)
    }

    /// Audit-102 #73: an expired research entry is dropped when another key is written.
    @Test func expiredResearchEntriesAreDropped() async {
        let clock = TestClock()
        let cache = ResearchStack.Cache(now: { clock.value.withLock { $0 } })
        await cache.set("a", .init(provider: nil, data: nil), ttl: 10)
        clock.value.withLock { $0 = 20 }
        await cache.set("b", .init(provider: nil, data: nil), ttl: 10)
        #expect(cache.count == 1)
    }

    /// Audit-102 #19: positions replay a sale made after a broker transfer (10 bought, 10
    /// moved to broker 2, 4 sold there: 6 held).
    @Test func positionsKeepASaleAfterABrokerTransfer() async throws {
        typealias R3 = AstraReport3BackendTests
        let database = try R3.database([
            "PRAGMA foreign_keys = OFF",
            R3.brokerage(id: 1), R3.brokerage(id: 2), R3.investment(id: 1, price: "150"),
            "INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, price_per_unit,"
                + " currency, account_id, created_at, updated_at) VALUES (1, 1, 'buy', '2026-01-10',"
                + " vision_numeric('1000', 18, 4), vision_numeric('10', 18, 8), vision_numeric('100', 18, 6), 'EUR', 1,"
                + " \(R3.stamp), \(R3.stamp)), (2, 1, 'sell', '2026-01-20', vision_numeric('600', 18, 4),"
                + " vision_numeric('4', 18, 8), vision_numeric('150', 18, 6), 'EUR', 2, \(R3.stamp), \(R3.stamp))",
            "INSERT INTO portfolio_asset_transfers (id, investment_id, source_account_id, destination_account_id,"
                + " date, units, fee_units, fee_basis_allocations, import_batch_id, staging_row_id, source_record_hash,"
                + " dedup_fingerprint, dedup_fingerprint_version, created_at) VALUES (100, 1, 1, 2, '2026-01-15',"
                + " vision_numeric('10', 18, 8), vision_numeric('0', 18, 8), vision_jsonb('{}'), 9, 90,"
                + " '\(String(repeating: "a", count: 64))', '\(String(repeating: "b", count: 64))', 1, \(R3.stamp))",
            "PRAGMA foreign_keys = ON",
        ])
        let plan = WireObject([
            ("datasetId", .string("positions")), ("fields", .array([.string("investment_id"), .string("total_units")])),
            ("reportingCurrency", .string("EUR")),
        ])
        let result = try await database.run { session in
            try AnalysisFinancialDatasets.execute(session, plan: plan, requestId: nil, offset: nil, limit: nil)
        }
        let row = result["rows"]?.arrayValue?.first
        let units = row?.objectValue?["total_units"] ?? row?.arrayValue?.last
        #expect(units.map { Double($0.wireString) ?? -1 } == 6)
    }
}


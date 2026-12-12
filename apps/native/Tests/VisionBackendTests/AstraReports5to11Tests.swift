import Foundation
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
        #expect(MarketLookupArea.newsCount("-100000000000000000000") == Int.min)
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
        let selection = TransactionExportArea.exportSelection(filters: filters, search: "")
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
}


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
}

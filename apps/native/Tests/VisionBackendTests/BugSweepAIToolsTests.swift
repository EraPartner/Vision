import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Bug sweep of December 2026, the local AI (A13): the tools of the chat, the prompts and the
/// investigations, each against a freshly migrated database on a fixed day.
@Suite struct BugSweepAIToolsTests {
    typealias R4 = AstraReport4BackendTests

    /// An Ollama that answers `/api/chat` with the given replies in order (the last one again when
    /// they run out) and keeps the request bodies.
    final class ScriptedOllama: OllamaFetching {
        /// A reply that never comes: the call ends when its task is cancelled.
        static let never = "never"

        private let replies: [String]
        private let sent = Mutex<[WireObject]>([])
        private let waiting = AsyncStream<Void>.makeStream()

        init(_ replies: [String] = []) { self.replies = replies }

        var requests: [WireObject] { sent.withLock { $0 } }

        /// The text of every message with `role` in one request.
        func texts(_ request: Int, role: String) -> [String] {
            (requests[request]["messages"]?.arrayValue ?? []).compactMap(\.objectValue)
                .filter { $0["role"]?.stringValue == role }.compactMap { $0["content"]?.stringValue }
        }

        func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
            throw UnavailableOllamaFetcher.Unavailable(url: url)
        }

        func post(_ url: URL, json: Data, timeoutMs: Int) async throws -> ProviderResponse {
            guard url.path == "/api/chat", !replies.isEmpty else { throw UnavailableOllamaFetcher.Unavailable(url: url) }
            let index = sent.withLock { sent in
                sent.append(WireValue.parse(json)?.objectValue ?? WireObject())
                return sent.count - 1
            }
            let reply = replies[min(index, replies.count - 1)]
            if reply == Self.never {
                waiting.continuation.yield()
                for await _ in AsyncStream<Void>(bufferingPolicy: .unbounded, { _ in }) {}
                throw CancellationError()
            }
            return ProviderResponse(status: 200, body: Data(reply.utf8))
        }

        /// Waits until a call has begun to wait for a reply that never comes.
        func hasBegunToWait() async { for await _ in waiting.stream { return } }

        func resolve(_ host: String) throws -> [String] { ["127.0.0.1"] }

        static func answer(_ content: String, doneReason: String = "stop") -> String {
            WireValue.object(WireObject([
                ("message", .object(WireObject([("role", .string("assistant")), ("content", .string(content))]))),
                ("done", .bool(true)), ("done_reason", .string(doneReason)),
            ])).jsonText
        }

        static func call(_ tool: String, _ args: String = "{}") -> String {
            #"{"message":{"role":"assistant","content":"","tool_calls":[{"function":{"name":"\#(tool)","arguments":\#(args)}}]},"done":true}"#
        }
    }

    static func database(today: String = "2026-12-24", _ seed: [String]) throws -> BackendDatabase {
        let file = try ParityTests.migratedDatabase(seed: seed)
        // Every read of the clock is a millisecond later, so that messages keep their order.
        let now = Mutex(Int64(PriceHistory.noon(today)))
        return BackendDatabase(
            path: file.path, time: ParityTests.recorderTime, wall: {
                SQLTimestamps.Instant(ms: now.withLock { now in
                    now += 1
                    return now
                })
            },
            attachmentsDirectory: file.deletingLastPathComponent().path + "/attachments")
    }

    /// The answer of one tool as the model asks for it: its rows and its `meta`.
    static func tool(
        _ database: BackendDatabase, _ name: String, _ args: [(String, WireValue)] = []
    ) async throws -> (rows: [WireObject], meta: WireObject) {
        let result = await AiChatTools.dispatch(name, .object(WireObject(args)), AiChatTools.Context(database: database)).result
        let answer = try #require(result.objectValue)
        #expect(answer["ok"] == .bool(true), "\(result.jsonText)")
        return (
            (answer["data"]?.arrayValue ?? []).compactMap(\.objectValue), answer["meta"]?.objectValue ?? WireObject()
        )
    }

    static func range(_ from: String, _ to: String) -> [(String, WireValue)] {
        [("from", .string(from)), ("to", .string(to))]
    }

    /// An active transaction; `more` adds columns.
    static func transaction(
        _ id: Int, _ date: String, _ amount: String, currency: String = "EUR", category: Int? = nil,
        recipient: Int = 1, account: Int = 1, more: [(String, String)] = []
    ) -> String {
        let columns: [(String, String)] = [
            ("id", "\(id)"), ("date", "'\(date)'"), ("amount", "vision_numeric('\(amount)', 18, 4)"),
            ("currency", "'\(currency)'"), ("recipient_id", "\(recipient)"), ("account_id", "\(account)"),
            ("category_id", category.map(String.init) ?? "NULL"), ("is_active", "1"), ("created_at", R4.stamp),
            ("updated_at", R4.stamp),
        ] + more
        return "INSERT INTO transactions (\(columns.map { $0.0 }.joined(separator: ", "))) VALUES"
            + " (\(columns.map { $0.1 }.joined(separator: ", ")))"
    }

    static func setting(_ key: String, _ json: String) -> String {
        "INSERT INTO user_settings (key, value, updated_at) VALUES ('\(key)', vision_jsonb('\(json)'), \(R4.stamp))"
    }

    static let categories =
        "INSERT INTO categories (id, general, detail, name, created_at, updated_at) VALUES"
        + " (901, 'Home', 'Groceries', 'Groceries', \(R4.stamp), \(R4.stamp)),"
        + " (911, 'Home', 'Rent', 'Rent', \(R4.stamp), \(R4.stamp))"

    static let base = [R4.recipients, R4.account(1), R4.account(2), categories]

    // MARK: - Amounts and transfers (A13-1, A13-2)

    /// 100 EUR and 90 USD at 0.85 are 176.50, as Statistics says, in every tool that adds up.
    @Test func spendingToolsAddUpInTheDisplayCurrency() async throws {
        let database = try Self.database(Self.base + [
            BugSweepPlannedTests.rate("USD", "0.85"),
            Self.transaction(1, "2026-07-02", "-100", category: 901),
            Self.transaction(2, "2026-07-03", "-90", currency: "USD", category: 901),
            Self.transaction(3, "2026-07-04", "-10000", currency: "JPY", category: 911),
        ])
        let july = Self.range("2026-07-01", "2026-07-31")
        let pivot = try await database.run { session in
            try AggregationsArea.categoryPivotData(
                session, target: "EUR", excludedCategoryIds: [], excludedRecipientIds: [], startDate: "2026-07-01",
                endDate: "2026-07-31").json
        }
        let shown = pivot["categoryPivot"]?.objectValue?["2026-07"]?.arrayValue?.first?.objectValue?["expense"]
        #expect(shown?.wireNumber == -176.5)

        for name in ["getSpendByCategory", "getTopRecipients", "getMonthlyCategoryBreakdown"] {
            let answer = try await Self.tool(database, name, july)
            #expect(answer.rows.map { $0["total"]?.wireNumber } == [176.5], "\(name)")
            #expect(answer.meta["currency"] == .string("EUR"))
            #expect(answer.meta["unconvertedCount"] == .int(1), "\(name)")
            #expect(answer.meta["unconvertedCurrencies"] == .array([.string("JPY")]))
        }
        let trend = try await Self.tool(database, "getSpendTrendForCategory", [("categoryId", .int(901))])
        #expect(trend.rows.map { $0["total"]?.wireNumber } == [176.5])
        let years = try await Self.tool(database, "getYearOverYearComparison", [("year", .int(2026))])
        #expect(years.rows.map { $0["2026"]?.wireNumber } == [176.5])
        #expect(years.meta["unconvertedCount"] == .int(1))

        let largest = try await Self.tool(database, "getLargestTransactions", july)
        #expect(largest.rows.map { $0["amount"]?.wireNumber } == [-100, -76.5])
        #expect(largest.rows.last?["originalAmount"]?.wireNumber == -90)
        #expect(largest.rows.last?["originalCurrency"] == .string("USD"))
        let list = try await Self.tool(database, "getTransactionsInRange", july)
        #expect(list.rows.first?["amount"] == .null, "10,000 JPY without a rate is not 10,000 EUR")
        #expect(list.rows.first?["originalCurrency"] == .string("JPY"))
    }

    /// The tools label their amounts with the display currency of the settings.
    @Test func spendingToolsFollowTheDisplayCurrency() async throws {
        let database = try Self.database(Self.base + [
            BugSweepPlannedTests.rate("USD", "0.80"),
            Self.setting("app_settings", #"{"defaultCurrency":"USD"}"#),
            Self.transaction(1, "2026-07-02", "-100", category: 901),
        ])
        let answer = try await Self.tool(database, "getSpendByCategory", Self.range("2026-07-01", "2026-07-31"))
        #expect(answer.rows.map { $0["total"]?.wireNumber } == [125])
        #expect(answer.meta["currency"] == .string("USD"))
    }

    /// A move to the savings account, an opening balance and a correction are no spending, unless
    /// the setting counts transfers.
    @Test func spendingToolsLeaveOutTransfers() async throws {
        let seed = Self.base + [
            Self.transaction(1, "2026-06-02", "-300", category: 901),
            Self.transaction(2, "2026-06-03", "-5000", more: [("is_transfer", "1"), ("transfer_source", "'manual'")]),
            Self.transaction(3, "2026-06-03", "5000", account: 2, more: [("is_transfer", "1"), ("transfer_source", "'manual'")]),
            Self.transaction(4, "2026-06-01", "-40", more: [("is_transfer", "1"), ("transfer_source", "'opening'")]),
            Self.transaction(5, "2026-06-04", "-7", more: [("is_transfer", "1"), ("transfer_source", "'adjustment'")]),
        ]
        let june = Self.range("2026-06-01", "2026-06-30")
        let database = try Self.database(seed)
        for name in ["getSpendByCategory", "getTopRecipients", "getMonthlyCategoryBreakdown"] {
            #expect(try await Self.tool(database, name, june).rows.map { $0["total"]?.wireNumber } == [300], "\(name)")
        }
        #expect(try await Self.tool(database, "getLargestTransactions", june).rows.map { $0["id"]?.wireNumber } == [1])
        #expect(try await Self.tool(database, "getYearOverYearComparison", [("year", .int(2026))]).rows.count == 1)
        let list = try await Self.tool(database, "getTransactionsInRange", june)
        #expect(list.rows.count == 5)
        #expect(list.rows.count { $0["isTransfer"] == .bool(true) } == 4)

        let including = try Self.database(seed + [Self.setting("includeTransfers", "true")])
        let all = try await Self.tool(including, "getTopRecipients", june)
        #expect(all.rows.map { $0["total"]?.wireNumber } == [5347])
    }

    // MARK: - Lists (A13-12, A13-23)

    @Test func listsSayWhenThereIsMore() async throws {
        let database = try Self.database(Self.base + (1...3).map { Self.transaction($0, "2026-06-0\($0)", "-\($0)") })
        let june = Self.range("2026-06-01", "2026-06-30")
        for (name, args) in [
            ("getTransactionsInRange", june), ("searchTransactions", [("query", .string("Seeded"))]),
            ("getUncategorisedTransactions", []),
        ] {
            let two = try await Self.tool(database, name, args + [("limit", .int(2))])
            #expect(two.rows.count == 2)
            #expect(two.meta["truncated"] == .bool(true), "\(name)")
            let all = try await Self.tool(database, name, args + [("limit", .int(3))])
            #expect(all.rows.count == 3)
            #expect(all.meta["truncated"] == .bool(false), "\(name)")
        }
        let uncategorised = try await Self.tool(database, "getUncategorisedTransactions", [("limit", .int(2))])
        #expect(uncategorised.meta["total"] == .int(3))
    }

    @Test func aNullDateIsADateLeftOut() async throws {
        let database = try Self.database(Self.base + [Self.transaction(1, "2026-06-01", "-1")])
        let found = try await Self.tool(
            database, "searchTransactions", [("query", .string("Seeded")), ("from", .null), ("to", .null)])
        #expect(found.rows.count == 1)
    }

    // MARK: - Balances, payees, patterns (A13-10, A13-11, A13-13)

    /// 10,000 without a rate is an unknown balance, not an empty account.
    @Test func balancesWithoutARateAreNamed() async throws {
        let database = try Self.database(Self.base + [
            "UPDATE accounts SET currency = 'JPY' WHERE id = 2",
            Self.transaction(1, "2026-06-01", "2000"),
            Self.transaction(2, "2026-06-01", "10000", currency: "JPY", account: 2),
        ])
        let balances = try await Self.tool(database, "getBankBalances")
        #expect(balances.meta["totalNetPosition"]?.wireNumber == 2000)
        #expect(balances.meta["unconvertedCount"] == .int(1))
        #expect(balances.meta["unconvertedCurrencies"] == .array([.string("JPY")]))
        let unknown = balances.rows.first { $0["accountId"] == .int(2) }
        #expect(unknown?["balance"] == .null)
        #expect(unknown?["unconvertedCurrencies"] == .array([.string("JPY")]))

        let year = Self.range("2026-01-01", "2026-12-31")
        for (name, args) in [("getMonthlySpend", year), ("getNetCashflow", year), ("getProjectedBalance", [])] {
            let answer = try await Self.tool(database, name, args)
            #expect(answer.meta["unconvertedCurrencies"] == .array([.string("JPY")]), "\(name)")
        }
    }

    /// Two payments of 100 and two refunds of 20: 100 on average. The listed id covers the aliases.
    @Test func payeeInsightsCountPaymentsAndAliases() async throws {
        let database = try Self.database(Self.base + [
            "UPDATE recipients SET primary_recipient_id = 1 WHERE id = 2",
            Self.transaction(1, "2026-06-01", "-100"), Self.transaction(2, "2026-06-02", "20"),
            Self.transaction(3, "2026-06-03", "-100", recipient: 2), Self.transaction(4, "2026-06-04", "20", recipient: 2),
        ])
        let listed = try #require(try await Self.tool(database, "getRecipientInsights").rows.first)
        #expect(listed["avgSpend"]?.wireNumber == 100)
        #expect(listed["count"] == .int(4))
        #expect(listed["recipientId"] == .int(1))
        for id in [1, 2] {
            let one = try await Self.tool(database, "getRecipientInsights", [("recipientId", .int(id))])
            #expect(one.rows.map { $0["count"] } == [.int(4)], "id \(id)")
        }
    }

    /// A salary is not a bill.
    @Test func recurringPatternsSayTheirDirection() async throws {
        let database = try Self.database(today: "2026-07-05", Self.base + (3...6).flatMap { month in
            [
                Self.transaction(month, "2026-0\(month)-25", "3200"),
                Self.transaction(10 + month, "2026-0\(month)-26", "-12.99", recipient: 2),
            ]
        })
        let found = try await Self.tool(database, "getRecurringDetected")
        let directions = Dictionary(uniqueKeysWithValues: found.rows.map {
            ($0["averageAmount"]?.wireNumber ?? 0, $0["direction"])
        })
        #expect(directions == [3200: .string("income"), 12.99: .string("expense")])
        #expect(found.meta["currency"] == nil)
    }

    // MARK: - Holdings without a value (A13-24)

    @Test func holdingsWithoutAPriceAreNamed() async throws {
        func stock(_ id: Int, price: String) -> String {
            "INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, is_active, price_provider,"
                + " created_at, updated_at) VALUES (\(id), 'Holding \(id)', 'H\(id)', 'stock', 'EUR', \(price), 1,"
                + " 'manual', \(R4.stamp), \(R4.stamp))"
        }
        func bought(_ id: Int) -> String {
            R4.trade(id: id, type: "buy", date: "2026-01-02", amount: "100", units: "10", price: "10")
                .replacingOccurrences(of: "VALUES (\(id), 1,", with: "VALUES (\(id), \(id),")
        }
        let database = try Self.database([
            R4.recipients, stock(1, price: "vision_numeric('10', 18, 6)"), stock(2, price: "NULL"), bought(1), bought(2),
        ])
        let owned = try await Self.tool(database, "getPortfolioHoldings")
        #expect(owned.meta["totalPositions"] == .int(2))
        let unknown = try #require(owned.rows.first { $0["id"] == .int(2) })
        #expect(unknown["marketValue"] == .null && unknown["valuationUnavailable"] == .bool(true))
        #expect(unknown["units"]?.wireNumber == 10)
        for name in ["getPortfolioHoldings", "getAssetAllocation", "getUnrealizedGains"] {
            let answer = try await Self.tool(database, name)
            #expect(answer.meta["unavailableCount"] == .int(1), "\(name)")
            #expect(answer.meta["unavailableHoldings"] == .array([.string("Holding 2")]), "\(name)")
        }
    }

    // MARK: - What the model reads (A13-3, A13-17)

    static func turn(
        _ service: AiChatService, _ message: String, chat: String? = nil, retry: Bool = false, useTools: Bool = true
    ) async throws -> AiChatService.Turn {
        try await service.runTurn(
            conversationId: chat, message: message, model: "llama3.1:8b", useTools: useTools, preCallTool: nil,
            retryLastTurn: retry, streaming: false, onEvent: nil)
    }

    @Test func theModelIsToldTheCurrentDay() async throws {
        let ollama = ScriptedOllama([ScriptedOllama.answer("Nothing yet.")])
        let service = AiChatService(database: try Self.database([]), stack: AiChatStack(fetcher: ollama))
        _ = try await Self.turn(service, "What did I spend this month?")
        let system = try #require(ollama.texts(0, role: "system").first)
        #expect(system.hasSuffix("Today is 2026-12-24 (Thursday)."))
        #expect(system.count <= 4_500, "the Apple model reads no more of it")
    }

    /// Three long tool results leave the question in place.
    @Test func theAppleModelKeepsTheQuestion() {
        func message(_ role: String, _ content: String) -> WireValue {
            .object(WireObject([("role", .string(role)), ("content", .string(content))]))
        }
        let question = "Compare my spending this year with last year"
        let long = (1...3).map { message("tool", "\($0)" + String(repeating: "x", count: 2_000)) }
        let fitted = AppleFoundationModel.fit(WireObject([
            ("messages", .array([message("system", "S"), message("user", "old"), message("user", question)] + long)),
        ]))
        let kept = (fitted["messages"]?.arrayValue ?? []).compactMap(\.objectValue).map(AppleFoundationModel.contentText)
        #expect(kept.map { $0.prefix(2) } == ["S", "Co", "2x", "3x"])
        #expect(kept[1] == question)
    }

    // MARK: - Investigations (A13-5, A13-6, A13-7)

    /// The investigation routes with a scripted model.
    static func investigations(
        _ database: BackendDatabase, _ replies: [String]
    ) -> (service: AiInvestigationService, routes: RoutingAPITransport, ollama: ScriptedOllama) {
        let ollama = ScriptedOllama(replies)
        let service = AiInvestigationService(database: database, stack: AiChatStack(fetcher: ollama), research: nil)
        var backend = InProcessBackend()
        AiInvestigationsArea.register(&backend, service: service)
        return (service, RoutingAPITransport(backend: backend), ollama)
    }

    /// The job one route answers.
    static func job(
        _ routes: RoutingAPITransport, _ method: HTTPMethod, _ path: String = "", _ body: String? = nil
    ) async throws -> WireObject {
        let url = try #require(URL(string: "http://127.0.0.1:3002/api/ai-research/investigations" + path))
        let response = try await routes.send(
            APIRequest(
                method: method, url: url, headers: ["content-type": "application/json"], body: body.map { Data($0.utf8) }))
        let text = String(decoding: response.body, as: UTF8.self)
        #expect((200..<300).contains(response.status), "\(response.status) \(text)")
        return try #require(WireValue.parse(text)?.objectValue?["data"]?.objectValue)
    }

    static func question(_ text: String, workspace: String = "budgeting", depth: String = "quick") -> String {
        #"{"question":"\#(text)","route":"local","researchMode":"local-only","publicWebQuery":null,"publicSymbols":[],"#
            + #""publicMacroQueries":[],"clarification":null,"model":null,"depth":"\#(depth)","language":"en","#
            + #""savedAnalysisId":null,"scope":{"workspaces":["\#(workspace)"],"accountIds":[],"investmentIds":[],"#
            + #""dateFrom":null,"dateTo":null,"currency":"EUR","constraints":[]}}"#
    }

    /// The screen has the job while the model still works on it, and Cancel stops that work.
    @Test(.timeLimit(hangGuard(minutes: 2))) func aRunningInvestigationCanBeCancelled() async throws {
        let (service, routes, ollama) = Self.investigations(try Self.database([]), [ScriptedOllama.never])
        let created = try await Self.job(routes, .post, "", Self.question("What are my balances?"))
        #expect(created["state"] == .string("queued"))
        let path = "/" + (created["id"]?.stringValue ?? "")
        await ollama.hasBegunToWait()
        #expect(try await Self.job(routes, .get, path)["state"] == .string("running"))
        _ = try await Self.job(routes, .post, path + "/cancel")
        await service.finishRuns()
        let ended = try await Self.job(routes, .get, path)
        #expect(ended["state"] == .string("cancelled"))
        #expect(ended["result"] == .null)
        #expect(ollama.requests.count == 1)
    }

    /// Cancel at the question for the periods to compare ends the job.
    @Test func anInvestigationThatWaitsForAnAnswerCanBeCancelled() async throws {
        let (service, routes, _) = Self.investigations(try Self.database([]), [])
        let created = try await Self.job(routes, .post, "", Self.question("Compare my spending"))
        let path = "/" + (created["id"]?.stringValue ?? "")
        await service.finishRuns()
        #expect(try await Self.job(routes, .get, path)["state"] == .string("waiting"))
        #expect(try await Self.job(routes, .post, path + "/cancel")["state"] == .string("cancelled"))
        #expect(try await Self.job(routes, .get, path)["state"] == .string("cancelled"))
    }

    /// Refresh after a run without a model waits for the new answer instead of showing the old.
    @Test func refreshAnswersTheQueuedJobAndThenTheNewResult() async throws {
        let answer = #"{"schemaVersion":1,"status":"complete","depth":"quick","language":"en","summary":"Two accounts.","#
            + #""facts":[],"calculations":[],"interpretations":[],"assumptions":[],"missingInformation":[],"#
            + #""conflicts":[],"evidence":[],"analysisReference":null}"#
        let database = try Self.database([])
        let (offline, routes, _) = Self.investigations(database, [])
        let created = try await Self.job(routes, .post, "", Self.question("What are my balances?"))
        let path = "/" + (created["id"]?.stringValue ?? "")
        await offline.finishRuns()
        let first = try await Self.job(routes, .get, path)
        #expect(first["state"] == .string("partial"))
        #expect(first["result"] != .null)

        let (service, online, _) = Self.investigations(database, [ScriptedOllama.answer(answer)])
        let resumed = try await Self.job(online, .post, path + "/resume", #"{"clarification":"Refresh local evidence"}"#)
        #expect(resumed["state"] == .string("queued"))
        #expect(resumed["result"] == .null)
        await service.finishRuns()
        let second = try await Self.job(online, .get, path)
        #expect(second["state"] == .string("completed"))
        #expect(second["result"]?.objectValue?["summary"] == .string("Two accounts."))
    }
}

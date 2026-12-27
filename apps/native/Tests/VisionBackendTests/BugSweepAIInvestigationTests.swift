import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Bug sweep of December 2026, the local AI (A13): what an investigation reads and answers, the
/// documents it searches, and the ends of a chat turn.
@Suite struct BugSweepAIInvestigationTests {
    typealias Tools = BugSweepAIToolsTests
    typealias Ollama = BugSweepAIToolsTests.ScriptedOllama
    typealias R4 = AstraReport4BackendTests

    /// The finished investigation of one question, with its steps.
    static func investigate(
        _ database: BackendDatabase, _ ollama: Ollama, _ question: String, workspace: String = "budgeting",
        depth: String = "quick", from: String? = nil, to: String? = nil, web: String? = nil
    ) async throws -> (job: WireObject, steps: [WireObject]) {
        func quoted(_ text: String?) -> String { text.map { "\"\($0)\"" } ?? "null" }
        var body = Tools.question(question, workspace: workspace, depth: depth)
            .replacingOccurrences(of: #""dateFrom":null,"dateTo":null"#, with: #""dateFrom":\#(quoted(from)),"dateTo":\#(quoted(to))"#)
        if let web {
            body = body.replacingOccurrences(of: "local-only", with: "public-web")
                .replacingOccurrences(of: #""publicWebQuery":null"#, with: #""publicWebQuery":"\#(web)""#)
        }
        let service = AiInvestigationService(database: database, stack: AiChatStack(fetcher: ollama), research: nil)
        var backend = InProcessBackend()
        AiInvestigationsArea.register(&backend, service: service)
        let routes = RoutingAPITransport(backend: backend)
        let created = try await Tools.job(routes, .post, "", body)
        await service.finishRuns()
        let id = try #require(created["id"]?.stringValue)
        let job = try await Tools.job(routes, .get, "/" + id)
        return (job, (job["steps"]?.arrayValue ?? []).compactMap(\.objectValue))
    }

    static func missing(_ job: WireObject) -> [String] {
        (job["result"]?.objectValue?["missingInformation"]?.arrayValue ?? []).compactMap(\.stringValue)
    }

    static func add(
        _ database: BackendDatabase, _ text: String, stack: AiChatStack = AiChatStack(fetcher: Ollama()),
        model: String? = nil
    ) async throws -> SQLRow {
        try await AiResearchIngest.ingest(
            database, stack: stack, title: "Broker letter", sourceName: "broker-letter.md", mediaType: "text/markdown",
            buffer: Data(text.utf8), embeddingModel: model)
    }

    // MARK: - The answer (A13-16)

    /// The model is told every key it has to write, and an answer with only those keys counts.
    @Test func theModelIsToldTheFormatOfTheAnswer() async throws {
        let ollama = Ollama([
            Ollama.answer(
                #"{"status":"complete","summary":"Two accounts.","facts":[{"text":"Main has 0.","evidenceIds":["tool:balances"]}]}"#)
        ])
        let (job, _) = try await Self.investigate(try Tools.database([]), ollama, "What are my balances?")
        #expect(job["state"] == .string("completed"))
        let result = try #require(job["result"]?.objectValue)
        #expect(result["summary"] == .string("Two accounts."))
        #expect(result["language"] == .string("en") && result["depth"] == .string("quick"))
        #expect(result["evidence"]?.arrayValue?.count == 1)
        let system = try #require(ollama.texts(0, role: "system").first)
        let format = try #require(ollama.requests[0]["format"]?.objectValue)
        let keys = try #require(format["properties"]?.objectValue?.keys)
        #expect(
            Set(keys) == [
                "status", "summary", "facts", "calculations", "interpretations", "assumptions", "missingInformation",
                "conflicts",
            ])
        for key in keys + ["evidenceIds", "text", "description"] { #expect(system.contains("\"\(key)\""), "\(key)") }
        #expect(system.count <= 4_500, "the Apple model reads no more of it")
        #expect(ollama.requests[0]["format"]?.jsonText.contains("tool:balances") == true)
    }

    /// A citation of evidence that does not exist is still no answer.
    @Test func anUnknownCitationIsRefused() async throws {
        let ollama = Ollama([
            Ollama.answer(#"{"status":"complete","summary":"S","facts":[{"text":"T","evidenceIds":["tool:other"]}]}"#)
        ])
        let (job, _) = try await Self.investigate(try Tools.database([]), ollama, "What are my balances?")
        #expect(job["state"] == .string("partial"))
    }

    // MARK: - What the model reads (A13-14)

    @Test func theModelReadsEveryHolding() async throws {
        let seed = (1...25).flatMap { id in
            [
                "INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, is_active, price_provider,"
                    + " created_at, updated_at) VALUES (\(id), 'Holding number \(id)', 'H\(id)', 'stock', 'EUR',"
                    + " vision_numeric('10', 18, 6), 1, 'manual', \(R4.stamp), \(R4.stamp))",
                R4.trade(id: id, type: "buy", date: "2026-01-02", amount: "100", units: "10", price: "10")
                    .replacingOccurrences(of: "VALUES (\(id), 1,", with: "VALUES (\(id), \(id),"),
            ]
        }
        let ollama = Ollama([Ollama.answer(#"{"status":"complete","summary":"S"}"#)])
        _ = try await Self.investigate(
            try Tools.database([R4.recipients] + seed), ollama, "What is my largest risk?", workspace: "portfolio")
        let prompt = try #require(ollama.texts(0, role: "user").first)
        let evidence = try #require(WireValue.parse(prompt)?.objectValue?["evidence"]?.arrayValue?.first?.objectValue)
        let result = try #require(evidence["result"]?.objectValue)
        #expect(result["meta"]?.objectValue?["totalPositions"] == .int(25))
        let listed = (1...25).filter { prompt.contains("Holding number \($0)\"") }.count
        #expect(listed == 25 || prompt.contains("truncated"), "\(listed) holdings without a mark")
    }

    /// Long results share what the window leaves, and the short ones stay whole.
    @Test func evidenceFitsTheWindow() throws {
        func step(_ id: String, _ length: Int) throws -> AiInvestigationRepository.Step {
            .init(
                stepId: id, state: "completed", attempt: 1,
                result: .object(WireObject([("ok", .bool(true)), ("data", .string(String(repeating: "x", count: length)))])),
                error: nil)
        }
        let items = AiInvestigationService.evidenceForModel(
            [try step("a", 9_000), try step("b", 50), try step("c", 9_000)], room: 5_000)
        #expect(WireValue.array(items).jsonText.count <= 5_000)
        #expect(items[1].objectValue?["result"]?.objectValue?["data"]?.stringValue?.count == 50)
    }

    // MARK: - Documents (A13-4, A13-15, A13-27)

    @Test func anInvestigationFindsTheDocument() async throws {
        let database = try Tools.database([])
        _ = try await Self.add(database, "Dividends rose 12 percent in 2025.")
        let ollama = Ollama([Ollama.answer(#"{"status":"complete","summary":"S"}"#)])
        let found = try await Self.investigate(
            database, ollama, "What does my broker letter say about dividends?", workspace: "research")
        let data = found.steps.first?["result"]?.objectValue?["data"]?.arrayValue
        #expect(data?.first?.objectValue?["text"] == .string("Dividends rose 12 percent in 2025."))
        #expect(Self.missing(found.job).isEmpty)
        #expect(ollama.texts(0, role: "user").first?.contains("Dividends rose 12 percent") == true)
        let none = try await Self.investigate(database, ollama, "What about inflation?", workspace: "research")
        #expect(Self.missing(none.job) == ["No passage in your documents matches this question."])
    }

    @Test func aLongLineBecomesPassages() async throws {
        let database = try Tools.database([])
        let sentence = "The fund paid 12 euro per share in the last quarter. "
        let text = String(repeating: sentence, count: 250)
        #expect(text.count > 12_000)
        let document = try await Self.add(database, text)
        #expect(try document.text("extractionStatus") == "ready")
        #expect(try document.optionalText("extractionError") == nil)
        let passages = AiResearchIngest.extractDocument(Data(text.utf8), mediaType: "text/plain").passages.map(\.content)
        #expect(passages.allSatisfy { $0.utf16.count <= 1_800 && $0.hasSuffix("quarter.") })
        #expect(passages.joined(separator: " ") == text.trimmingCharacters(in: .whitespaces))
        // Without a single space, and with characters of more than one code unit.
        let unbroken = String(repeating: "👩‍👩‍👧é", count: 1_000)
        let parts = AiResearchIngest.pieces(of: unbroken)
        #expect(parts.joined() == unbroken && parts.allSatisfy { $0.utf16.count <= 1_800 })
    }

    @Test func aDocumentThatIsTooLongSaysSo() {
        let long = AiResearchIngest.extractDocument(
            Data(String(repeating: "word ", count: 200_000).utf8), mediaType: "text/plain")
        #expect(long.status == "ready" && long.passages.count == 512)
        #expect(long.error == "Only the first 512 passages can be searched")
    }

    /// Answers `/api/embed` with one vector for each text.
    private struct Embedder: OllamaFetching {
        func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
            throw UnavailableOllamaFetcher.Unavailable(url: url)
        }
        func post(_ url: URL, json: Data, timeoutMs: Int) async throws -> ProviderResponse {
            let input = WireValue.parse(json)?.objectValue?["input"]?.arrayValue ?? []
            let vectors = WireValue.array(input.map { _ in .array([.int(1), .int(2)]) }).jsonText
            return ProviderResponse(status: 200, body: Data(#"{"model":"nomic","embeddings":\#(vectors)}"#.utf8))
        }
        func resolve(_ host: String) throws -> [String] { ["127.0.0.1"] }
    }

    @Test func aSecondUploadAddsTheMissingEmbeddings() async throws {
        let database = try Tools.database([])
        func embedded() async throws -> Int {
            try await database.run { session in
                try AiResearchDocuments.semanticCandidates(session).filter { $0.embeddingModel == "nomic" }.count
            }
        }
        let first = try await Self.add(database, "Dividends rose.", model: "nomic")
        #expect(try await embedded() == 0)
        let second = try await Self.add(
            database, "Dividends rose.", stack: AiChatStack(fetcher: Embedder()), model: "nomic")
        #expect(try second.text("id") == first.text("id"))
        #expect(try await embedded() == 1)
    }

    // MARK: - The plan (A13-20, A13-21, A13-28, A13-9)

    @Test func oneDateIsAPeriod() async throws {
        let database = try Tools.database([R4.recipients, R4.account(1), Tools.transaction(1, "2025-03-04", "-10")])
        func range(_ from: String?, _ to: String?) async throws -> WireObject? {
            let ollama = Ollama([Ollama.answer(#"{"status":"complete","summary":"S"}"#)])
            let (job, _) = try await Self.investigate(database, ollama, "How is my cash flow?", from: from, to: to)
            return job["plan"]?.objectValue?["steps"]?.arrayValue?.compactMap(\.objectValue)
                .first { $0["id"] == .string("cashflow-range") }?["args"]?.objectValue
        }
        let since = try await range("2026-01-01", nil)
        #expect(since?["from"] == .string("2026-01-01") && since?["to"] == .string("2026-12-24"))
        let until = try await range(nil, "2026-06-30")
        #expect(until?["from"] == .string("2025-03-04") && until?["to"] == .string("2026-06-30"))
    }

    @Test func aStepWhoseRetrySucceededHasNotFailed() {
        func step(_ id: String, _ state: String) -> AiInvestigationRepository.Step {
            .init(stepId: id, state: state, attempt: 1, result: nil, error: nil)
        }
        let rows = [step("documents", "failed"), step("holdings", "failed"), step("retry-documents", "completed")]
        #expect(AiInvestigationService.failures(rows).map(\.stepId) == ["holdings"])
    }

    @Test func symbolsThatDifferInPunctuationHaveTheirOwnSteps() throws {
        let body = Tools.question("Compare them", workspace: "research")
            .replacingOccurrences(of: "local-only", with: "public-providers")
            .replacingOccurrences(of: #""publicSymbols":[]"#, with: #""publicSymbols":["BRK.B","BRK-B","brk.b"]"#)
        let plan = AiInvestigationService.planInvestigation(
            try AiInvestigationService.Request.parse(WireValue.parse(body)))
        let quotes = (plan.objectValue?["steps"]?.arrayValue ?? []).compactMap(\.objectValue)
            .filter { $0["tool"] == .string("getResearchQuote") }
        #expect(quotes.compactMap { $0["args"]?.objectValue?["symbol"]?.stringValue } == ["BRK.B", "BRK-B"])
        #expect(Set(quotes.compactMap { $0["id"]?.stringValue }).count == 2)
    }

    @Test func anOldWebInvestigationSaysThatTheSearchIsNotThere() async throws {
        let ollama = Ollama([Ollama.answer(#"{"status":"complete","summary":"S"}"#)])
        let (job, _) = try await Self.investigate(try Tools.database([]), ollama, "What are rates?", web: "ECB rates")
        #expect(Self.missing(job).first == "Public web search is not available in Vision.")
    }

    // MARK: - The end of a chat turn (A13-25, A13-19, A13-18)

    static func messages(_ database: BackendDatabase, _ chat: String) async throws -> [AiChatRepository.Message] {
        try await database.run { session in try AiChatRepository.getMessages(session, conversationId: chat) }
    }

    static func onlyChat(_ database: BackendDatabase) async throws -> String {
        try await database.run { session in
            let page = PageParams(limit: IntegralDouble(value: 5), offset: IntegralDouble(value: 0))
            return try #require(try AiChatRepository.listConversations(session, page: page).items.first).text("id")
        }
    }

    @Test func anEmptyAnswerFailsAndACutOneSaysSo() async throws {
        let database = try Tools.database([Tools.setting("app_settings", #"{"language":"nl"}"#)])
        let ollama = Ollama([
            Ollama.answer("", doneReason: "length"), Ollama.answer("Boodschappen kosten", doneReason: "length"),
        ])
        let service = AiChatService(database: database, stack: AiChatStack(fetcher: ollama))
        await #expect(throws: AiChatService.Failure.self) { try await Tools.turn(service, "Explain") }
        let chat = try await Self.onlyChat(database)
        #expect(try await Self.messages(database, chat).map(\.role) == ["user"])
        let turn = try await Tools.turn(service, "Explain", chat: chat, retry: true)
        #expect(turn.assistantMessage.content == "Boodschappen kosten\n\n" + AiChatService.cutOffNote(dutch: true))
    }

    @Test func aRetryReplacesTheToolResultsOfTheStoppedAttempt() async throws {
        let database = try Tools.database([])
        let ollama = Ollama([
            Ollama.call("getBankBalances"), Ollama.answer(""), Ollama.call("getBankBalances"), Ollama.answer("Done."),
        ])
        let service = AiChatService(database: database, stack: AiChatStack(fetcher: ollama))
        await #expect(throws: AiChatService.Failure.self) { try await Tools.turn(service, "My balances?") }
        let chat = try await Self.onlyChat(database)
        #expect(try await Self.messages(database, chat).map(\.role) == ["user", "tool"])
        _ = try await Tools.turn(service, "My balances?", chat: chat, retry: true)
        #expect(try await Self.messages(database, chat).map(\.role) == ["user", "tool", "assistant"])
    }

    /// Five long tool results after a long history: the question stays, in a request that fits.
    @Test func aLongTurnKeepsTheQuestionInTheWindow() {
        func message(_ role: String, _ content: String) -> AiChatPrompts.Message {
            .init(role: role, content: content, toolCalls: nil, name: nil)
        }
        let rows = WireValue.object(WireObject([
            ("ok", .bool(true)), ("meta", .object(WireObject([("total", .int(300))]))),
            ("data", .array((1...300).map { .object(WireObject([("name", .string("Row \($0)")), ("amount", .int($0))])) })),
        ])).jsonText
        var messages = [message("system", "SYS")]
        for turn in 1...4 { messages += [message("user", "Old \(turn)"), message("tool", rows), message("assistant", "A")] }
        messages.append(message("user", "The question"))
        var question = messages.count - 1
        messages += (1...5).map { _ in message("tool", rows) }
        AiChatPlan.shorten(&messages, question: &question, tools: [], window: 8_192)
        #expect(ContextTuner.promptTokens(.array(messages.map(\.json)), nil) <= 8_192)
        #expect(messages[0].content == "SYS" && messages[1].content == "The question" && question == 1)
        #expect(messages.count == 7 && messages[2...].allSatisfy { $0.content.contains("300") })
    }

    // MARK: - The watchlist (A13-22)

    @Test func theWatchlistHasPrices() async throws {
        let dependencies = try BugSweepResearchTests.dependencies(
            BugSweepPricesTests.Network(BugSweepPricesTests.yahoo([("AAPL", "USD", 210.5)])),
            [
                "INSERT INTO watchlist (id, name, symbol, asset_class, target_price, currency, created_at, updated_at) VALUES"
                    + " (1, 'Apple', 'AAPL', 'stock', vision_numeric('200', 18, 6), 'EUR', \(R4.stamp), \(R4.stamp))"
            ])
        for market in [dependencies.chat.market, dependencies.investigations.market] {
            let answer = await AiChatTools.dispatch(
                "getWatchlist", .object(WireObject()),
                AiChatTools.Context(database: dependencies.database, market: market)).result
            let row = answer.objectValue?["data"]?.arrayValue?.first?.objectValue
            #expect(row?["currentPrice"]?.wireNumber == 210.5 && row?["currency"] == .string("USD"), "\(answer.jsonText)")
        }
    }
}

import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

#if canImport(Network)
    import Network
#endif

/// Consolidated-95 #8: a chat answer is read while the model still writes it.
@Suite struct OllamaStreamingTests {
    /// Answers `post` whole and `postLines` one line at a time, noting when each line went out.
    private final class Scripted: OllamaFetching {
        let lines: [String]
        let events = Mutex<[String]>([])

        init(_ lines: [String]) { self.lines = lines }

        func note(_ event: String) { events.withLock { $0.append(event) } }

        func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
            ProviderResponse(status: 404, body: Data())
        }

        func post(_ url: URL, json: Data, timeoutMs: Int) async throws -> ProviderResponse {
            ProviderResponse(status: 200, body: Data(lines.joined(separator: "\n").utf8))
        }

        func postLines(
            _ url: URL, json: Data, timeoutMs: Int, onLine: (Data) async throws -> Void
        ) async throws -> ProviderResponse {
            for (index, line) in lines.enumerated() {
                note("line \(index)")
                try await onLine(Data(line.utf8))
            }
            return ProviderResponse(status: 200, body: Data())
        }

        func resolve(_ host: String) throws -> [String] { ["127.0.0.1"] }
    }

    /// The same answers without `postLines`, as the recorded stubs give them.
    private struct Whole: OllamaFetching {
        let body: String
        var status = 200
        func get(_ url: URL, timeout: TimeInterval) async throws -> ProviderResponse {
            ProviderResponse(status: 404, body: Data())
        }
        func post(_ url: URL, json: Data, timeoutMs: Int) async throws -> ProviderResponse {
            ProviderResponse(status: status, body: Data(body.utf8))
        }
        func resolve(_ host: String) throws -> [String] { ["127.0.0.1"] }
    }

    private static func stream(
        _ fetcher: any OllamaFetching, onToken: @escaping (String) async -> Void = { _ in }
    ) async throws -> OllamaClient.ChatResult {
        try await OllamaClient(fetcher: fetcher, baseUrl: "http://127.0.0.1:11434").chatStream(
            model: "llama3", messages: [.object(WireObject([("role", .string("user")), ("content", .string("hi"))]))],
            tools: nil, options: nil, keepAlive: nil, onToken: onToken)
    }

    private static let answer = [
        #"{"message":{"content":"Your "}}"#, #"{"message":{"content":"balance\u2028is"}}"#, "",
        #"{"message":{"content":" 5"},"done":true,"done_reason":"stop","eval_count":3}"#,
    ]

    /// Ordinary sentences are embedded; only a blank text or a wrong number of texts is refused.
    @Test func embedAcceptsTextWithSpaces() async throws {
        let client = OllamaClient(
            fetcher: Whole(body: #"{"model":"nomic","embeddings":[[0.5,1],[2,3]]}"#), baseUrl: "http://127.0.0.1:11434")
        let result = try await client.embed(input: ["net profit rose", "two\nlines"], model: "nomic")
        #expect(result.model == "nomic" && result.embeddings == [[0.5, 1], [2, 3]])
        for refused in [[], ["fine", " \n\u{A0}"], [""], [String](repeating: "a", count: 65)] {
            await #expect(throws: OllamaError.self) { try await client.embed(input: refused, model: "nomic") }
        }
    }

    @Test func eachTokenArrivesBeforeTheNextLine() async throws {
        let fetcher = Scripted(Self.answer)
        let result = try await Self.stream(fetcher) { fetcher.note("token \($0)") }
        #expect(
            fetcher.events.withLock { $0 } == [
                "line 0", "token Your ", "line 1", "token balance\u{2028}is", "line 2", "line 3", "token  5",
            ])
        #expect(result.content == "Your balance\u{2028}is 5" && result.done && result.evalCount == 3)
    }

    /// A fetcher with whole answers gives the same result, also for a CRLF-delimited one.
    @Test(arguments: ["\n", "\r\n"])
    func wholeAnswersReadTheSame(separator: String) async throws {
        let result = try await Self.stream(Whole(body: Self.answer.joined(separator: separator) + separator))
        let streamed = try await Self.stream(Scripted(Self.answer))
        #expect(result.content == streamed.content && result.done == streamed.done)
        #expect(result.evalCount == streamed.evalCount && result.doneReason == "stop")
    }

    @Test func aBadLineAndAFailedAnswerKeepTheirErrors() async throws {
        let tokens = Mutex<[String]>([])
        await #expect(throws: OllamaError("Ollama returned malformed NDJSON chunk", code: "INVALID_JSON")) {
            _ = try await Self.stream(Scripted([Self.answer[0], "{not json"])) { token in
                tokens.withLock { $0.append(token) }
            }
        }
        #expect(tokens.withLock { $0 } == ["Your "])
        do {
            _ = try await Self.stream(Whole(body: #"{"error":"model not found"}"#, status: 404))
            Issue.record("a failed answer was accepted")
        } catch let error as OllamaError {
            #expect(error.status == 404 && error.code == "HTTP_ERROR" && error.message.contains("model not found"))
        }
    }

    #if canImport(Network)
        /// Over a real loopback connection: the second line is sent only after the first token
        /// was read, so a reader that waited for the whole answer would never finish.
        /// The limit only ends a hang: under the Thread Sanitizer the test shares the machine with
        /// the whole suite for minutes.
        @Test(.timeLimit(.minutes(15))) func theTransportReadsAnUnfinishedAnswer() async throws {
            let (connections, accepted) = AsyncStream.makeStream(of: NWConnection.self)
            let (ports, ready) = AsyncStream.makeStream(of: UInt16.self)
            let listener = try NWListener(using: .tcp, on: .any)
            listener.newConnectionHandler = { accepted.yield($0) }
            listener.stateUpdateHandler = { state in
                if case .ready = state, let port = listener.port { ready.yield(port.rawValue) }
            }
            listener.start(queue: .global())
            defer { listener.cancel() }
            let port = try #require(await ports.first { _ in true })
            let (firstToken, sawToken) = AsyncStream.makeStream(of: Void.self)
            let server = Task {
                guard let connection = await connections.first(where: { _ in true }) else { return }
                connection.start(queue: .global())
                func send(_ text: String) {
                    connection.send(content: Data(text.utf8), completion: .contentProcessed { _ in })
                }
                send("HTTP/1.1 200 OK\r\nContent-Type: application/x-ndjson\r\nConnection: close\r\n\r\n")
                send(Self.answer[0] + "\n")
                _ = await firstToken.first { _ in true }
                send(Self.answer[3] + "\n")
                connection.send(
                    content: nil, contentContext: .finalMessage, isComplete: true,
                    completion: .contentProcessed { _ in })
            }
            let result = try await OllamaClient(
                fetcher: URLSessionProviderFetcher(), baseUrl: "http://127.0.0.1:\(port)"
            ).chatStream(
                model: "llama3",
                messages: [.object(WireObject([("role", .string("user")), ("content", .string("hi"))]))],
                tools: nil, options: nil, keepAlive: nil
            ) { _ in sawToken.yield() }
            #expect(result.content == "Your  5" && result.done)
            await server.value
        }

        /// Answers each connection with `answer` over a real loopback socket while `body` runs.
        private func serving(_ answer: Data, _ body: (URL) async throws -> Void) async throws {
            let (ports, ready) = AsyncStream.makeStream(of: UInt16.self)
            let listener = try NWListener(using: .tcp, on: .any)
            listener.newConnectionHandler = { connection in
                connection.start(queue: .global())
                connection.send(
                    content: answer, contentContext: .finalMessage, isComplete: true,
                    completion: .contentProcessed { _ in })
            }
            listener.stateUpdateHandler = { state in
                if case .ready = state, let port = listener.port { ready.yield(port.rawValue) }
            }
            listener.start(queue: .global())
            defer { listener.cancel() }
            let port = try #require(await ports.first { _ in true })
            try await body(try #require(URL(string: "http://127.0.0.1:\(port)/api/chat")))
        }

        /// The question is the request's body: a 307 would send it on whole.
        @Test(.timeLimit(.minutes(15))) func aLocalServerCannotSendAQuestionOn() async throws {
            let redirect = "HTTP/1.1 307 Temporary Redirect\r\nLocation: http://ai.invalid/api/chat\r\n"
                + "Content-Length: 0\r\nConnection: close\r\n\r\n"
            try await serving(Data(redirect.utf8)) { url in
                let answer = try await URLSessionProviderFetcher()
                    .post(url, json: Data("{}".utf8), timeoutMs: 600_000)
                #expect(answer.status == 307)
            }
        }

        @Test(.timeLimit(.minutes(15))) func anEndlessPriceAnswerIsGivenUp() async throws {
            let limit = URLSessionProviderFetcher.customAnswerLimit
            let head = Data("HTTP/1.1 200 OK\r\nConnection: close\r\n\r\n".utf8)
            try await serving(head + Data(repeating: UInt8(ascii: "1"), count: limit + 1)) { url in
                await #expect(throws: URLError.self) {
                    try await URLSessionProviderFetcher().getWithoutRedirects(url, timeout: 600)
                }
            }
            try await serving(head + Data("12".utf8)) { url in
                let answer = try await URLSessionProviderFetcher().getWithoutRedirects(url, timeout: 600)
                #expect(answer.ok && answer.text == "12")
            }
        }
    #endif

    /// A generation that stops in the middle is ended; a model that is still loading is not.
    @Test func aStreamThatGoesSilentIsEnded() async {
        let silence = StreamSilence()
        let (ended, end) = AsyncStream.makeStream(of: Void.self)
        let watch = Task {
            await silence.watch(limit: .milliseconds(20)) { end.finish() }
        }
        // lint:allow test-sleep a check that a silent model that loads is not ended
        try? await Task.sleep(for: .milliseconds(100))
        #expect(!silence.isTooLong)
        silence.lineArrived()
        for await _ in ended {}
        #expect(silence.isTooLong)
        await watch.value
    }
}

public import Foundation
import Synchronization

/// An Ollama client failure, as `OllamaError` of `integrations/ollama/client.ts`: the message
/// the routes and the health answer carry, plus the machine-readable `status` and `code`.
public struct OllamaError: Error, Sendable, Equatable, ProviderFailure {
    public let message: String
    public let status: Int?
    public let code: String?
    public var failureMessage: String { message }

    public init(_ message: String, status: Int? = nil, code: String? = nil) {
        self.message = message
        self.status = status
        self.code = code
    }
}

/// A failure with its own text, which `failureText` reads.
public protocol ProviderFailure: Sendable {
    var failureMessage: String { get }
}

/// The outbound POST the Ollama client adds to `ProviderFetching`'s GET: a JSON request with a
/// millisecond timeout, the same answer shape. The parity replay and the tests answer from the
/// recorded stubs; the app uses `URLSessionProviderFetcher`.
public protocol OllamaFetching: ProviderFetching {
    func post(_ url: URL, json: Data, timeoutMs: Int) async throws -> ProviderResponse
    /// `post` whose successful answer arrives line by line while it is still being written; the
    /// response then has no body. A failed answer keeps its body and calls no `onLine`.
    func postLines(
        _ url: URL, json: Data, timeoutMs: Int, onLine: (Data) async throws -> Void
    ) async throws -> ProviderResponse
}

extension OllamaFetching {
    /// A fetcher with whole answers (the recorded stubs) hands over their lines at the end.
    public func postLines(
        _ url: URL, json: Data, timeoutMs: Int, onLine: (Data) async throws -> Void
    ) async throws -> ProviderResponse {
        let answer = try await post(url, json: json, timeoutMs: timeoutMs)
        guard answer.ok else { return answer }
        for line in answer.body.split(separator: UInt8(ascii: "\n")) { try await onLine(Data(line)) }
        return ProviderResponse(status: answer.status, body: Data(), headers: answer.headers)
    }
}

/// Notices when a stream that already sent something goes silent.
final class StreamSilence: Sendable {
    private let state = Mutex((lines: 0, isTooLong: false))

    /// Whether the watch ended the stream.
    var isTooLong: Bool { state.withLock { $0.isTooLong } }

    func lineArrived() { state.withLock { $0.lines += 1 } }

    /// Calls `end` once no line arrived for `limit` (at most twice that) after the first one.
    /// Returns then, or when its task is cancelled. The Mac's own sleep does not count.
    func watch(limit: Duration, end: @Sendable () -> Void) async {
        var seen = 0
        while (try? await Task.sleep(for: limit, clock: .suspending)) != nil {
            let lines = state.withLock { state in
                state.isTooLong = state.lines > 0 && state.lines == seen
                return state.lines
            }
            if isTooLong { return end() }
            seen = lines
        }
    }
}

extension URLSessionProviderFetcher: OllamaFetching {
    public func post(_ url: URL, json: Data, timeoutMs: Int) async throws -> ProviderResponse {
        let (data, response) = try await Self.session.data(
            for: Self.jsonPost(url, json: json, timeoutMs: timeoutMs))
        return Self.answer(response, body: data)
    }

    /// `timeoutMs` is the wait for the first chunk, which includes loading the model. From then on
    /// a silence of `OLLAMA_STREAM_IDLE_TIMEOUT_MS` ends the answer: the generation is stuck.
    public func postLines(
        _ url: URL, json: Data, timeoutMs: Int, onLine: (Data) async throws -> Void
    ) async throws -> ProviderResponse {
        let (bytes, response) = try await Self.session.bytes(
            for: Self.jsonPost(url, json: json, timeoutMs: timeoutMs))
        let request = bytes.task
        let silence = StreamSilence()
        let watch = Task {  // lint:allow fire-and-forget-task cancelled when the reading ends
            await silence.watch(limit: .milliseconds(AiSettings.streamIdleTimeoutMs)) { request.cancel() }
        }
        // Whatever ends the reading early (a bad line, a cancelled turn) also ends the answer.
        defer {
            watch.cancel()
            request.cancel()
        }
        let answer = Self.answer(response, body: Data())
        var pending = Data()
        do {
            for try await byte in bytes {
                if answer.ok, byte == UInt8(ascii: "\n") {
                    silence.lineArrived()
                    if !pending.isEmpty { try await onLine(pending) }
                    pending.removeAll(keepingCapacity: true)
                } else {
                    pending.append(byte)
                }
            }
        } catch where silence.isTooLong {
            throw URLError(.timedOut)
        }
        guard answer.ok else { return Self.answer(response, body: pending) }
        if !pending.isEmpty { try await onLine(pending) }
        return answer
    }

    private static func jsonPost(_ url: URL, json: Data, timeoutMs: Int) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: Double(timeoutMs) / 1000)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = json
        return request
    }

    private static func answer(_ response: URLResponse, body: Data) -> ProviderResponse {
        let http = response as? HTTPURLResponse
        var headers: [String: String] = [:]
        for (key, value) in http?.allHeaderFields ?? [:] {
            if let name = key as? String, let text = value as? String {
                headers[name.lowercased()] = text
            }
        }
        return ProviderResponse(status: http?.statusCode ?? 0, body: body, headers: headers)
    }
}

/// The Ollama REST client of `integrations/ollama/client.ts`, over the backend's fetcher.
/// The Apple Foundation model runs through the same wrapper (`withAppleFoundation`), so a
/// `/api/chat` for it may be answered by the Swift helper instead of the loopback server.
struct OllamaClient: Sendable {
    /// One installed model as `listModels` reports it.
    struct ModelSummary: Sendable, Equatable {
        var name: String?
        var size: Double?
        var family: String?
        var parameterSize: String?
        var quantization: String?
        var modifiedAt: String?
    }

    /// One `/api/ps` entry of `listRunningModels`.
    struct RunningModel: Sendable, Equatable {
        var name: String?
        var model: String
        var size: Double?
        var sizeVram: Double?
        var contextLength: Double?
        var expiresAt: String?
    }

    /// A `tool_calls[]` entry as the loose schema keeps it: absent fields degrade, junk nulls.
    struct ToolCall: Sendable, Equatable {
        var id: String?
        var name: String?
        var arguments: WireValue?
    }

    /// One `/api/chat` answer (non-streaming or the accumulated stream).
    struct ChatResult: Sendable {
        var model: String
        var role = "assistant"
        var content: String
        var toolCalls: [ToolCall]
        var done: Bool
        var doneReason: String?
        var evalCount: Double?
        var promptEvalCount: Double?
        var totalDurationMs: Double?
        var loadDurationMs: Double?
        var promptEvalDurationMs: Double?
        var evalDurationMs: Double?
    }

    /// One `/api/embed` answer.
    struct EmbedResult: Sendable {
        var model: String
        var embeddings: [[Double]]
    }

    let baseUrl: String
    private let fetcher: any OllamaFetching

    /// `OllamaKeepAlive`: a duration string or a number of seconds (0 unloads at once).
    enum KeepAlive: Sendable, Equatable {
        case text(String)
        case seconds(Int)

        /// The JSON value `keep_alive` carries.
        var json: WireValue {
            switch self {
            case .text(let value): return .string(value)
            case .seconds(let value): return .int(value)
            }
        }
    }

    init(fetcher: any OllamaFetching, baseUrl: String = AiSettings.ollamaUrl) {
        self.fetcher = fetcher
        self.baseUrl = baseUrl
    }

    // MARK: - The loose response schemas

    /// `optString` / `optNumber`: a leaf of the wrong type degrades to nil.
    private func optString(_ object: WireObject, _ key: String) -> String? {
        object[key]?.stringValue
    }

    private func optNumber(_ object: WireObject, _ key: String) -> Double? {
        switch object[key] {
        case .number(let value)?: return value.isFinite ? value : nil
        case nil, .null?, .bool?, .string?, .array?, .object?: return nil
        }
    }

    /// `modelEntrySchema` over one `/api/tags` or `/api/ps` entry; a non-object is skipped.
    private func modelEntry(_ value: WireValue?) -> WireObject? {
        value?.objectValue
    }

    private func modelDetails(_ entry: WireObject) -> WireObject? {
        entry["details"]?.objectValue
    }

    /// `responseMessageSchema`'s `message` object.
    private func message(_ response: WireObject) -> WireObject? {
        response["message"]?.objectValue
    }

    /// `toolCallSchema`: a junk entry becomes nil.
    private func toolCall(_ value: WireValue) -> ToolCall? {
        guard let entry = value.objectValue else { return nil }
        let function = entry["function"]?.objectValue
        return ToolCall(
            id: optString(entry, "id"),
            name: function?["name"]?.stringValue ?? optString(entry, "name"),
            arguments: function?["arguments"])
    }

    /// `tool_calls` of a response message, junk entries skipped.
    private func toolCalls(_ message: WireObject?) -> [ToolCall] {
        guard let items = message?["tool_calls"]?.arrayValue else { return [] }
        return items.compactMap(toolCall)
    }

    // MARK: - The request path

    /// `withAppleFoundation`'s one intercepted request: the chat POST.
    private static func isChatPost(_ method: String, _ path: String) -> Bool {
        method == "POST" && path == "/api/chat"  // lint:allow string-literal-compare the helper's own two constants
    }

    /// `upstreamDetail`: ": <message>" from an error body shaped `{"error": "..."}`.
    static func upstreamDetail(_ payload: String) -> String {
        guard let parsed = WireValue.parse(payload)?.objectValue,
            case .string(let error)? = parsed["error"]
        else { return "" }
        return ": \(error)"
    }

    /// One response message's content, "" when absent.
    private func content(_ message: WireObject?) -> String {
        message?["content"]?.stringValue ?? ""
    }

    /// `withAppleFoundation`'s `/api/tags` branch, applied to every tags answer.
    private static func withAppleTags(_ data: WireValue?) -> WireValue? {
        AppleFoundationModel.tagsAnswer(data)
    }

    /// The durations of a chat answer: nanoseconds to rounded milliseconds, absent or zero nil.
    static func nsToMs(_ ns: Double?) -> Double? {
        guard let ns, ns != 0 else { return nil }
        return (ns / 1e6).rounded()
    }

    /// `request()` without the JSON parse: the answer's lines as they arrive, for the NDJSON
    /// reader of `chatStream` (which parses each line itself). `onRestart` says that the answer
    /// starts again and the lines before it do not count (the Apple model's kept session).
    private func requestLines(
        _ method: String, _ path: String, body: WireValue, chat: String?, timeoutMs: Int,
        onRestart: () async -> Void, onLine: (Data) async throws -> Void
    ) async throws {
        if Self.isChatPost(method, path),
            let apple = try await AppleFoundationModel.chatAnswer(
                body, chat: chat, timeoutMs: timeoutMs,
                onPart: { part in
                    switch part {
                    case .line(let line): try await onLine(Data(line.utf8))
                    case .restart: await onRestart()
                    }
                })
        {
            if apple.status != 200 {
                throw OllamaError(
                    "Ollama \(method) \(path) failed with \(apple.status)\(Self.upstreamDetail(apple.body))",
                    status: apple.status, code: "HTTP_ERROR")
            }
            return
        }
        let url = URL(string: baseUrl + path) ?? URL(fileURLWithPath: baseUrl + path)
        do {
            let answer = try await fetcher.postLines(
                url, json: Data(body.jsonText.utf8), timeoutMs: timeoutMs, onLine: onLine)
            guard answer.ok else {
                throw OllamaError(
                    "Ollama \(method) \(path) failed with \(answer.status)\(Self.upstreamDetail(answer.text))",
                    status: answer.status, code: "HTTP_ERROR")
            }
        } catch let error as OllamaError {
            throw error
        } catch {
            throw OllamaError(
                "Ollama \(method) \(path) failed: \(failureText(error))", code: "NETWORK_ERROR")
        }
    }

    /// `request()`: the fetch with its timeout, the HTTP error, the JSON parse and the
    /// 8 MiB bound, every failure normalized to an `OllamaError` with its code.
    private func request(
        _ method: String, _ path: String, body: WireValue?, chat: String? = nil, timeoutMs: Int,
        maxResponseBytes: Int = 8 * 1024 * 1024
    ) async throws -> WireValue? {
        if Self.isChatPost(method, path), let apple = try await AppleFoundationModel.chatAnswer(body, chat: chat, timeoutMs: timeoutMs) {
            if apple.status != 200 {
                throw OllamaError(
                    "Ollama \(method) \(path) failed with \(apple.status)\(Self.upstreamDetail(apple.body))",
                    status: apple.status, code: "HTTP_ERROR")
            }
            return try Self.readJson(
                ProviderResponse(status: 200, body: Data(apple.body.utf8)), maxBytes: maxResponseBytes)
        }
        let url = URL(string: baseUrl + path)
            ?? URL(fileURLWithPath: baseUrl + path)
        do {
            let answer: ProviderResponse
            if let body {
                answer = try await fetcher.post(url, json: Data(body.jsonText.utf8), timeoutMs: timeoutMs)
            } else {
                answer = try await fetcher.get(url, timeout: Double(timeoutMs) / 1000)
            }
            guard answer.ok else {
                let payload = answer.text
                throw OllamaError(
                    "Ollama \(method) \(path) failed with \(answer.status)\(Self.upstreamDetail(payload))",
                    status: answer.status, code: "HTTP_ERROR")
            }
            return try Self.readJson(answer, maxBytes: maxResponseBytes)
        } catch let error as OllamaError {
            throw error
        } catch {
            throw OllamaError(
                "Ollama \(method) \(path) failed: \(failureText(error))", code: "NETWORK_ERROR")
        }
    }

    /// `readJson`: the content-length bound, the streamed byte bound, and the JSON parse
    /// error of a non-JSON body.
    static func readJson(_ response: ProviderResponse, maxBytes: Int) throws -> WireValue? {
        if let declared = response.headers["content-length"], let bytes = Double(declared),
            bytes.isFinite, Int(bytes) > maxBytes
        {
            throw OllamaError(
                "Ollama response exceeds the configured memory bound",
                status: response.status, code: "RESPONSE_TOO_LARGE")
        }
        if response.body.count > maxBytes {
            throw OllamaError(
                "Ollama response exceeds the configured memory bound",
                status: response.status, code: "RESPONSE_TOO_LARGE")
        }
        guard !response.body.isEmpty else { return nil }
        guard let parsed = WireValue.parse(response.body) else {
            throw OllamaError(
                "Ollama returned non-JSON response", status: response.status, code: "INVALID_JSON")
        }
        return parsed
    }

    // MARK: - The endpoints

    /// `healthCheck`: `{reachable, baseUrl, modelCount}` or `{reachable: false, error, code}`;
    /// never throws.
    func healthCheck() async -> (reachable: Bool, baseUrl: String, modelCount: Int?, error: String?, code: String?) {
        do {
            let data = try await tags()
            let count = data?.objectValue?["models"]?.arrayValue?.count ?? 0
            return (true, baseUrl, count, nil, nil)
        } catch let error as OllamaError {
            return (false, baseUrl, nil, error.message, error.code ?? "UNKNOWN")
        } catch {
            return (false, baseUrl, nil, failureText(error), "UNKNOWN")
        }
    }

    /// `withAppleFoundation`'s `/api/tags` branch: Ollama's models with the Apple model, or the
    /// Apple model alone when Ollama cannot be reached or refuses (Astra report 10 #11). Without
    /// the Apple model the Ollama failure is thrown as before.
    private func tags() async throws -> WireValue? {
        guard AppleFoundationModel.available() else {
            return try await request("GET", "/api/tags", body: nil, timeoutMs: AiSettings.healthTimeoutMs)
        }
        var data: WireValue?
        do {
            data = try await request("GET", "/api/tags", body: nil, timeoutMs: AiSettings.healthTimeoutMs)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            data = nil
        }
        return Self.withAppleTags(data)
    }

    /// `listModels`: `/api/tags` mapped to the normalized summaries.
    func listModels() async throws -> [ModelSummary] {
        let data = try await tags()
        let raw = data?.objectValue?["models"]?.arrayValue ?? []
        return raw.compactMap { entry in
            guard let object = modelEntry(entry) else { return nil }
            let details = modelDetails(object)
            return ModelSummary(
                name: optString(object, "name"),
                size: optNumber(object, "size"),
                family: details?["family"]?.stringValue,
                parameterSize: details.flatMap { optString($0, "parameter_size") },
                quantization: details.flatMap { optString($0, "quantization_level") },
                modifiedAt: optString(object, "modified_at"))
        }
    }

    /// `z.array(z.array(z.number()))`: one embedding vector, junk entries skipped.
    private func numberVector(_ value: WireValue) -> [Double] {
        (value.arrayValue ?? []).compactMap { item in
            if case .number(let number) = item, number.isFinite { return number }
            return nil
        }
    }

    /// `embed`: `/api/embed` with the bound of 1 to 64 texts that are not blank and the vector checks.
    func embed(
        input: [String], model: String? = nil, keepAlive: KeepAlive? = nil
    ) async throws -> EmbedResult {
        let model = model ?? AiSettings.embeddingModel
        guard let model, !model.isEmpty else {
            throw OllamaError("No local embedding model is configured", code: "EMBEDDING_MODEL_UNAVAILABLE")
        }
        guard !input.isEmpty, input.count <= 64, input.allSatisfy({ !TextWhitespace.trim($0).isEmpty })
        else {
            throw OllamaError("embed requires 1 to 64 non-empty strings", code: "INVALID_INPUT")
        }
        var body = WireObject()
        body["model"] = .string(model)
        body["input"] = .array(input.map(WireValue.string))
        body["truncate"] = .bool(false)
        if let keepAlive { body["keep_alive"] = keepAlive.json }
        let data = try await request(
            "POST", "/api/embed", body: .object(body), timeoutMs: AiSettings.requestTimeoutMs,
            maxResponseBytes: 4 * 1024 * 1024)
        let object = data?.objectValue
        let embeddings = (object?["embeddings"]?.arrayValue ?? []).map(numberVector)
        guard embeddings.count == input.count,
            embeddings.allSatisfy({ !$0.isEmpty && $0.count <= 8192 })
        else {
            throw OllamaError("Ollama returned invalid embeddings", code: "INVALID_EMBEDDING_RESPONSE")
        }
        return EmbedResult(model: object.flatMap { optString($0, "model") } ?? model, embeddings: embeddings)
    }

    /// `listRunningModels`: `/api/ps` for the residency check and the evaluation telemetry.
    func listRunningModels() async throws -> [RunningModel] {
        let data = try await request("GET", "/api/ps", body: nil, timeoutMs: AiSettings.healthTimeoutMs)
        let raw = data?.objectValue?["models"]?.arrayValue ?? []
        return raw.compactMap { entry in
            guard let object = modelEntry(entry) else { return nil }
            return RunningModel(
                name: optString(object, "name"),
                model: optString(object, "model") ?? optString(object, "name") ?? "",
                size: optNumber(object, "size"),
                sizeVram: optNumber(object, "size_vram"),
                contextLength: optNumber(object, "context_length"),
                expiresAt: optString(object, "expires_at"))
        }
    }

    /// `showModel`: `/api/show` `model_info` (the GGUF metadata) for one installed model.
    func showModel(_ model: String) async throws -> WireObject? {
        var body = WireObject()
        body["model"] = .string(model)
        let data = try await request(
            "POST", "/api/show", body: .object(body), timeoutMs: AiSettings.healthTimeoutMs)
        return data?.objectValue?["model_info"]?.objectValue
    }

    /// `setModelResidency`: load (or keep) a model without generating; `keepAlive: 0` unloads.
    func setModelResidency(model: String, keepAlive: KeepAlive, numCtx: Int? = nil) async throws {
        var body = WireObject()
        body["model"] = .string(model)
        body["messages"] = .array([])
        body["keep_alive"] = keepAlive.json
        if let numCtx {
            var options = WireObject()
            options["num_ctx"] = .int(numCtx)
            body["options"] = .object(options)
        }
        _ = try await request("POST", "/api/chat", body: .object(body), timeoutMs: AiSettings.requestTimeoutMs)
    }

    /// The chat body `chat` and `chatStream` share, in the TypeScript key order.
    private func chatBody(
        model: String, messages: [WireValue], tools: [WireValue]?, options: WireObject?,
        keepAlive: KeepAlive?, stream: Bool, format: WireValue? = nil
    ) -> WireValue {
        var body = WireObject()
        body["model"] = .string(model)
        body["messages"] = .array(messages)
        body["stream"] = .bool(stream)
        if let tools, !tools.isEmpty { body["tools"] = .array(tools) }
        if let options { body["options"] = .object(options) }
        if let keepAlive { body["keep_alive"] = keepAlive.json }
        // `if (format) body.format = format`.
        if let format { body["format"] = format }
        return .object(body)
    }

    /// `z.boolean()`: the loose schema keeps a true boolean, anything else degrades.
    private func optBool(_ object: WireObject, _ key: String) -> Bool? {
        if case .bool(let flag)? = object[key] { return flag }
        return nil
    }

    /// The assembled `ChatResult` of one response object (or one NDJSON chunk).
    private func chatResult(_ model: String, _ response: WireObject?) -> ChatResult {
        let message = response.flatMap { self.message($0) }
        return ChatResult(
            model: response.flatMap { optString($0, "model") } ?? model,
            content: content(message),
            toolCalls: toolCalls(message),
            done: response.flatMap { optBool($0, "done") } ?? true,
            doneReason: response.flatMap { optString($0, "done_reason") },
            evalCount: response.flatMap { optNumber($0, "eval_count") },
            promptEvalCount: response.flatMap { optNumber($0, "prompt_eval_count") },
            totalDurationMs: response.flatMap { optNumber($0, "total_duration") }.flatMap(Self.nsToMs),
            loadDurationMs: response.flatMap { optNumber($0, "load_duration") }.flatMap(Self.nsToMs),
            promptEvalDurationMs: response.flatMap { optNumber($0, "prompt_eval_duration") }.flatMap(Self.nsToMs),
            evalDurationMs: response.flatMap { optNumber($0, "eval_duration") }.flatMap(Self.nsToMs))
    }

    /// `chat`: one non-streaming `/api/chat` completion. `chat` names the conversation, for the
    /// Apple model's session; Ollama does not get it.
    func chat(
        model: String, messages: [WireValue], tools: [WireValue]?, options: WireObject?,
        keepAlive: KeepAlive?, format: WireValue? = nil, chat: String? = nil
    ) async throws -> ChatResult {
        guard !messages.isEmpty else {
            throw OllamaError("chat requires a non-empty messages array", code: "INVALID_INPUT")
        }
        let data = try await request(
            "POST", "/api/chat",
            body: chatBody(
                model: model, messages: messages, tools: tools, options: options, keepAlive: keepAlive, stream: false,
                format: format),
            chat: chat, timeoutMs: AiSettings.requestTimeoutMs)
        return chatResult(model, data?.objectValue)
    }

    /// `chatStream`: the NDJSON chunks are read line by line as they arrive, the content deltas
    /// flow to `onToken` in order, and tool calls dedupe by their signature. After `onRestart` the
    /// content starts again from nothing.
    func chatStream(
        model: String, messages: [WireValue], tools: [WireValue]?, options: WireObject?,
        keepAlive: KeepAlive?, chat: String? = nil, onToken: ((String) async -> Void)? = nil,
        onRestart: (() async -> Void)? = nil
    ) async throws -> ChatResult {
        guard !messages.isEmpty else {
            throw OllamaError("chatStream requires a non-empty messages array", code: "INVALID_INPUT")
        }
        let body = chatBody(
            model: model, messages: messages, tools: tools, options: options, keepAlive: keepAlive,
            stream: true)
        var accumulated = ""
        var calls: [ToolCall] = []
        var signatures: Set<String> = []
        var modelName = model
        var evalCount: Double?
        var promptEvalCount: Double?
        var totalDurationNs: Double?
        var loadDurationNs: Double?
        var promptEvalDurationNs: Double?
        var evalDurationNs: Double?
        var doneReason: String?
        var done = false
        // Lines end at the "\n" byte; the "\r" of a CRLF-delimited stream is trimmed with the
        // other white space (Astra report 10 #12).
        try await requestLines(
            "POST", "/api/chat", body: body, chat: chat, timeoutMs: AiSettings.requestTimeoutMs,
            onRestart: {
                accumulated = ""
                calls = []
                signatures = []
                await onRestart?()
            }
        ) { line in
            let trimmed = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            guard let chunk = WireValue.parse(trimmed)?.objectValue else {
                throw OllamaError("Ollama returned malformed NDJSON chunk", code: "INVALID_JSON")
            }
            if case .string(let error)? = chunk["error"] {
                throw OllamaError(error, code: "PROVIDER_ERROR")
            }
            if let name = optString(chunk, "model") { modelName = name }
            let chunkMessage = self.message(chunk)
            let delta = content(chunkMessage)
            if !delta.isEmpty {
                accumulated += delta
                await onToken?(delta)
            }
            for call in toolCalls(chunkMessage) {
                let signature = WireValue.array([
                    call.id.map(WireValue.string) ?? .null,
                    call.name.map(WireValue.string) ?? .null,
                    call.arguments ?? .null,
                ]).jsonText
                guard !signatures.contains(signature) else { continue }
                signatures.insert(signature)
                calls.append(call)
            }
            if optBool(chunk, "done") == true {
                done = true
                doneReason = optString(chunk, "done_reason") ?? doneReason
                evalCount = optNumber(chunk, "eval_count") ?? evalCount
                promptEvalCount = optNumber(chunk, "prompt_eval_count") ?? promptEvalCount
                totalDurationNs = optNumber(chunk, "total_duration") ?? totalDurationNs
                loadDurationNs = optNumber(chunk, "load_duration") ?? loadDurationNs
                promptEvalDurationNs = optNumber(chunk, "prompt_eval_duration") ?? promptEvalDurationNs
                evalDurationNs = optNumber(chunk, "eval_duration") ?? evalDurationNs
            }
        }
        return ChatResult(
            model: modelName,
            content: accumulated,
            toolCalls: calls,
            done: done,
            doneReason: doneReason,
            evalCount: evalCount,
            promptEvalCount: promptEvalCount,
            totalDurationMs: totalDurationNs.flatMap(Self.nsToMs),
            loadDurationMs: loadDurationNs.flatMap(Self.nsToMs),
            promptEvalDurationMs: promptEvalDurationNs.flatMap(Self.nsToMs),
            evalDurationMs: evalDurationNs.flatMap(Self.nsToMs))
    }
}

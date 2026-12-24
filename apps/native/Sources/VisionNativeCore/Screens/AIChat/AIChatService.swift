import Foundation

/// The chat screen's service: the model and conversation reads and writes, and one
/// streamed turn.
public protocol AIChatService: Sendable {
    func chatInvalidateSharedReads(_ keys: [String]) async
    func chatStatus() async throws -> AIChatOllamaStatus
    func chatModels() async throws -> [AIChatOllamaModel]
    /// `GET /api/ai/model/fit`: memory facts for one model (`apiClient.getModelFit`).
    func chatModelFit(model: String) async throws -> OpenAPI.AiModelFit
    /// `POST /api/ai/model/warm`: best-effort, always 204 (`apiClient.warmModel`).
    func chatWarm(model: String) async throws
    /// `POST /api/ai/model/release`: best-effort, always 204 (`apiClient.releaseModel`).
    func chatRelease(model: String) async throws
    func chatConversations(offset: Int) async throws -> AIChatConversationPage
    func chatConversation(id: AiConversationID) async throws -> AIChatConversationDetail
    func chatCreate(model: String?) async throws -> AIChatConversationDetail
    func chatRename(id: AiConversationID, title: String) async throws -> AIChatConversation
    func chatDelete(id: AiConversationID) async throws
    /// One turn: each event goes to `onEvent` as the turn produces it; the answer is the
    /// turn's `complete` payload. Throws `AIChatStreamError` for a terminal error, a stall or a
    /// stream without a terminal event, and `CancellationError` when stopped.
    func chatStream(_ request: AIChatSendRequest, onEvent: @escaping @Sendable (AIChatEvent) async -> Void) async throws
        -> AIChatComplete
}

/// Where a chat turn's typed events come from (ADR-275 decision 3): the in-process backend
/// yields each event as the turn produces it, in order, and finishes the stream after the
/// terminal `complete` or `error` event. No event-stream text is involved.
public protocol AIChatTurnStreaming: Sendable {
    func turnEvents(_ request: AIChatSendRequest) -> AsyncThrowingStream<AIChatEvent, any Error>
}

/// No turn source: every turn fails as backend-unavailable.
public struct UnavailableAIChatTurns: AIChatTurnStreaming {
    public init() {}
    public func turnEvents(_ request: AIChatSendRequest) -> AsyncThrowingStream<AIChatEvent, any Error> {
        AsyncThrowingStream { $0.finish(throwing: APIError.backendUnavailable) }
    }
}

/// The app's chat service: the model and conversation reads go through the generated client
/// (until the AI area moves onto a native service), and each turn streams typed events from
/// `turns`.
public struct AIChatClientService: AIChatService {
    private let client: APIClient
    private let turns: any AIChatTurnStreaming

    public init(client: APIClient, turns: any AIChatTurnStreaming = UnavailableAIChatTurns()) {
        self.client = client
        self.turns = turns
    }

    public func chatInvalidateSharedReads(_ keys: [String]) async { await client.chatInvalidateSharedReads(keys) }
    public func chatStatus() async throws -> AIChatOllamaStatus { try await client.chatStatus() }
    public func chatModels() async throws -> [AIChatOllamaModel] { try await client.chatModels() }
    public func chatModelFit(model: String) async throws -> OpenAPI.AiModelFit {
        try await client.chatModelFit(model: model)
    }
    public func chatWarm(model: String) async throws { try await client.chatWarm(model: model) }
    public func chatRelease(model: String) async throws { try await client.chatRelease(model: model) }
    public func chatConversations(offset: Int) async throws -> AIChatConversationPage {
        try await client.chatConversations(offset: offset)
    }
    public func chatConversation(id: AiConversationID) async throws -> AIChatConversationDetail {
        try await client.chatConversation(id: id)
    }
    public func chatCreate(model: String?) async throws -> AIChatConversationDetail {
        try await client.chatCreate(model: model)
    }
    public func chatRename(id: AiConversationID, title: String) async throws -> AIChatConversation {
        try await client.chatRename(id: id, title: title)
    }
    public func chatDelete(id: AiConversationID) async throws { try await client.chatDelete(id: id) }
    public func chatStream(_ request: AIChatSendRequest, onEvent: @escaping @Sendable (AIChatEvent) async -> Void)
        async throws -> AIChatComplete
    {
        try await AIChatStreamReader().read(onEvent: onEvent, events: turns.turnEvents(request))
    }
}

extension AIChatService {
    public func chatInvalidateSharedReads(_ keys: [String]) async {}
    public func chatModelFit(model: String) async throws -> OpenAPI.AiModelFit {
        throw APIError.backendUnavailable
    }
    public func chatWarm(model: String) async throws {}
    public func chatRelease(model: String) async throws {}
}
/// The installed models, as the backend answers them.
public struct AIChatModelsResponse: Codable, Equatable, Sendable {
    public let items: [AIChatOllamaModel]
    public let total: Int

    public init(items: [AIChatOllamaModel], total: Int) {
        self.items = items
        self.total = total
    }
}
/// The generated client's chat reads and writes; `AIChatClientService` composes them with a
/// native turn source.
extension APIClient {
    public func chatInvalidateSharedReads(_ keys: [String]) async { await invalidateSharedAIReads(keys: keys) }
    public func chatStatus() async throws -> AIChatOllamaStatus {
        try await coalescedAIRead(key: "ollama-status") {
            try await send(
                ResearchRequest<OpenAPIOperations.GetAiStatus, AIChatOllamaStatus>(OpenAPIOperations.GetAiStatus.self))
        }
    }
    public func chatModels() async throws -> [AIChatOllamaModel] {
        let response: AIChatModelsResponse = try await coalescedAIRead(key: "ollama-models") {
            try await send(
                ResearchRequest<OpenAPIOperations.GetAiModels, AIChatModelsResponse>(OpenAPIOperations.GetAiModels.self)
            )
        }
        return response.items
    }
    public func chatModelFit(model: String) async throws -> OpenAPI.AiModelFit {
        try await send(OpenAPIOperations.GetAiModelFit(model: model))
    }
    public func chatWarm(model: String) async throws {
        let _: APIEmpty = try await send(OpenAPIOperations.WarmAiModel(body: .init(model: model)))
    }
    public func chatRelease(model: String) async throws {
        let _: APIEmpty = try await send(OpenAPIOperations.ReleaseAiModel(body: .init(model: model)))
    }
    public func chatConversations(offset: Int) async throws -> AIChatConversationPage {
        try await send(
            ResearchRequest<OpenAPIOperations.GetAiConversations, AIChatConversationPage>(
                OpenAPIOperations.GetAiConversations.self,
                query: [.init(name: "limit", value: "50"), .init(name: "offset", value: String(offset))]))
    }
    public func chatConversation(id: AiConversationID) async throws -> AIChatConversationDetail {
        try await send(
            ResearchRequest<OpenAPIOperations.GetAiConversation, AIChatConversationDetail>(
                OpenAPIOperations.GetAiConversation.self, parameters: ["id": id.rawValue]))
    }
    public func chatCreate(model: String?) async throws -> AIChatConversationDetail {
        try await send(
            ResearchRequest<OpenAPIOperations.CreateAiConversation, AIChatConversationDetail>(
                OpenAPIOperations.CreateAiConversation.self, body: .object(model.map { ["model": .string($0)] } ?? [:]))
        )
    }
    public func chatRename(id: AiConversationID, title: String) async throws -> AIChatConversation {
        try await send(
            ResearchRequest<OpenAPIOperations.UpdateAiConversation, AIChatConversation>(
                OpenAPIOperations.UpdateAiConversation.self, parameters: ["id": id.rawValue],
                body: .object(["title": .string(title)])))
    }
    public func chatDelete(id: AiConversationID) async throws {
        let _: APIEmpty = try await send(
            ResearchRequest<OpenAPIOperations.DeleteAiConversation, APIEmpty>(
                OpenAPIOperations.DeleteAiConversation.self, parameters: ["id": id.rawValue]))
    }
}

/// `POST /api/ai/chat/stream` (operationId `aiChatStream`): the event-stream route of the
/// external contract, which the parity corpus replays; the app streams turns natively.
public struct AIChatStreamRequest: APIOperation {
    public typealias Response = APIEmpty
    public static let operationId = "aiChatStream"
    public static let method = HTTPMethod.post
    public static let pathTemplate = "/api/ai/chat/stream"
    public var path: String { Self.pathTemplate }
}

/// A turn's terminal and stall semantics over its typed event stream: every event re-arms
/// the stall watchdog, the first `complete` is the answer, and an `error` event fails the turn
/// once the stream ends.
public actor AIChatStreamReader {
    private let stallNanoseconds: UInt64
    private let sleep: @Sendable (UInt64) async throws -> Void
    private var watchdog: Task<Void, Never>?
    private var requestTask: Task<Void, any Error>?
    private var timedOut = false
    private var complete: AIChatComplete?
    private var terminalError: AIChatStreamError?
    public init(stallNanoseconds: UInt64 = 120_000_000_000) {
        self.stallNanoseconds = stallNanoseconds
        self.sleep = { try await Task.sleep(nanoseconds: $0) }
    }
    init(
        stallNanoseconds: UInt64,
        sleep: @escaping @Sendable (UInt64) async throws -> Void
    ) {
        self.stallNanoseconds = stallNanoseconds
        self.sleep = sleep
    }
    public func read(
        onEvent: @escaping @Sendable (AIChatEvent) async -> Void,
        events: AsyncThrowingStream<AIChatEvent, any Error>
    ) async throws -> AIChatComplete {
        let task = Task {
            for try await event in events { await self.receive(event, onEvent: onEvent) }
            // A stopped or stalled turn ends the stream early; that is a cancellation, not an
            // end without a terminal event.
            try Task.checkCancellation()
        }
        requestTask = task
        armWatchdog()
        defer {
            watchdog?.cancel()
            watchdog = nil
            requestTask = nil
        }
        do {
            try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        } catch {
            if timedOut { throw AIChatStreamError.timedOut }
            throw error
        }
        if timedOut { throw AIChatStreamError.timedOut }
        if let terminalError { throw terminalError }
        guard let complete else { throw AIChatStreamError.missingTerminal }
        return complete
    }
    private func armWatchdog() {
        watchdog?.cancel()
        watchdog = Task {
            do { try await sleep(stallNanoseconds) } catch { return }
            timedOut = true
            requestTask?.cancel()
        }
    }
    private func receive(_ event: AIChatEvent, onEvent: @escaping @Sendable (AIChatEvent) async -> Void) async {
        armWatchdog()
        switch event {
        case .complete(let payload):
            guard complete == nil else { return }
            complete = payload
        case .error(let detail, let code): terminalError = .terminal(detail: detail, code: code)
        default: break
        }
        await onEvent(event)
    }
}

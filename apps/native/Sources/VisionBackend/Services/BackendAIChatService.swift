import Foundation
public import VisionNativeCore

/// The local AI's native service (ADR-275): the chat screen's `AIChatService` and Settings › AI's
/// `NativeSettingsAIService` over the in-process chat, model and provider-key areas. One instance
/// serves both, so their status and model reads at the same moment are one request to Ollama.
public struct BackendAIChatService: AIChatService, NativeSettingsAIService {
    let scope: ServiceScope
    private let stack: AiChatStack
    private let chat: AiChatService
    private let keys: ResearchProviderKeyService
    private let sharedReads = NativeSettingsAIReadFlights()

    private static let conversationsPerPage: Double = 50

    public init(dependencies: InProcessBackend.AppDependencies) {
        scope = ServiceScope(dependencies.database)
        stack = dependencies.ai
        chat = dependencies.chat
        keys = dependencies.keys
    }

    // MARK: - The models

    public func chatStatus() async throws -> AIChatOllamaStatus {
        try await shared("ollama-status") { try await AiModelsArea.status(stack).decode(AIChatOllamaStatus.self) }
    }

    public func chatModels() async throws -> [AIChatOllamaModel] {
        try await shared("ollama-models") {
            try await AiModelsArea.models(stack).map { try $0.decode(AIChatOllamaModel.self) }
        }
    }

    public func chatModelFit(model: String) async throws -> OpenAPI.AiModelFit {
        try await perform { try await AiModelsArea.fit(stack, model: model).decode(OpenAPI.AiModelFit.self) }
    }

    public func chatWarm(model: String) async throws {
        try await perform { await AiModelsArea.warm(stack, model: model) }
    }

    public func chatRelease(model: String) async throws {
        try await perform { await AiModelsArea.release(stack, model: model) }
    }

    /// Shares a read with everyone who asks for it while it is on its way.
    private func shared<Value: Codable & Sendable>(
        _ key: String, operation: String = #function, read: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        try await sharedReads.value(origin: "backend", key: key) {
            try await perform(operation: operation, read)
        }
    }

    public func chatInvalidateSharedReads(_ keys: [String]) async {
        await sharedReads.invalidate(origin: "backend", keys: keys)
    }

    // MARK: - The conversations

    public func chatConversations(offset: Int) async throws -> AIChatConversationPage {
        let page = PageParams(
            limit: IntegralDouble(value: Self.conversationsPerPage), offset: IntegralDouble(value: Double(max(0, offset))))
        return try await call { try AiChatArea.conversations($0, page: page).decode(AIChatConversationPage.self) }
    }

    public func chatConversation(id: AiConversationID) async throws -> AIChatConversationDetail {
        try await call {
            try AiChatArea.conversation($0, id: AiChatArea.conversationId(id.rawValue))
                .decode(AIChatConversationDetail.self)
        }
    }

    public func chatCreate(model: String?) async throws -> AIChatConversationDetail {
        try await call {
            try AiChatArea.create($0, AiChatArea.CreateInput(title: nil, model: model))
                .decode(AIChatConversationDetail.self)
        }
    }

    public func chatRename(id: AiConversationID, title: String) async throws -> AIChatConversation {
        try await call {
            try AiChatArea.rename(
                $0, id: AiChatArea.conversationId(id.rawValue),
                title: AiChatArea.parseRename(.object(["title": .string(title)]))
            ).decode(AIChatConversation.self)
        }
    }

    public func chatDelete(id: AiConversationID) async throws {
        try await perform { try await AiChatArea.delete(database, id: AiChatArea.conversationId(id.rawValue)) }
    }

    // MARK: - A turn

    public func chatStream(
        _ request: AIChatSendRequest, onEvent: @escaping @Sendable (AIChatEvent) async -> Void
    ) async throws -> AIChatComplete {
        try await AIChatStreamReader().read(onEvent: onEvent, events: turnEvents(request))
    }

    /// One turn as typed events (ADR-275 decision 3), in the order the turn produces them; the
    /// stream ends after the terminal `complete` or `error` event. The request is checked by the
    /// route's own body rules first, so an invalid turn fails exactly as the route answers it.
    func turnEvents(_ request: AIChatSendRequest) -> AsyncThrowingStream<AIChatEvent, any Error> {
        let (chat, epoch) = (self.chat, scope.epoch)
        let (stream, continuation) = AsyncThrowingStream<AIChatEvent, any Error>.makeStream()
        let task = Task {  // lint:allow fire-and-forget-task the stream's onTermination cancels it
            let body: AiChatArea.ChatBody
            do {
                body = try AiChatArea.parseChatBody(try JSONValue(encoding: request.raw))
            } catch {
                continuation.finish(throwing: ServiceFailure.visible(error, origin: "BackendAIChatService.turnEvents"))
                return
            }
            do {
                let turn = try await epoch.pin {
                    try await chat.runTurn(
                        conversationId: body.conversationId,
                        message: body.message,
                        model: body.model,
                        useTools: body.useTools,
                        preCallTool: body.insightsPreCall ? "insightsDigest" : nil,
                        retryLastTurn: body.retryLastTurn,
                        streaming: true
                    ) { event in
                        if let typed = Self.event(event) { continuation.yield(typed) }
                    }
                }
                if let complete = try? AIChatComplete(raw: Self.tax(AiChatArea.completePayload(turn))) {
                    continuation.yield(.complete(complete))
                }
            } catch let failure as AiChatService.Failure {
                continuation.yield(.error(detail: failure.message, code: failure.code))
            } catch {
                DiagnosticLog.shared.failure("BackendAIChatService.turnEvents", error)
                continuation.yield(.error(detail: AiChatArea.streamFailureDetail, code: "INTERNAL_SERVER_ERROR"))
            }
            continuation.finish()
        }
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    /// The screen's event for one service event; a row the screen cannot read is skipped,
    /// as the screen skips an unreadable event.
    static func event(_ event: AiChatService.Event) -> AIChatEvent? {
        switch event {
        case .token(let delta):
            return .token(delta)
        case .userMessage(let message):
            return (try? AIChatMessage(raw: tax(.object(message.wire())), sparse: true)).map(AIChatEvent.userMessage)
        case .toolResult(let message):
            return (try? AIChatMessage(raw: tax(.object(message.wire())), sparse: true)).map(AIChatEvent.toolResult)
        case .toolCall(let name, let args):
            return (try? tax(args)).map { AIChatEvent.toolCall(name: name, args: $0) }
        }
    }

    /// A service value as the screen's exact-decimal value.
    static func tax(_ value: WireValue) throws -> TaxValue {
        try BackendSettingsService.taxValue(value)
    }

    // MARK: - Settings › AI

    public func settingsAIInvalidateReads(_ keys: [String]) async { await chatInvalidateSharedReads(keys) }
    public func settingsAIStatus() async throws -> AIChatOllamaStatus { try await chatStatus() }
    public func settingsAIModels() async throws -> [AIChatOllamaModel] { try await chatModels() }
    public func settingsAIModelFit(model: String) async throws -> OpenAPI.AiModelFit {
        try await chatModelFit(model: model)
    }

    public func settingsAIProviderKeys() async throws -> NativeSettingsAIProviderStatuses {
        try await perform {
            await keys.hydrateIfNeeded()
            return try providerStatuses()
        }
    }

    public func settingsAISetProviderKey(
        provider: String, input: String
    ) async throws -> NativeSettingsAIProviderStatuses {
        try await perform {
            await keys.hydrateIfNeeded()
            try await keys.setKey(provider, apiKey: ResearchProviderKeysArea.apiKey(text: input))
            return try providerStatuses()
        }
    }

    public func settingsAIClearProviderKey(provider: String) async throws {
        try await perform {
            await keys.hydrateIfNeeded()
            _ = try await keys.clearKey(provider)
        }
    }

    private func providerStatuses() throws -> NativeSettingsAIProviderStatuses {
        try ResearchProviderKeysArea.statuses(keys).decode(NativeSettingsAIProviderStatuses.self)
    }
}

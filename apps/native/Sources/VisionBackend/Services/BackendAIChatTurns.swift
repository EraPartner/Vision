import Foundation
public import VisionNativeCore

/// The chat's native turn source (ADR-275 decision 3): one turn of the in-process chat
/// service as an `AsyncThrowingStream` of typed `AIChatEvent`s, yielded as the turn produces
/// them — no event-stream text, no envelope. The request is checked by the route's own
/// body rules first, so an invalid turn fails exactly as the route answers it.
public struct BackendAIChatTurns: AIChatTurnStreaming {
    private let service: AiChatService

    public init(dependencies: InProcessBackend.AppDependencies) {
        let fetcher = dependencies.fetcher
        let research = ResearchStack(
            database: dependencies.database, fetcher: fetcher,
            keys: ResearchProviderKeyService(database: dependencies.database))
        self.init(
            service: AiChatService(
                database: dependencies.database,
                stack: AiChatStack(fetcher: fetcher as? any OllamaFetching ?? UnavailableOllamaFetcher()),
                research: research))
    }

    init(service: AiChatService) {
        self.service = service
    }

    public func turnEvents(_ request: AIChatSendRequest) -> AsyncThrowingStream<AIChatEvent, any Error> {
        let service = self.service
        let (stream, continuation) = AsyncThrowingStream<AIChatEvent, any Error>.makeStream()
        let task = Task {  // lint:allow fire-and-forget-task the stream's onTermination cancels it
            let body: AiChatArea.ChatBody
            do {
                body = try AiChatArea.parseChatBody(try JSONValue(encoding: request.raw))
            } catch let error as BackendHTTPError {
                continuation.finish(throwing: DomainError(error))
                return
            } catch {
                continuation.finish(throwing: error)
                return
            }
            do {
                let turn = try await service.runTurn(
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
                if let complete = try? AIChatComplete(raw: Self.tax(AiChatArea.completePayload(turn))) {
                    continuation.yield(.complete(complete))
                }
            } catch let failure as AiChatService.Failure {
                continuation.yield(.error(detail: failure.message, code: failure.code))
            } catch {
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
}

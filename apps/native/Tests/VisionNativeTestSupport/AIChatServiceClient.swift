import Foundation
public import VisionNativeCore

/// The generated client's chat reads and writes: the external contract. The app's chat runs on the
/// native `BackendAIChatService`.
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

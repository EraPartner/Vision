import Foundation

public protocol NativeSettingsAIService: Sendable {
    func settingsAIInvalidateReads(_ keys: [String]) async
    func settingsAIStatus() async throws -> AIChatOllamaStatus
    func settingsAIModels() async throws -> [AIChatOllamaModel]
    /// `useModelFit` (`GET /api/ai/model/fit`): memory facts of the selected model.
    func settingsAIModelFit(model: String) async throws -> OpenAPI.AiModelFit
    func settingsAIProviderKeys() async throws -> NativeSettingsAIProviderStatuses
    func settingsAISetProviderKey(provider: String, input: String) async throws -> NativeSettingsAIProviderStatuses
    func settingsAIClearProviderKey(provider: String) async throws
}
extension NativeSettingsAIService {
    public func settingsAIInvalidateReads(_ keys: [String]) async {}
    public func settingsAIModelFit(model: String) async throws -> OpenAPI.AiModelFit {
        throw DomainError.notReady
    }
}

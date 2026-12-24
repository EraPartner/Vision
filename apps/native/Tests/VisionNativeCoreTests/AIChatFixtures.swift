import Foundation

@testable import VisionNativeCore

/// An investigation service with no documents and nothing else to answer.
actor UnansweredInvestigations: AIInvestigationService {
    private(set) var documentReads = 0
    func investigationDocuments() -> [AIResearchDocument] {
        documentReads += 1
        return []
    }
    func investigationCreate(_ input: TaxValue) throws -> AIInvestigation { throw APIError.backendUnavailable }
    func investigationGet(id: AiInvestigationID) throws -> AIInvestigation { throw APIError.backendUnavailable }
    func investigationDelete(id: AiInvestigationID) throws { throw APIError.backendUnavailable }
    func investigationCancel(id: AiInvestigationID) throws -> AIInvestigation { throw APIError.backendUnavailable }
    func investigationResume(id: AiInvestigationID, clarification: String, scope: TaxValue) throws -> AIInvestigation {
        throw APIError.backendUnavailable
    }
    func investigationUpload(_ file: AIResearchDocumentFile) throws -> AIResearchDocument {
        throw APIError.backendUnavailable
    }
    func investigationDeleteDocument(id: ResearchDocumentID) throws { throw APIError.backendUnavailable }
}

/// A chat service that answers nothing.
struct UnansweredChat: AIChatService {
    func chatStatus() throws -> AIChatOllamaStatus { throw APIError.backendUnavailable }
    func chatModels() throws -> [AIChatOllamaModel] { throw APIError.backendUnavailable }
    func chatConversations(offset: Int) throws -> AIChatConversationPage { throw APIError.backendUnavailable }
    func chatConversation(id: AiConversationID) throws -> AIChatConversationDetail { throw APIError.backendUnavailable }
    func chatCreate(model: String?) throws -> AIChatConversationDetail { throw APIError.backendUnavailable }
    func chatRename(id: AiConversationID, title: String) throws -> AIChatConversation {
        throw APIError.backendUnavailable
    }
    func chatDelete(id: AiConversationID) throws { throw APIError.backendUnavailable }
    func chatStream(_ request: AIChatSendRequest, onEvent: @escaping @Sendable (AIChatEvent) async -> Void) throws
        -> AIChatComplete
    {
        throw APIError.backendUnavailable
    }
}

extension AIChatScreens {
    static func unanswered() -> AIChatScreens {
        AIChatScreens(chat: UnansweredChat(), investigation: UnansweredInvestigations())
    }
}

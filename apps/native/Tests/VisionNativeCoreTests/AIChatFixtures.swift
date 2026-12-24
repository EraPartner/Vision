import Foundation

@testable import VisionNativeCore

/// An investigation service with no documents and nothing else to answer.
actor UnansweredInvestigations: AIInvestigationService {
    private(set) var documentReads = 0
    func investigationDocuments() -> [AIResearchDocument] {
        documentReads += 1
        return []
    }
    func investigationCreate(_ input: TaxValue) throws -> AIInvestigation { throw DomainError.notReady }
    func investigationGet(id: AiInvestigationID) throws -> AIInvestigation { throw DomainError.notReady }
    func investigationDelete(id: AiInvestigationID) throws { throw DomainError.notReady }
    func investigationCancel(id: AiInvestigationID) throws -> AIInvestigation { throw DomainError.notReady }
    func investigationResume(id: AiInvestigationID, clarification: String, scope: TaxValue) throws -> AIInvestigation {
        throw DomainError.notReady
    }
    func investigationUpload(_ file: AIResearchDocumentFile) throws -> AIResearchDocument {
        throw DomainError.notReady
    }
    func investigationDeleteDocument(id: ResearchDocumentID) throws { throw DomainError.notReady }
}

/// A chat service that answers nothing.
struct UnansweredChat: AIChatService {
    func chatStatus() throws -> AIChatOllamaStatus { throw DomainError.notReady }
    func chatModels() throws -> [AIChatOllamaModel] { throw DomainError.notReady }
    func chatConversations(offset: Int) throws -> AIChatConversationPage { throw DomainError.notReady }
    func chatConversation(id: AiConversationID) throws -> AIChatConversationDetail { throw DomainError.notReady }
    func chatCreate(model: String?) throws -> AIChatConversationDetail { throw DomainError.notReady }
    func chatRename(id: AiConversationID, title: String) throws -> AIChatConversation {
        throw DomainError.notReady
    }
    func chatDelete(id: AiConversationID) throws { throw DomainError.notReady }
    func chatStream(_ request: AIChatSendRequest, onEvent: @escaping @Sendable (AIChatEvent) async -> Void) throws
        -> AIChatComplete
    {
        throw DomainError.notReady
    }
}

extension AIChatScreens {
    static func unanswered() -> AIChatScreens {
        AIChatScreens(chat: UnansweredChat(), investigation: UnansweredInvestigations())
    }
}

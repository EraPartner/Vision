import Foundation

/// The investigation workflow's service: the investigation jobs and the research documents.
///
/// Create and resume answer with the job before it ran. It runs in the background, and
/// `investigationGet` follows it.
public protocol AIInvestigationService: Sendable {
    func investigationCreate(_ input: TaxValue) async throws -> AIInvestigation
    func investigationGet(id: AiInvestigationID) async throws -> AIInvestigation
    func investigationDelete(id: AiInvestigationID) async throws
    /// Stops the job and answers it as it ended.
    func investigationCancel(id: AiInvestigationID) async throws -> AIInvestigation
    func investigationResume(id: AiInvestigationID, clarification: String, scope: TaxValue) async throws -> AIInvestigation
    func investigationDocuments() async throws -> [AIResearchDocument]
    func investigationUpload(_ file: AIResearchDocumentFile) async throws -> AIResearchDocument
    func investigationDeleteDocument(id: ResearchDocumentID) async throws
}
private struct AIInvestigationDocuments: Decodable, Sendable {
    let items: [AIResearchDocument]
    let total: Int
}
/// The generated client's investigation reads and writes: the external contract. The app's
/// investigations run on the native `BackendAIInvestigationService`.
extension APIClient {
    public func investigationCreate(_ input: TaxValue) async throws -> AIInvestigation {
        try await send(
            ResearchRequest<OpenAPIOperations.CreateAiInvestigation, AIInvestigation>(
                OpenAPIOperations.CreateAiInvestigation.self, body: input))
    }
    public func investigationGet(id: AiInvestigationID) async throws -> AIInvestigation {
        try await send(
            ResearchRequest<OpenAPIOperations.GetAiInvestigation, AIInvestigation>(
                OpenAPIOperations.GetAiInvestigation.self, parameters: ["id": id.rawValue]))
    }
    public func investigationDelete(id: AiInvestigationID) async throws {
        let _: APIEmpty = try await send(
            ResearchRequest<OpenAPIOperations.DeleteAiInvestigation, APIEmpty>(
                OpenAPIOperations.DeleteAiInvestigation.self, parameters: ["id": id.rawValue]))
    }
    public func investigationCancel(id: AiInvestigationID) async throws -> AIInvestigation {
        try await send(
            ResearchRequest<OpenAPIOperations.CancelAiInvestigation, AIInvestigation>(
                OpenAPIOperations.CancelAiInvestigation.self, parameters: ["id": id.rawValue]))
    }
    public func investigationResume(id: AiInvestigationID, clarification: String, scope: TaxValue) async throws -> AIInvestigation
    {
        try await send(
            ResearchRequest<OpenAPIOperations.ResumeAiInvestigation, AIInvestigation>(
                OpenAPIOperations.ResumeAiInvestigation.self, parameters: ["id": id.rawValue],
                body: .object(["clarification": .string(clarification), "scope": scope])))
    }
    public func investigationDocuments() async throws -> [AIResearchDocument] {
        let response = try await send(
            ResearchRequest<OpenAPIOperations.ListAiResearchDocuments, AIInvestigationDocuments>(
                OpenAPIOperations.ListAiResearchDocuments.self))
        guard response.total >= 0 else { throw ResearchDecode.failure("Invalid research document total") }
        return response.items
    }
    public func investigationDeleteDocument(id: ResearchDocumentID) async throws {
        let _: APIEmpty = try await send(
            ResearchRequest<OpenAPIOperations.DeleteAiResearchDocument, APIEmpty>(
                OpenAPIOperations.DeleteAiResearchDocument.self, parameters: ["id": id.rawValue]))
    }
}

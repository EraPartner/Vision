import Foundation

/// The investigation workflow's service: the investigation jobs and the research documents.
public protocol AIInvestigationService: Sendable {
    func investigationCreate(_ input: TaxValue) async throws -> AIInvestigation
    func investigationGet(id: AiInvestigationID) async throws -> AIInvestigation
    func investigationDelete(id: AiInvestigationID) async throws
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
/// Where a research document's file goes (ADR-275 decision 3): the in-process backend takes
/// the typed file directly; no form body is encoded.
public protocol AIResearchDocumentUploading: Sendable {
    func upload(_ file: AIResearchDocumentFile) async throws -> AIResearchDocument
}

/// No upload target: every upload fails as backend-unavailable.
public struct UnavailableAIResearchDocumentUploads: AIResearchDocumentUploading {
    public init() {}
    public func upload(_ file: AIResearchDocumentFile) async throws -> AIResearchDocument {
        throw APIError.backendUnavailable
    }
}

/// The app's investigation service: documents upload through `documents`; the jobs and the
/// document list go through the generated client until the AI research area moves onto a
/// native service.
public struct AIInvestigationClientService: AIInvestigationService {
    private let client: APIClient
    private let documents: any AIResearchDocumentUploading

    public init(
        client: APIClient, documents: any AIResearchDocumentUploading = UnavailableAIResearchDocumentUploads()
    ) {
        self.client = client
        self.documents = documents
    }

    public func investigationCreate(_ input: TaxValue) async throws -> AIInvestigation {
        try await client.investigationCreate(input)
    }
    public func investigationGet(id: AiInvestigationID) async throws -> AIInvestigation {
        try await client.investigationGet(id: id)
    }
    public func investigationDelete(id: AiInvestigationID) async throws { try await client.investigationDelete(id: id) }
    public func investigationCancel(id: AiInvestigationID) async throws -> AIInvestigation {
        try await client.investigationCancel(id: id)
    }
    public func investigationResume(id: AiInvestigationID, clarification: String, scope: TaxValue) async throws
        -> AIInvestigation
    {
        try await client.investigationResume(id: id, clarification: clarification, scope: scope)
    }
    public func investigationDocuments() async throws -> [AIResearchDocument] { try await client.investigationDocuments() }
    public func investigationUpload(_ file: AIResearchDocumentFile) async throws -> AIResearchDocument {
        try await documents.upload(file)
    }
    public func investigationDeleteDocument(id: ResearchDocumentID) async throws {
        try await client.investigationDeleteDocument(id: id)
    }
}

/// The generated client's investigation reads and writes; `AIInvestigationClientService`
/// composes them with the native document uploads.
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

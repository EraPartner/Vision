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

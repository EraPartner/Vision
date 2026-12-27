import Foundation
public import VisionNativeCore

/// The investigation screen's native service (ADR-275): the investigation jobs and the research
/// documents, served from the in-process AI research areas.
///
/// Starting or resuming an investigation answers at once. The run goes on in the background, and
/// the screen follows the job with `investigationGet` until it has ended or was cancelled.
public struct BackendAIInvestigationService: AIInvestigationService, Sendable {
    let scope: ServiceScope
    private let stack: AiChatStack
    private let investigations: AiInvestigationService

    public init(dependencies: InProcessBackend.AppDependencies) {
        scope = ServiceScope(dependencies.database)
        stack = dependencies.ai
        investigations = dependencies.investigations
    }

    // MARK: - The jobs

    public func investigationCreate(_ input: TaxValue) async throws -> AIInvestigation {
        try await perform {
            let request = try AiInvestigationService.Request.parse(WireValue(input))
            let job = try await investigations.create(request)
            await investigations.start(id: job.id)
            return try job.json.decode(AIInvestigation.self)
        }
    }

    public func investigationGet(id: AiInvestigationID) async throws -> AIInvestigation {
        try await perform {
            let found = try await investigations.get(id: AiInvestigationsArea.jobId(id.rawValue))
            return try AiInvestigationsArea.answer(found).decode(AIInvestigation.self)
        }
    }

    public func investigationResume(
        id: AiInvestigationID, clarification: String, scope: TaxValue
    ) async throws -> AIInvestigation {
        try await perform {
            let id = try AiInvestigationsArea.jobId(id.rawValue)
            let input = try AiInvestigationsArea.parseResume(
                .object(WireObject([("clarification", .string(clarification)), ("scope", WireValue(scope))])))
            let job = try await investigations.resume(
                id: id, clarification: input.clarification, scope: input.scope)
            guard let job else { throw AiInvestigationsArea.notFound }
            await investigations.start(id: id, skipAttemptedExternal: true)
            return try job.json.decode(AIInvestigation.self)
        }
    }

    public func investigationCancel(id: AiInvestigationID) async throws -> AIInvestigation {
        try await perform {
            guard let job = try await investigations.cancel(id: AiInvestigationsArea.jobId(id.rawValue)) else {
                throw AiInvestigationsArea.notActive
            }
            return try job.json.decode(AIInvestigation.self)
        }
    }

    public func investigationDelete(id: AiInvestigationID) async throws {
        try await perform {
            guard try await investigations.delete(id: AiInvestigationsArea.jobId(id.rawValue)) else {
                throw AiInvestigationsArea.notFound
            }
        }
    }

    // MARK: - The research documents

    public func investigationDocuments() async throws -> [AIResearchDocument] {
        try await call { session in
            try AiResearchDocumentRepository.listDocuments(session).map {
                try AiResearchDocumentRepository.documentJSON($0).decode(AIResearchDocument.self)
            }
        }
    }

    /// The typed file goes to the ingest directly, with the upload route's own rules.
    public func investigationUpload(_ file: AIResearchDocumentFile) async throws -> AIResearchDocument {
        try await perform {
            try await AiResearchDocumentsArea.upload(
                database, stack: stack, title: nil, sourceName: nil, filename: file.name,
                contentType: file.contentType, data: file.data
            ).decode(AIResearchDocument.self)
        }
    }

    public func investigationDeleteDocument(id: ResearchDocumentID) async throws {
        try await call { try AiResearchDocumentsArea.delete($0, id: id.rawValue) }
    }
}

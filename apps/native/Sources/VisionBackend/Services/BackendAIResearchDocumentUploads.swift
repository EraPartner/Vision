import Foundation
public import VisionNativeCore

/// The investigation's native document uploads (ADR-275 decision 3): the typed file goes to
/// the in-process ingest directly — no form body — with the upload route's own rules.
public struct BackendAIResearchDocumentUploads: AIResearchDocumentUploading {
    let scope: ServiceScope
    private let stack: AiChatStack

    public init(dependencies: InProcessBackend.AppDependencies) {
        scope = ServiceScope(dependencies.database)
        stack = dependencies.ai
    }

    public func upload(_ file: AIResearchDocumentFile) async throws -> AIResearchDocument {
        try await perform {
            try await AiResearchDocumentsArea.upload(
                database, stack: stack, title: nil, sourceName: nil, filename: file.name,
                contentType: file.contentType, data: file.data
            ).decode(AIResearchDocument.self)
        }
    }
}

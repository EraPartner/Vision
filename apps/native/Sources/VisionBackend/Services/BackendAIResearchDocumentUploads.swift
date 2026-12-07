import Foundation
public import VisionNativeCore

/// The investigation's native document uploads (ADR-275 decision 3): the typed file goes to
/// the in-process ingest directly — no form body — with the upload route's own rules.
public struct BackendAIResearchDocumentUploads: AIResearchDocumentUploading {
    private let database: BackendDatabase
    private let stack: AiChatStack

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(
            database: dependencies.database,
            stack: AiChatStack(fetcher: dependencies.fetcher as? any OllamaFetching ?? UnavailableOllamaFetcher()))
    }

    init(database: BackendDatabase, stack: AiChatStack) {
        self.database = database
        self.stack = stack
    }

    public func upload(_ file: AIResearchDocumentFile) async throws -> AIResearchDocument {
        do {
            return try await AiResearchDocumentsArea.upload(
                database, stack: stack, title: nil, sourceName: nil, filename: file.name,
                contentType: file.contentType, data: file.data
            ).decode(AIResearchDocument.self)
        } catch let error as BackendHTTPError {
            throw DomainError(error)
        }
    }
}

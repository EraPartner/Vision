import Foundation
public import VisionNativeCore

/// The portfolio import's native uploads (ADR-275 decision 3): the statement probe and the
/// staged run take the typed file and setup directly — no form body, no event-stream text —
/// and run the upload routes' own checks, so a refused upload fails with the route's message.
public struct BackendPortfolioImportUploads: PortfolioImportUploading {
    private let database: BackendDatabase

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(database: dependencies.database)
    }

    init(database: BackendDatabase) {
        self.database = database
    }

    public func probe(file: PortfolioImportFile, config: PortfolioImportConfig) async throws -> PortfolioImportProbe {
        do {
            let upload = try PortfolioImportUploadsArea.uploadedFile(file)
            let options = try PortfolioImportProbeArea.parseOptions(PortfolioImportUploadsArea.fields(config.probeFields))
            return try PortfolioImportProbeArea.probe(upload.bytes, filename: upload.originalName, options: options)
                .decode(PortfolioImportProbe.self)
        } catch let error as BackendHTTPError {
            throw DomainError(error)
        }
    }

    public func stage(file: PortfolioImportFile, config: PortfolioImportConfig, adapterName: String) async throws
        -> [PortfolioImportStreamEvents.Step]
    {
        let pairs = try config.uploadFields(adapterName: adapterName)
        let events: [PortfolioImportUploadsArea.StreamEvent]
        do {
            events = try await database.run { session in
                try PortfolioImportUploadsArea.streamEvents(
                    session, file: try PortfolioImportUploadsArea.uploadedFile(file),
                    fields: PortfolioImportUploadsArea.fields(pairs))
            }
        } catch let error as BackendHTTPError {
            throw DomainError(error)
        }
        return try events.map(Self.step)
    }

    /// The screen's step for one run event: the progress panel, or the verified outcome
    /// with the panel it leaves (a staged batch at 70 %, a committed one at 100 %).
    static func step(_ event: PortfolioImportUploadsArea.StreamEvent) throws -> PortfolioImportStreamEvents.Step {
        switch event {
        case .progress(let progress, let percent):
            return .progress(
                ImportProgress(
                    phase: ImportPhase(rawValue: progress.phase), current: progress.current, total: progress.total,
                    imported: progress.imported ?? 0, duplicates: progress.duplicates ?? 0,
                    errors: progress.errors ?? 0, percent: percent))
        case .finished(let result) where result.requiresReview:
            let outcome = try PortfolioImportOutcome(
                batchId: PortfolioImportBatchNumericID(result.batchId), total: nil, skipped: result.skipped,
                imported: 0, duplicates: 0, errors: 0, status: "review_required", requiresReview: true)
            return .finished(outcome, ImportProgress(phase: .reviewRequired, percent: 70))
        case .finished(let result):
            let imported = result.imported ?? 0
            let duplicates = result.duplicates ?? 0
            let errors = result.errors ?? 0
            let outcome = try PortfolioImportOutcome(
                batchId: PortfolioImportBatchNumericID(result.batchId), total: nil, skipped: result.skipped,
                imported: imported, duplicates: duplicates, errors: errors,
                status: errors > 0 ? "completed_with_errors" : "completed", requiresReview: false)
            return .finished(
                outcome,
                ImportProgress(
                    phase: .complete, imported: imported, duplicates: duplicates, errors: errors, percent: 100))
        }
    }
}

import Foundation

/// The portfolio import screens' service: the statement probe and staged upload, the saved
/// parsers, the pickers, the batches and their review, commit, rollback and reconciliation.
public protocol PortfolioImportService: Sendable {
    func importProbe(file: PortfolioImportFile, config: PortfolioImportConfig) async throws -> PortfolioImportProbe
    func importParsers() async throws -> [PortfolioImportParser]
    func importSaveParser(id: PortfolioParserConfigID?, name: String, config: PortfolioImportConfig) async throws
        -> PortfolioImportParser
    func importDeleteParser(id: PortfolioParserConfigID) async throws
    func importAccounts() async throws -> [OpenAPI.Account]
    func importInvestments() async throws -> [PortfolioInvestment]
    func importStream(
        file: PortfolioImportFile, config: PortfolioImportConfig, adapterName: String,
        onProgress: @escaping @Sendable (ImportProgress) async -> Void
    ) async throws -> PortfolioImportOutcome
    func importBatches(limit: Int, offset: Int) async throws -> PortfolioImportBatchPage
    func importPreview(batchId: PortfolioImportBatchNumericID) async throws -> PortfolioImportPreview
    func importOverride(
        batchId: PortfolioImportBatchNumericID, rowIds: [String], investmentId: InvestmentID?, createNew: Bool
    ) async throws
    func importCommit(batchId: PortfolioImportBatchNumericID, accountId: AccountID?) async throws
        -> PortfolioImportCommitResult
    func importRollback(batchId: PortfolioImportBatchNumericID) async throws -> Int
    func importReconciliationPreview(scope: PortfolioImportReconciliationScope) async throws
        -> PortfolioImportReconciliationPlan
    func importReconciliationCommit(scope: PortfolioImportReconciliationScope) async throws
        -> PortfolioImportReconciliationResult
}

/// Where the portfolio import's statement files go (ADR-275 decision 3): the in-process
/// backend takes the typed file and setup directly; no form body is encoded.
public protocol PortfolioImportUploading: Sendable {
    /// The read-only probe of one statement: the detected source and a short preview.
    func probe(file: PortfolioImportFile, config: PortfolioImportConfig) async throws -> PortfolioImportProbe
    /// One staged run: its progress steps, then its terminal step, in order.
    func stage(file: PortfolioImportFile, config: PortfolioImportConfig, adapterName: String) async throws
        -> [PortfolioImportStreamEvents.Step]
}

/// The steps of a staged portfolio run and what they prove.
public enum PortfolioImportStreamEvents: Sendable {
    public enum Step: Equatable, Sendable {
        case progress(ImportProgress)
        /// The terminal step: the staged or committed result and the panel it leaves.
        case finished(PortfolioImportOutcome, ImportProgress)
    }

    /// Each progress panel goes to `onProgress` in order; exactly one terminal step is the
    /// outcome. A second terminal, or none, never reads as a successful import.
    public static func outcome(
        of steps: [Step], onProgress: @Sendable (ImportProgress) async -> Void
    ) async throws -> PortfolioImportOutcome {
        var outcome: PortfolioImportOutcome?
        for step in steps {
            switch step {
            case .progress(let progress):
                await onProgress(progress)
            case .finished(let result, let progress):
                guard outcome == nil else {
                    throw DomainError.defect("Multiple portfolio import terminal events")
                }
                outcome = result
                await onProgress(progress)
            }
        }
        guard let outcome else {
            throw DomainError.defect(
                "Portfolio import ended without a verified result; refresh retained batches before retrying")
        }
        return outcome
    }
}

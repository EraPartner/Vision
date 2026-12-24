import Foundation
public import VisionNativeCore

/// The portfolio import's native service (ADR-275): the statement probe and the staged run, the
/// saved parsers, the pickers, and the batches with their review, commit, rollback and
/// reconciliation, served from the in-process areas. The files and setups go in as typed values
/// (decision 3), under the upload routes' own checks.
public struct BackendPortfolioImportService: PortfolioImportService {
    let scope: ServiceScope
    private let caches: BackendResponseCaches
    private let followUps: LedgerFollowUps

    private static let investmentsPerRead = 1000

    public init(dependencies: InProcessBackend.AppDependencies) {
        scope = ServiceScope(dependencies.database)
        caches = dependencies.caches
        followUps = dependencies.followUps
    }

    // MARK: - The statement

    public func importProbe(
        file: PortfolioImportFile, config: PortfolioImportConfig
    ) async throws -> PortfolioImportProbe {
        try await perform {
            let upload = try PortfolioImportUploadsArea.uploadedFile(file)
            let options = try PortfolioImportProbeArea.parseOptions(PortfolioImportUploadsArea.fields(config.probeFields))
            return try PortfolioImportProbeArea.probe(upload.bytes, filename: upload.originalName, options: options)
                .decode(PortfolioImportProbe.self)
        }
    }

    public func importStream(
        file: PortfolioImportFile, config: PortfolioImportConfig, adapterName: String,
        onProgress: @escaping @Sendable (ImportProgress) async -> Void
    ) async throws -> PortfolioImportOutcome {
        let steps = try await stage(file: file, config: config, adapterName: adapterName)
        return try await PortfolioImportStreamEvents.outcome(of: steps, onProgress: onProgress)
    }

    private func stage(
        file: PortfolioImportFile, config: PortfolioImportConfig, adapterName: String
    ) async throws -> [PortfolioImportStreamEvents.Step] {
        try await perform {
            let pairs = try config.uploadFields(adapterName: adapterName)
            let events = try await run { session in
                try PortfolioImportUploadsArea.streamEvents(
                    session, file: try PortfolioImportUploadsArea.uploadedFile(file),
                    fields: PortfolioImportUploadsArea.fields(pairs))
            }
            return try events.map(Self.step)
        }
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

    // MARK: - The saved parsers

    public func importParsers() async throws -> [PortfolioImportParser] {
        try await call {
            try ImportParsersArea.portfolioList($0).data.decode(PortfolioPage<PortfolioImportParser>.self).items
        }
    }

    public func importSaveParser(
        id: PortfolioParserConfigID?, name: String, config: PortfolioImportConfig
    ) async throws -> PortfolioImportParser {
        try await call { session in
            let config = WireValue(config.payload)
            let saved =
                if let id {
                    try ImportParsersArea.portfolioUpdate(
                        session, id: id.rawValue,
                        ImportParsersArea.portfolioUpdateBody(name: .string(name), config: config))
                } else {
                    try ImportParsersArea.portfolioCreate(
                        session, ImportParsersArea.portfolioCreateBody(name: .string(name), config: config))
                }
            return try saved.data.decode(PortfolioImportParser.self)
        }
    }

    public func importDeleteParser(id: PortfolioParserConfigID) async throws {
        try await call { _ = try ImportParsersArea.portfolioDelete($0, id: id.rawValue) }
    }

    // MARK: - The pickers

    public func importAccounts() async throws -> [OpenAPI.Account] {
        try await call { session in
            let page = try AccountsArea.list(session, active: true, page: nil, caches: caches)
            return try BackendAccountsService.items(of: page).decode([OpenAPI.Account].self)
        }
    }

    /// Every active investment, read in one body so that no holding moves between two pages.
    public func importInvestments() async throws -> [PortfolioInvestment] {
        try await call { session in
            var rows: [PortfolioInvestment] = []
            while true {
                let options = InvestmentsArea.ListOptions(
                    limit: IntegralDouble(value: Double(Self.investmentsPerRead)),
                    offset: IntegralDouble(value: Double(rows.count)), assetClass: nil, active: true)
                let page = try InvestmentsArea.list(session, options, caches: caches).data
                    .decode(PortfolioPage<PortfolioInvestment>.self)
                rows += page.items
                if page.items.isEmpty || rows.count >= page.total { return rows }
            }
        }
    }

    // MARK: - The batches

    public func importBatches(limit: Int, offset: Int) async throws -> PortfolioImportBatchPage {
        try await call { session in
            try PortfolioImportBatchesArea.list(
                session, limit: IntegralDouble(value: Double(limit)), offset: IntegralDouble(value: Double(offset))
            ).data.decode(PortfolioImportBatchPage.self)
        }
    }

    public func importPreview(batchId: PortfolioImportBatchNumericID) async throws -> PortfolioImportPreview {
        try await call {
            try PortfolioImportBatchesArea.preview($0, batchId.rawValue).data.decode(PortfolioImportPreview.self)
        }
    }

    public func importOverride(
        batchId: PortfolioImportBatchNumericID, rowIds: [String], investmentId: InvestmentID?, createNew: Bool
    ) async throws {
        var body = WireObject([("row_ids", .array(rowIds.map(WireValue.string)))])
        if createNew {
            body["create_new"] = .bool(true)
        } else {
            body["investment_id"] = investmentId.map { .int($0.rawValue) } ?? .null
        }
        let resolution = body
        try await call { session in
            _ = try PortfolioImportOverridesArea.resolveRows(
                session, batch: batchId.rawValue, PortfolioImportOverridesArea.bulkBody(.object(resolution)))
        }
    }

    public func importCommit(
        batchId: PortfolioImportBatchNumericID, accountId: AccountID?
    ) async throws -> PortfolioImportCommitResult {
        let result = try await call { session in
            try PortfolioImportCommitArea.commit(session, batchId.rawValue, accountId: accountId?.rawValue)
                .decode(PortfolioImportCommitResult.self)
        }
        // The statement's cash rows are ledger rows: their other half may be in the bank's.
        followUps.scheduleReconcile()
        return result
    }

    public func importRollback(batchId: PortfolioImportBatchNumericID) async throws -> Int {
        try await call { session in
            try PortfolioImportBatchesArea.deleteBatch(session, batchId.rawValue, followUps: followUps).deleted
        }
    }

    // MARK: - The reconciliation of several statements

    public func importReconciliationPreview(
        scope: PortfolioImportReconciliationScope
    ) async throws -> PortfolioImportReconciliationPlan {
        try await call { session in
            let scope = try PortfolioImportReconciliationArea.scope(scope)
            return try session.transaction { try PortfolioImportReconciliationArea.preview(session, scope) }
                .data.decode(PortfolioImportReconciliationPlan.self)
        }
    }

    public func importReconciliationCommit(
        scope: PortfolioImportReconciliationScope
    ) async throws -> PortfolioImportReconciliationResult {
        let result = try await call { session in
            try PortfolioImportCommitArea.commitReviewedPortfolioImports(
                session, PortfolioImportReconciliationArea.scope(scope)
            ).json.decode(PortfolioImportReconciliationResult.self)
        }
        followUps.scheduleReconcile()
        return result
    }
}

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

/// No upload target: every upload fails as backend-unavailable.
public struct UnavailablePortfolioImportUploads: PortfolioImportUploading {
    public init() {}
    public func probe(file: PortfolioImportFile, config: PortfolioImportConfig) async throws -> PortfolioImportProbe {
        throw APIError.backendUnavailable
    }
    public func stage(file: PortfolioImportFile, config: PortfolioImportConfig, adapterName: String) async throws
        -> [PortfolioImportStreamEvents.Step]
    {
        throw APIError.backendUnavailable
    }
}

/// The app's portfolio import service: the statement uploads go to `uploads`; the parsers,
/// pickers, batches, review and reconciliation go through the generated client until the
/// portfolio import area moves onto a native service.
public struct PortfolioImportClientService: PortfolioImportService {
    private let client: APIClient
    private let uploads: any PortfolioImportUploading

    public init(client: APIClient, uploads: any PortfolioImportUploading = UnavailablePortfolioImportUploads()) {
        self.client = client
        self.uploads = uploads
    }

    public func importProbe(file: PortfolioImportFile, config: PortfolioImportConfig) async throws
        -> PortfolioImportProbe
    {
        try await uploads.probe(file: file, config: config)
    }
    public func importParsers() async throws -> [PortfolioImportParser] { try await client.importParsers() }
    public func importSaveParser(id: PortfolioParserConfigID?, name: String, config: PortfolioImportConfig) async throws
        -> PortfolioImportParser
    {
        try await client.importSaveParser(id: id, name: name, config: config)
    }
    public func importDeleteParser(id: PortfolioParserConfigID) async throws { try await client.importDeleteParser(id: id) }
    public func importAccounts() async throws -> [OpenAPI.Account] { try await client.importAccounts() }
    public func importInvestments() async throws -> [PortfolioInvestment] { try await client.importInvestments() }
    public func importStream(
        file: PortfolioImportFile, config: PortfolioImportConfig, adapterName: String,
        onProgress: @escaping @Sendable (ImportProgress) async -> Void
    ) async throws -> PortfolioImportOutcome {
        guard file.data.count <= PortfolioImportFile.maximumBytes else {
            throw PortfolioImportFailure.unverified("Portfolio statement exceeds the upload limit")
        }
        let steps = try await uploads.stage(file: file, config: config, adapterName: adapterName)
        return try await PortfolioImportStreamEvents.outcome(of: steps, onProgress: onProgress)
    }
    public func importBatches(limit: Int, offset: Int) async throws -> PortfolioImportBatchPage {
        try await client.importBatches(limit: limit, offset: offset)
    }
    public func importPreview(batchId: PortfolioImportBatchNumericID) async throws -> PortfolioImportPreview {
        try await client.importPreview(batchId: batchId)
    }
    public func importOverride(
        batchId: PortfolioImportBatchNumericID, rowIds: [String], investmentId: InvestmentID?, createNew: Bool
    ) async throws {
        try await client.importOverride(batchId: batchId, rowIds: rowIds, investmentId: investmentId, createNew: createNew)
    }
    public func importCommit(batchId: PortfolioImportBatchNumericID, accountId: AccountID?) async throws
        -> PortfolioImportCommitResult
    {
        try await client.importCommit(batchId: batchId, accountId: accountId)
    }
    public func importRollback(batchId: PortfolioImportBatchNumericID) async throws -> Int {
        try await client.importRollback(batchId: batchId)
    }
    public func importReconciliationPreview(scope: PortfolioImportReconciliationScope) async throws
        -> PortfolioImportReconciliationPlan
    {
        try await client.importReconciliationPreview(scope: scope)
    }
    public func importReconciliationCommit(scope: PortfolioImportReconciliationScope) async throws
        -> PortfolioImportReconciliationResult
    {
        try await client.importReconciliationCommit(scope: scope)
    }
}

/// The generated client's portfolio import reads and writes; `PortfolioImportClientService`
/// composes them with the native uploads.
extension APIClient {
    public func importParsers() async throws -> [PortfolioImportParser] {
        let page: PortfolioPage<PortfolioImportParser> = try await send(
            InsightRequest(OpenAPIOperations.GetPortfolioParsers(), query: []))
        return page.items
    }
    public func importSaveParser(id: PortfolioParserConfigID?, name: String, config: PortfolioImportConfig) async throws
        -> PortfolioImportParser
    {
        let body = try JSONEncoder().encode(TaxValue.object(["name": .string(name), "config": config.payload]))
        if let id {
            return try await send(
                InsightRequest(
                    OpenAPIOperations.UpdatePortfolioParser(id: id, body: .init()), query: [], bodyOverride: body))
        }
        return try await send(
            InsightRequest(
                OpenAPIOperations.CreatePortfolioParser(body: .init(name: name, config: .init())), query: [],
                bodyOverride: body))
    }
    public func importDeleteParser(id: PortfolioParserConfigID) async throws {
        _ = try await send(OpenAPIOperations.DeletePortfolioParser(id: id))
    }
    public func importAccounts() async throws -> [OpenAPI.Account] {
        try await send(OpenAPIOperations.GetAccounts(active: "true")).items
    }
    public func importInvestments() async throws -> [PortfolioInvestment] {
        var rows: [PortfolioInvestment] = []
        var total: Int?
        while total.map({ rows.count < $0 }) ?? true {
            let page: PortfolioPage<PortfolioInvestment> = try await send(
                InsightRequest(
                    OpenAPIOperations.GetInvestments(active: true, limit: 500, offset: rows.count),
                    query: [
                        .init(name: "active", value: "true"), .init(name: "limit", value: "500"),
                        .init(name: "offset", value: String(rows.count)),
                    ]))
            guard page.total >= 0, total == nil || total == page.total, page.offset == nil || page.offset == rows.count,
                rows.count + page.items.count <= page.total, !page.items.isEmpty || rows.count == page.total,
                page.items.allSatisfy(\.isActive),
                Set((rows + page.items).map(\.id)).count == rows.count + page.items.count
            else { throw PortfolioImportFailure.unverified("Unverified investment picker source") }
            total = page.total
            rows += page.items
        }
        return rows
    }
    public func importBatches(limit: Int, offset: Int) async throws -> PortfolioImportBatchPage {
        let page: PortfolioImportBatchPage = try await send(
            InsightRequest(
                OpenAPIOperations.GetPortfolioImportBatches(limit: limit, offset: offset),
                query: [.init(name: "limit", value: String(limit)), .init(name: "offset", value: String(offset))]))
        try page.validate(limit: limit, offset: offset)
        return page
    }
    public func importPreview(batchId: PortfolioImportBatchNumericID) async throws -> PortfolioImportPreview {
        let preview: PortfolioImportPreview = try await send(
            InsightRequest(OpenAPIOperations.PreviewPortfolioImportBatch(id: batchId.pathID), query: []))
        try preview.validate(batchId: batchId)
        return preview
    }
    public func importOverride(
        batchId: PortfolioImportBatchNumericID, rowIds: [String], investmentId: InvestmentID?, createNew: Bool
    ) async throws {
        guard !rowIds.isEmpty, Set(rowIds).count == rowIds.count,
            rowIds.allSatisfy({ $0.range(of: "^[1-9][0-9]*$", options: .regularExpression) != nil }),
            createNew || (investmentId?.rawValue ?? 0) > 0
        else { throw PortfolioImportFailure.unverified("Invalid investment resolution request") }
        var body: TaxValue = .object(["row_ids": .array(rowIds.map(TaxValue.string))])
        if createNew {
            body["create_new"] = .bool(true)
        } else {
            body["investment_id"] = .number(Decimal(investmentId?.rawValue ?? 0))
        }
        let result: TaxValue = try await send(
            InsightRequest(
                OpenAPIOperations.PortfolioImportRowsInvestmentOverride(id: batchId.pathID, body: .null), query: [],
                bodyOverride: try JSONEncoder().encode(body)))
        guard let resolved = result["resolved"]?.importIntValue, resolved == rowIds.count,
            let returned = result["investment_id"]?.importIntValue, returned > 0,
            result["created"]?.boolValue == createNew, createNew || returned == investmentId?.rawValue
        else { throw PortfolioImportFailure.unverified("Unverified investment resolution response") }
        if createNew {
            _ =
                try result["investment"]?.decode(PortfolioInvestment.self)
                ?? { throw PortfolioImportFailure.unverified("Missing created investment") }()
        }
    }
    public func importCommit(batchId: PortfolioImportBatchNumericID, accountId: AccountID?) async throws
        -> PortfolioImportCommitResult
    {
        let result: PortfolioImportCommitResult = try await send(
            InsightRequest(
                OpenAPIOperations.CommitPortfolioImportBatch(id: batchId.pathID, body: .init(accountId: accountId)),
                query: [])
        )
        guard result.batchId == batchId,
            [result.total, result.imported, result.duplicates, result.errors].allSatisfy({ $0 >= 0 })
        else { throw PortfolioImportFailure.unverified("Unverified portfolio commit response") }
        return result
    }
    public func importRollback(batchId: PortfolioImportBatchNumericID) async throws -> Int {
        let result: TaxValue = try await send(
            InsightRequest(OpenAPIOperations.DeletePortfolioImportBatch(id: batchId.pathID), query: []))
        guard let deleted = result["deleted"]?.importIntValue else {
            throw PortfolioImportFailure.unverified("Unverified portfolio rollback response")
        }
        return deleted
    }
    public func importReconciliationPreview(scope: PortfolioImportReconciliationScope) async throws
        -> PortfolioImportReconciliationPlan
    {
        let result: PortfolioImportReconciliationPlan = try await send(
            InsightRequest(OpenAPIOperations.PreviewPortfolioImportReconciliation(body: try scope.request()), query: []))
        try result.validate(scope: scope)
        return result
    }
    public func importReconciliationCommit(scope: PortfolioImportReconciliationScope) async throws
        -> PortfolioImportReconciliationResult
    {
        let result: PortfolioImportReconciliationResult = try await send(
            InsightRequest(OpenAPIOperations.CommitReviewedPortfolioImports(body: try scope.request()), query: []))
        try result.validate(scope: scope)
        return result
    }
}

/// The steps of a staged portfolio run and what they prove.
public enum PortfolioImportStreamEvents {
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
                    throw PortfolioImportFailure.unverified("Multiple portfolio import terminal events")
                }
                outcome = result
                await onProgress(progress)
            }
        }
        guard let outcome else {
            throw PortfolioImportFailure.ambiguous(
                "Portfolio import ended without a verified result; refresh retained batches before retrying")
        }
        return outcome
    }
}

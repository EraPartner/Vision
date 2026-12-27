import Foundation
public import VisionNativeCore

/// The portfolio import over the request client, for the tests that still send through it
/// (ADR-289). The app uses `BackendPortfolioImportService`.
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
            throw DomainError.validation("Portfolio statement exceeds the upload limit")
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
            else { throw DomainError.defect("Unverified investment picker source") }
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
        else { throw DomainError.defect("Invalid investment resolution request") }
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
        else { throw DomainError.defect("Unverified investment resolution response") }
        if createNew {
            _ =
                try result["investment"]?.decode(PortfolioInvestment.self)
                ?? { throw DomainError.defect("Missing created investment") }()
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
        else { throw DomainError.defect("Unverified portfolio commit response") }
        return result
    }
    public func importRollback(batchId: PortfolioImportBatchNumericID) async throws -> Int {
        let result: TaxValue = try await send(
            InsightRequest(OpenAPIOperations.DeletePortfolioImportBatch(id: batchId.pathID), query: []))
        guard let deleted = result["deleted"]?.importIntValue else {
            throw DomainError.defect("Unverified portfolio rollback response")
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

/// No upload target: every upload fails as backend-unavailable.
public struct UnavailablePortfolioImportUploads: PortfolioImportUploading {
    public init() {}
    public func probe(file: PortfolioImportFile, config: PortfolioImportConfig) async throws -> PortfolioImportProbe {
        throw DomainError.notReady
    }
    public func stage(file: PortfolioImportFile, config: PortfolioImportConfig, adapterName: String) async throws
        -> [PortfolioImportStreamEvents.Step]
    {
        throw DomainError.notReady
    }
}

extension IntIdentifier where Tag == PortfolioImportBatchNumericIDTag {
    /// The same batch as the path parameters name it: the paths carry the batch's decimal text.
    public var pathID: PortfolioImportBatchID { PortfolioImportBatchID(String(rawValue)) }
}

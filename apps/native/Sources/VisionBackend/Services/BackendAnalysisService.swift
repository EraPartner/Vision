import Foundation
public import VisionNativeCore

/// The native analysis service of ADR-275: the analysis workbench's `AnalysisService` and
/// the monitors screen's `AnalysisMonitorsService` served from the in-process catalog,
/// execution, extensions, saved-analyses, proposals, monitors and dossier areas — Swift
/// values in and out, `DomainError` failures, no envelope, no path, no status. The reads
/// take their typed options directly and the dynamic bodies cross as values (ADR-276); the
/// wire parses stay on the parity envelope.
public struct BackendAnalysisService: Sendable, AnalysisService, AnalysisMonitorsService {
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

    // MARK: - AnalysisService

    public func analysisCatalog() async throws -> AnalysisCatalog {
        try AnalysisCatalogArea.catalog.decode(AnalysisCatalog.self)
    }

    public func analysisExecute(_ input: TaxValue) async throws -> AnalysisResult {
        let result: AnalysisResult = try await call { session in
            return try AnalysisExecutionArea.execute(session, JSValue(input))
                .envelopeValue.decode(AnalysisResult.self)
        }
        if let expected = input["requestId"]?.stringValue, result.requestId != expected {
            throw AnalysisDecode.failure("Analysis result belongs to a different request")
        }
        if result.window.kind == .page, let expected = input["offset"]?.decimalValue,
            result.window.offset.map({ Decimal($0) }) != expected
        {
            throw AnalysisDecode.failure("Analysis result belongs to a different page")
        }
        return result
    }

    public func analysisCancel(requestId: String) async throws -> TaxValue {  // lint:allow raw-id client-generated correlation token for an in-flight request, not a stored entity
        return try AnalysisExecutionArea.cancel(try AnalysisExecutionArea.cancelRequestId(requestId))
            .envelopeValue.decode(TaxValue.self)
    }

    public func analysisDrill(plan: AnalysisPlan, row: AnalysisRow, requestId: String) async throws -> AnalysisResult {  // lint:allow raw-id client-generated correlation token for an in-flight request, not a stored entity
        let input: TaxValue = .object([
            "plan": try TaxValue(encoding: plan), "row": .object(row), "requestId": .string(requestId),
        ])
        let result: AnalysisResult = try await call { session in
            return try AnalysisExecutionArea.drill(session, JSValue(input))
                .envelopeValue.decode(AnalysisResult.self)
        }
        if result.requestId != requestId {
            throw AnalysisDecode.failure("Drill result belongs to a different request")
        }
        return result
    }

    public func analysisPivot(plan: AnalysisPlan, config: AnalysisPivotConfig, requestId: String) async throws  // lint:allow raw-id client-generated correlation token for an in-flight request, not a stored entity
        -> AnalysisPivotResult
    {
        let body: TaxValue = .object([
            "plan": try TaxValue(encoding: plan), "config": try TaxValue(encoding: config),
            "requestId": .string(requestId),
        ])
        return try await call { session in
            return try AnalysisExecutionArea.pivot(session, JSValue(body))
                .envelopeValue.decode(AnalysisPivotResult.self)
        }
    }

    public func evaluateExtension(_ input: TaxValue) async throws -> AnalysisExtensionOutput {
        return try AnalysisExtensionsArea.evaluate(JSValue(input))
            .envelopeValue.decode(AnalysisExtensionOutput.self)
    }

    public func analysisSaved(workspace: AnalysisWorkspace?) async throws -> [AnalysisSaved] {
        let result = try await call { session in
            return try SavedAnalysesArea.list(session, workspace: workspace?.rawValue).data
                .decode(SavedCollection.self)
        }
        guard Set(result.items.map(\.id)).count == result.items.count else {
            throw AnalysisDecode.failure("Repeated saved analysis identifier")
        }
        return result.items
    }

    public func analysisSave(id: SavedAnalysisID?, input: TaxValue) async throws -> AnalysisSaved {
        try await call { session in
            if let id {
                return try SavedAnalysesArea.update(session, id: id.rawValue, body: JSValue(input))
                    .data.decode(AnalysisSaved.self)
            }
            return try SavedAnalysesArea.create(session, body: JSValue(input))
                .data.decode(AnalysisSaved.self)
        }
    }

    public func analysisRunSaved(id: SavedAnalysisID) async throws -> AnalysisSaved {
        try await call { session in
            return try SavedAnalysisRuns.run(session, id: id.rawValue)
                .decode(AnalysisSaved.self)
        }
    }

    public func analysisDeleteSaved(id: SavedAnalysisID) async throws {
        try await call { session in
            _ = try SavedAnalysesArea.delete(session, id: id.rawValue)
        }
    }

    public func analysisVersions(id: SavedAnalysisID) async throws -> [AnalysisSavedVersion] {
        let page = try await call { session in
            return try SavedAnalysesArea.versions(session, id: id.rawValue).data
                .decode(SavedVersionCollection.self)
        }
        return page.items
    }

    public func analysisRestore(id: SavedAnalysisID, version: Int, expectedVersion: Int) async throws -> AnalysisSaved {
        let body: TaxValue = .object([
            "version": .number(Decimal(version)), "expectedVersion": .number(Decimal(expectedVersion)),
        ])
        return try await call { session in
            return try SavedAnalysesArea.restore(session, id: id.rawValue, body: JSValue(body))
                .data.decode(AnalysisSaved.self)
        }
    }

    public func analysisPreviewProposal(_ proposal: AnalysisEditProposal) async throws -> AnalysisProposalPreview {
        try await call { session in
            return try AnalysisProposals.preview(
                session, body: JSValue(try TaxValue(encoding: proposal))
            ).data.decode(AnalysisProposalPreview.self)
        }
    }

    public func analysisApplyProposal(_ proposal: AnalysisEditProposal) async throws -> AnalysisSaved {
        try await call { session in
            return try AnalysisProposals.applyProposal(
                session, body: JSValue(try TaxValue(encoding: proposal))
            ).data.decode(AnalysisSaved.self)
        }
    }

    public func analysisGenerateProposal(id: SavedAnalysisID, instruction: String, model: String?) async throws
        -> AnalysisProposalPreview
    {
        var body: TaxValue = .object(["instruction": .string(instruction)])
        if let model { body["model"] = .string(model) }
        let (instruction, model) = try AnalysisProposals.generateBody(JSValue(body))
        let current: AnalysisProposals.EditableSnapshot = try await call { session in
            guard let saved = try SavedAnalysesArea.savedRow(session, id: id.rawValue) else {
                throw SavedAnalysesArea.analysisError(404, "Saved analysis not found")
            }
            return AnalysisProposals.EditableSnapshot(version: saved.version, editable: AnalysisProposals.editable(saved))
        }
        let content = try await AnalysisProposals.askModel(
            stack, instruction: instruction, current: current.editable, model: model)
        let proposal = try AnalysisProposals.contractProposal(
            content, savedAnalysisId: id.rawValue, baseVersion: current.version)
        return try await call { session in
            try AnalysisProposals.preview(session, proposal).data.decode(AnalysisProposalPreview.self)
        }
    }

    // MARK: - AnalysisInterchangeService

    public func analysisImport(file: AnalysisInterchangeFile, format: AnalysisInterchangeFormat) async throws
        -> AnalysisAttachment
    {
        try AnalysisInterchange.importAttachment(file: file, format: format)
    }

    public func analysisExport(result: AnalysisResult, context: TaxValue, format: AnalysisInterchangeFormat)
        async throws -> AnalysisExportFile
    {
        try AnalysisInterchange.exportFile(result: result, context: context, format: format)
    }

    // MARK: - AnalysisMonitorsService

    public func monitorRules(offset: Int) async throws -> AnalysisMonitorPage<AnalysisMonitorRule> {
        let value = try await call { session in
            return try AnalysisMonitors.list(session, page: (limit: 200, offset: offset)).data
                .decode(AnalysisMonitorPage<AnalysisMonitorRule>.self)
        }
        try value.validate(offset: offset, limit: 200)
        try Self.monitorUnique(value.items.map(\.id))
        return value
    }

    public func monitorAnalyses() async throws -> [AnalysisSaved] { try await analysisSaved(workspace: nil) }

    public func monitorDossiers(offset: Int) async throws -> AnalysisMonitorPage<AnalysisMonitorDossier> {
        let value = try await call { session in
            let page = (limit: 500, offset: offset)
            let rows = try session.rows(
                """
                SELECT id, version, workspace, title,
                  content_json ->> 'question' AS question,
                  content_json ->> 'reviewDate' AS review_date,
                  created_at, updated_at
                FROM research_dossiers ORDER BY updated_at DESC, id DESC LIMIT ? OFFSET ?
                """,
                [.integer(Int64(page.limit)), .integer(Int64(page.offset))])
            let items: [JSONValue] = try rows.map { row in
                .object([
                    "id": .string(try row.text("id")),
                    "version": .int(try row.integerId("version")),
                    "workspace": .string(try row.text("workspace")),
                    "title": .string(try row.text("title")),
                    "question": (try? row.optionalText("question")).map(JSONValue.string) ?? .null,
                    "reviewDate": (try? row.optionalText("review_date")).map(JSONValue.string) ?? .null,
                    "createdAt": .string(try row.instant("created_at").text),
                    "updatedAt": .string(try row.instant("updated_at").text),
                ])
            }
            let total = try TagsArea.countValue(
                try session.row("SELECT CAST(count(*) AS TEXT) AS count FROM research_dossiers"), "dossier count")
            return try HandlerResult(
                data: .object([
                    "items": .array(items), "total": .int(total),
                    "limit": .int(page.limit), "offset": .int(page.offset),
                ])).data.decode(AnalysisMonitorPage<AnalysisMonitorDossier>.self)
        }
        try value.validate(offset: offset, limit: 500)
        try Self.monitorUnique(value.items.map(\.id))
        return value
    }

    public func monitorObservations(id: AnalysisMonitorID, offset: Int) async throws -> AnalysisMonitorPage<
        AnalysisMonitorObservation
    > {
        let value = try await call { session in
            return try AnalysisMonitors.observations(
                session, id: id.rawValue, page: (limit: 200, offset: offset)
            ).data.decode(AnalysisMonitorPage<AnalysisMonitorObservation>.self)
        }
        try value.validate(offset: offset, limit: 200)
        try Self.monitorUnique(value.items.map(\.id))
        guard value.items.allSatisfy({ $0.monitorId == id }) else { throw MonitorWire.invalid("monitorId") }
        return value
    }

    public func monitorNotifications(offset: Int) async throws -> AnalysisMonitorPage<AnalysisMonitorNotification> {
        let value = try await call { session in
            return try AnalysisMonitors.notifications(
                session, page: (limit: 200, offset: offset)
            ).data.decode(AnalysisMonitorPage<AnalysisMonitorNotification>.self)
        }
        try value.validate(offset: offset, limit: 200, notifications: true)
        try Self.monitorUnique(value.items.map(\.id))
        return value
    }

    public func monitorCreate(_ input: TaxValue) async throws -> AnalysisMonitorRule {
        try await call { session in
            return try AnalysisMonitors.create(session, body: JSValue(input))
                .data.decode(AnalysisMonitorRule.self)
        }
    }

    public func monitorUpdate(id: AnalysisMonitorID, patch: TaxValue) async throws -> AnalysisMonitorRule {
        let value = try await call { session in
            return try AnalysisMonitors.patch(
                session, id: id.rawValue, body: JSValue(patch)
            ).data.decode(AnalysisMonitorRule.self)
        }
        guard value.id == id else { throw MonitorWire.invalid("id") }
        return value
    }

    public func monitorDelete(id: AnalysisMonitorID) async throws {
        try await call { session in
            _ = try AnalysisMonitors.delete(session, id: id.rawValue)
        }
    }

    public func monitorCheck(id: AnalysisMonitorID) async throws -> AnalysisMonitorObservation {
        let value = try await call { session in
            guard let observation = try AnalysisMonitorChecks.check(
                session, id: id.rawValue)
            else { throw AnalysisMonitors.failure(409) }
            return try observation.decode(AnalysisMonitorObservation.self)
        }
        guard value.monitorId == id else { throw MonitorWire.invalid("monitorId") }
        return value
    }

    public func monitorReadNotification(id: AnalysisMonitorNotificationID) async throws
        -> AnalysisMonitorNotification
    {
        let value = try await call { session in
            return try AnalysisMonitors.read(session, id: id.rawValue).data
                .decode(AnalysisMonitorNotification.self)
        }
        guard value.id == id, value.readAt != nil else { throw MonitorWire.invalid("id/readAt") }
        return value
    }

    // MARK: - The seam's helpers

    private static func monitorUnique<ID: Hashable & RawRepresentable>(_ ids: [ID]) throws where ID.RawValue == String {
        guard Set(ids).count == ids.count, ids.allSatisfy({ UUID(uuidString: $0.rawValue) != nil }) else {
            throw MonitorWire.invalid("ids")
        }
    }

    private func call<Value: Sendable>(_ body: @Sendable (BackendSession) throws -> Value) async throws -> Value {
        do {
            return try await database.run(body)
        } catch let error as BackendHTTPError {
            throw DomainError(error)
        }
    }
}

/// The saved-analysis list and version pages, as the client's private collection types read
/// them (`items`, and `total` on the list).
private struct SavedCollection: Decodable, Sendable {
    let items: [AnalysisSaved]
}

private struct SavedVersionCollection: Decodable, Sendable {
    let items: [AnalysisSavedVersion]
}

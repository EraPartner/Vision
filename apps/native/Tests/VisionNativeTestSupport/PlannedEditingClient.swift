public import Foundation
public import VisionNativeCore

extension APIClient: PlannedEditingService {
    public func createPlannedPayment(_ body: OpenAPI.PlannedTransactionCreate) async throws
        -> OpenAPI.PlannedTransaction
    {
        try await send(OpenAPIOperations.CreatePlannedTransaction(body: body))
    }

    public func updatePlannedPayment(id: PlannedTransactionID, patch: PlannedPaymentPatch) async throws -> OpenAPI.PlannedTransaction {
        try await send(PlannedPaymentPatchRequest(id: id, patch: patch))
    }

    public func trackPlannedPayment(_ body: PlannedTrackBody) async throws -> OpenAPI.PlannedTransaction {
        try await send(PlannedTrackRequest(body: body))
    }

    public func executePlannedPayment(id: PlannedTransactionID, transactionId: TransactionID, executionDate: String?) async throws
        -> OpenAPI.PlannedTransaction
    {
        try await send(
            OpenAPIOperations.ExecutePlannedTransaction(
                id: id,
                body: OpenAPIOperations.ExecutePlannedTransaction.Body(
                    executedTransactionId: transactionId,
                    executionDate: executionDate.map { try CalendarDay(validating: $0) })))
    }

    public func unlinkPlannedPayment(id: PlannedTransactionID, transactionId: TransactionID) async throws
        -> OpenAPI.PlannedTransaction
    {
        try await send(OpenAPIOperations.UnlinkPlannedExecution(id: id, transactionId: transactionId))
    }

    public func matchSuggestions() async throws -> [PlannedMatchSuggestion] {
        try await send(OpenAPIOperations.GetPlannedMatchSuggestions()).items
    }

    public func recurringPatterns() async throws -> [PlannedRecurringPattern] {
        let body: JSONValue
        do {
            body = try await performUnlogged(OpenAPIOperations.GetRecurringPatterns(), preservingMeta: false).data
        } catch let error as APIError {
            // Fail-soft: recurrence detection is optional enrichment; a contract mismatch is a
            // defect and surfaces.
            if case .contract = error { throw error }
            return []
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return []
        }
        return try PlannedRecurringPattern.list(from: body)
    }

    public func linkCandidates(_ query: PlannedLinkQuery) async throws -> [OpenAPI.Transaction] {
        try await send(query.operation).items
    }

    public func setting(key: SettingKey) async throws -> OpenAPI.Setting {
        try await send(OpenAPIOperations.GetSetting(key: key))
    }

    public func saveSetting(key: SettingKey, value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting {
        try await send(
            OpenAPIOperations.SaveSetting(
                key: key,
                body: OpenAPIOperations.SaveSetting.Body(
                    value: value, expected: try OpenAPI.SettingBaseline(json: expected))))
    }
}

/// `PATCH /api/planned-transactions/{id}` (operationId `updatePlannedTransaction`) with a body
/// that can carry explicit nulls, which the generated `Body` drops.
public struct PlannedPaymentPatchRequest: APIOperation {
    public typealias Response = OpenAPI.PlannedTransaction
    public static let operationId = OpenAPIOperations.UpdatePlannedTransaction.operationId
    public static let method = OpenAPIOperations.UpdatePlannedTransaction.method
    public static let pathTemplate = OpenAPIOperations.UpdatePlannedTransaction.pathTemplate

    public var id: PlannedTransactionID
    public var patch: PlannedPaymentPatch

    public init(id: PlannedTransactionID, patch: PlannedPaymentPatch) {
        self.id = id
        self.patch = patch
    }

    public var path: String { OpenAPIOperations.UpdatePlannedTransaction(id: id, body: .init()).path }

    public func encodedBody() throws -> Data? {
        try APIBody.encode(patch)
    }
}

/// `POST /api/planned-transactions` (operationId `createPlannedTransaction`) with Track's body.
public struct PlannedTrackRequest: APIOperation {
    public typealias Response = OpenAPI.PlannedTransaction
    public static let operationId = OpenAPIOperations.CreatePlannedTransaction.operationId
    public static let method = OpenAPIOperations.CreatePlannedTransaction.method
    public static let pathTemplate = OpenAPIOperations.CreatePlannedTransaction.pathTemplate

    public var body: PlannedTrackBody

    public init(body: PlannedTrackBody) {
        self.body = body
    }

    public var path: String { Self.pathTemplate }

    public func encodedBody() throws -> Data? {
        try APIBody.encode(body)
    }
}

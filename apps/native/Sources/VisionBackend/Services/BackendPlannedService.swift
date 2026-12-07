import Foundation
public import VisionNativeCore

/// The native planned-payments service of ADR-275: the screens' `PlannedPaymentsService` and
/// `PlannedEditingService` served from the in-process `PlannedArea` (with the recurring
/// patterns of `InfoArea` and the link dialog's transaction search) — Swift values in and out,
/// `DomainError` failures, no envelope, no path, no status. The area's route parsers still
/// read a request value the service builds from typed inputs (`NativeRequest`), until each
/// gets its typed core.
public struct BackendPlannedService: Sendable, PlannedPaymentsService, PlannedEditingService {
    private let database: BackendDatabase
    private let caches: BackendResponseCaches

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(database: dependencies.database, caches: dependencies.caches)
    }

    init(database: BackendDatabase, caches: BackendResponseCaches) {
        self.database = database
        self.caches = caches
    }

    // MARK: - PlannedPaymentsService

    public func plannedPayments(includePaused: Bool) async throws -> [OpenAPI.PlannedTransaction] {
        try await call { session in
            var filters = PlannedArea.Filters()
            filters.active = !includePaused
            let page = try PlannedArea.getAll(session, filters, limit: 1000, offset: 0)
            return try JSONValue.array(page.0.map(\.json)).decode(OpenAPI.PlannedTransactionList.self).items
        }
    }

    public func plannedTotals(currency: CurrencyCode) async throws -> OpenAPI.PlannedTotals? {
        try await call { session in
            return try PlannedArea.totals(session, currency: currency.rawValue).data
                .decode(OpenAPI.PlannedTotals.self)
        }
    }

    public func setPlannedPaymentActive(
        id: PlannedTransactionID, isActive: Bool
    ) async throws -> OpenAPI.PlannedTransaction {
        try await call { session in
            let request = try NativeRequest.make(
                OpenAPIOperations.UpdatePlannedTransaction(
                    id: id, body: OpenAPIOperations.UpdatePlannedTransaction.Body(isActive: isActive)))
            return try PlannedArea.update(session, id: id, request: request).data
                .decode(OpenAPI.PlannedTransaction.self)
        }
    }

    public func deletePlannedPayment(id: PlannedTransactionID) async throws {
        try await call { session in
            _ = try PlannedArea.remove(session, id: id)
        }
    }

    public func transaction(id: TransactionID) async throws -> OpenAPI.Transaction? {
        try await call { session in
            var query = TransactionsArea.ListQuery()
            query.filters.transactionId = id
            query.limit = JavaScriptInteger(value: 1)
            return try TransactionsArea.list(session, query).data
                .decode(OpenAPI.TransactionList.self).items.first
        }
    }

    // MARK: - PlannedEditingService

    public func createPlannedPayment(_ body: OpenAPI.PlannedTransactionCreate) async throws
        -> OpenAPI.PlannedTransaction
    {
        try await call { session in
            let request = try NativeRequest.make(OpenAPIOperations.CreatePlannedTransaction(body: body))
            return try PlannedArea.create(session, fields: try PlannedArea.createFields(request)).data
                .decode(OpenAPI.PlannedTransaction.self)
        }
    }

    public func updatePlannedPayment(
        id: PlannedTransactionID, patch: PlannedPaymentPatch
    ) async throws -> OpenAPI.PlannedTransaction {
        try await call { session in
            let request = try NativeRequest.make(PlannedPaymentPatchRequest(id: id, patch: patch))
            return try PlannedArea.update(session, id: id, request: request).data
                .decode(OpenAPI.PlannedTransaction.self)
        }
    }

    public func trackPlannedPayment(_ body: PlannedTrackBody) async throws -> OpenAPI.PlannedTransaction {
        try await call { session in
            let request = try NativeRequest.make(PlannedTrackRequest(body: body))
            return try PlannedArea.create(session, fields: try PlannedArea.createFields(request)).data
                .decode(OpenAPI.PlannedTransaction.self)
        }
    }

    public func executePlannedPayment(
        id: PlannedTransactionID, transactionId: TransactionID, executionDate: String?
    ) async throws -> OpenAPI.PlannedTransaction {
        try await call { session in
            let request = try NativeRequest.make(
                OpenAPIOperations.ExecutePlannedTransaction(
                    id: id,
                    body: OpenAPIOperations.ExecutePlannedTransaction.Body(
                        executedTransactionId: transactionId,
                        executionDate: executionDate.map { try CalendarDay(validating: $0) })))
            return try PlannedArea.execute(
                session, id: try PlannedArea.pathId(request), body: try PlannedArea.executeBody(request)
            ).data.decode(OpenAPI.PlannedTransaction.self)
        }
    }

    public func matchSuggestions() async throws -> [PlannedMatchSuggestion] {
        try await call { session in
            try PlannedArea.matchSuggestions(session).data
                .decode(OpenAPIOperations.GetPlannedMatchSuggestions.Response.self).items
        }
    }

    public func recurringPatterns() async throws -> [PlannedRecurringPattern] {
        do {
            return try await call { session in
                return try InfoArea.recurringPatterns(session, caches: caches).data
                    .decode([PlannedRecurringPattern].self)
            }
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as DecodingError {
            // A contract mismatch is a defect and surfaces, as on the web's fail-soft read.
            throw error
        } catch {
            // Fail-soft: recurrence detection is optional enrichment.
            return []
        }
    }

    public func linkCandidates(_ query: PlannedLinkQuery) async throws -> [OpenAPI.Transaction] {
        try await call { session in
            var list = TransactionsArea.ListQuery()
            list.filters.startDate = CalendarDay(query.startDate)?.description
            list.filters.endDate = CalendarDay(query.endDate)?.description
            if !query.bankAccount.isEmpty { list.filters.bankAccount = query.bankAccount }
            if let recipientId = query.recipientId {
                list.filters.recipientId = recipientId
            } else if !query.recipientName.isEmpty {
                list.filters.recipientName = query.recipientName
            } else if let paymentRecipient = query.paymentRecipient, !paymentRecipient.isEmpty {
                list.filters.recipientName = paymentRecipient
            }
            if query.uncategorised {
                list.uncategorised = true
                list.filters.categoryId = nil
                list.filters.categoryIds = nil
                list.filters.active = true
            } else {
                list.filters.active = query.active
            }
            list.limit = JavaScriptInteger(value: 50)
            return try TransactionsArea.list(session, list).data
                .decode(OpenAPI.TransactionList.self).items
        }
    }

    public func setting(key: SettingKey) async throws -> OpenAPI.Setting {
        try await call { session in
            guard try SettingsArea.get(session, key: key.rawValue).objectValue != nil else {
                throw DomainError.internal("the setting record lost its shape")
            }
            return try SettingsArea.get(session, key: key.rawValue).envelopeValue.decode(OpenAPI.Setting.self)
        }
    }

    public func saveSetting(key: SettingKey, value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting {
        try await call { session in
            try SettingsArea.checkWriteKey(key.rawValue)
            guard let valueJSON = JSValue.parse(try APIBody.encode(value)),
                let expectedJSON = JSValue.parse(try APIBody.encode(expected)),
                let baseline = SettingsArea.Expectation(expectedJSON)
            else { throw DomainError.validation("Missing or invalid expected setting baseline") }
            let validated = try SettingsArea.validate(key: key.rawValue, value: valueJSON)
            guard try SettingsArea.replace(session, key: key.rawValue, value: validated, expected: baseline).objectValue
                != nil
            else { throw DomainError.internal("the saved setting record lost its shape") }
            return try SettingsArea.replace(session, key: key.rawValue, value: validated, expected: baseline)
                .envelopeValue.decode(OpenAPI.Setting.self)
        }
    }

    // MARK: - The seam's helpers

    private func call<Value: Sendable>(_ body: @Sendable (BackendSession) throws -> Value) async throws -> Value {
        do {
            return try await database.run(body)
        } catch let error as BackendHTTPError {
            throw DomainError(error)
        }
    }
}

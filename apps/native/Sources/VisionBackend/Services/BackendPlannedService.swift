import Foundation
public import VisionNativeCore

/// The native planned-payments service of ADR-275: the screens' `PlannedPaymentsService` and
/// `PlannedEditingService` served from the in-process `PlannedArea` (with the recurring
/// patterns of `InfoArea` and the link dialog's transaction search) — Swift values in and out,
/// `DomainError` failures, no envelope, no path, no status; the wire parses stay on the
/// parity envelope.
public struct BackendPlannedService: Sendable, PlannedPaymentsService, PlannedEditingService {
    let scope: ServiceScope
    private let caches: BackendResponseCaches

    public init(dependencies: InProcessBackend.AppDependencies) {
        self.init(database: dependencies.database, caches: dependencies.caches)
    }

    init(database: BackendDatabase, caches: BackendResponseCaches) {
        scope = ServiceScope(database)
        self.caches = caches
    }

    // MARK: - PlannedPaymentsService

    public func associatedPayments(_ association: PlannedAssociation) async throws -> [OpenAPI.PlannedTransaction] {
        try await call { session in
            var filters = PlannedArea.Filters()
            filters.active = false
            switch association {
            case .account(let id): filters.accountId = id
            case .transaction(let id): filters.executionTransactionId = id
            }
            // Apply the relationship before pagination, even if the linked payment is archived.
            let page = try PlannedArea.getAll(session, filters, limit: -1, offset: 0)
            return try JSONValue.array(page.0.map(\.json)).decode([OpenAPI.PlannedTransaction].self)
        }
    }

    public func plannedPayments(includePaused: Bool) async throws -> [OpenAPI.PlannedTransaction] {
        try await call { session in
            var filters = PlannedArea.Filters()
            filters.active = !includePaused
            let page = try PlannedArea.getAll(session, filters, limit: 1000, offset: 0)
            return try JSONValue.array(page.0.map(\.json)).decode([OpenAPI.PlannedTransaction].self)
        }
    }

    public func plannedCalculation(currency: CurrencyCode) async throws -> PlannedCalculation? {
        try await call { session in
            var lines: PlannedArea.Contributions? = .init()
            let result = try PlannedArea.totals(session, currency: currency.rawValue, contributions: &lines)
            return PlannedCalculation(
                totals: try result.data.decode(OpenAPI.PlannedTotals.self), window: lines?.window,
                monthly: lines?.monthly, restOfMonth: lines?.restOfMonth, records: lines?.records ?? [])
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
            try PlannedArea.update(
                session, id: id, fields: WireObject([("is_active", .bool(isActive))]))
                .data.decode(OpenAPI.PlannedTransaction.self)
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
            query.limit = IntegralDouble(value: 1)
            return try TransactionsArea.list(session, query).data
                .decode(OpenAPI.TransactionList.self).items.first
        }
    }

    public func transactions(ids: [TransactionID]) async -> [TransactionID: Result<OpenAPI.Transaction?, any Error>] {
        do {
            let found = try await call { session in
                var query = TransactionsArea.ListQuery()
                query.filters.transactionIds = ids
                query.limit = IntegralDouble(value: Double(ids.count))
                return try TransactionsArea.attachTags(session, TransactionsArea.page(session, query))
                    .map { try $0.json.decode(OpenAPI.Transaction.self) }
            }
            let byID = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return Dictionary(ids.map { ($0, .success(byID[$0])) }, uniquingKeysWith: { first, _ in first })
        } catch {
            // One unreadable row must not hide the others.
            return await transactionsOneByOne(ids: ids)
        }
    }

    // MARK: - PlannedEditingService

    public func createPlannedPayment(_ body: OpenAPI.PlannedTransactionCreate) async throws
        -> OpenAPI.PlannedTransaction
    {
        try await call { session in
            return try PlannedArea.create(session, fields: PlannedArea.createFields(of: body)).data
                .decode(OpenAPI.PlannedTransaction.self)
        }
    }

    public func updatePlannedPayment(
        id: PlannedTransactionID, patch: PlannedPaymentPatch
    ) async throws -> OpenAPI.PlannedTransaction {
        try await call { session in
            return try PlannedArea.update(session, id: id, fields: PlannedArea.patchFields(of: patch)).data
                .decode(OpenAPI.PlannedTransaction.self)
        }
    }

    public func trackPlannedPayment(_ body: PlannedTrackBody) async throws -> OpenAPI.PlannedTransaction {
        try await call { session in
            return try PlannedArea.create(session, fields: PlannedArea.createFields(of: body)).data
                .decode(OpenAPI.PlannedTransaction.self)
        }
    }

    public func executePlannedPayment(
        id: PlannedTransactionID, transactionId: TransactionID, executionDate: String?
    ) async throws -> OpenAPI.PlannedTransaction {
        try await call { session in
            let body = PlannedArea.ExecuteBody(
                executedTransactionId: transactionId,
                executionDate: try executionDate.map { try CalendarDay(validating: $0).description })
            return try PlannedArea.execute(session, id: id, body: body)
                .data.decode(OpenAPI.PlannedTransaction.self)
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
                // The detector answers `{ patterns, total }`, not a bare array (Astra report 9 #7).
                return try InfoArea.recurringPatterns(session, caches: caches).data
                    .decode(RecurringPatternsAnswer.self).patterns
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
            list.limit = IntegralDouble(value: Double(PlannedLinkModel.candidateLimit))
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
            let valueJSON = WireValue(value)
            let expectedJSON = WireValue(expected)
            guard let baseline = SettingsArea.Expectation(expectedJSON)
            else { throw DomainError.validation("Missing or invalid expected setting baseline") }
            let validated = try SettingsArea.validate(key: key.rawValue, value: valueJSON)
            // One write: a second `replace` with the same baseline would conflict with the first
            // and report a failure for a save that landed (Astra report 9 #6).
            let saved = try SettingsArea.replace(session, key: key.rawValue, value: validated, expected: baseline)
            guard saved.objectValue != nil
            else { throw DomainError.internal("the saved setting record lost its shape") }
            return try saved.envelopeValue.decode(OpenAPI.Setting.self)
        }
    }

    // MARK: - The seam's helpers
}

/// `GET /api/info/recurring-patterns`' data: the detected patterns and their count.
private struct RecurringPatternsAnswer: Decodable {
    let patterns: [PlannedRecurringPattern]
}

public import Foundation
public import VisionNativeCore

/// The native splits service of ADR-275: the screens' `SplitsService` served from the
/// in-process `SplitsArea` (and the transactions list behind the person detail) — Swift
/// values in and out, `DomainError` failures, no envelope, no path, no status. The area's
/// route parsers still read a request value the service builds from typed inputs
/// (`NativeRequest`), until each gets its typed core.
public struct BackendSplitsService: SplitsService, Sendable {
    private let database: BackendDatabase

    public init(database: BackendDatabase) {
        self.database = database
    }

    public func splits(transactionId: TransactionID) async throws -> [OpenAPI.Split] {
        try await call { session in
            let request = try NativeRequest.make(OpenAPIOperations.GetSplitsByTransaction(id: transactionId))
            return try SplitsArea.splitsByTransaction(session, request: request).data
                .decode(OpenAPIOperations.GetSplitsByTransaction.Response.self).items
        }
    }

    public func createSplits(transactionId: TransactionID, shares: [SplitShare]) async throws {
        let rows = shares.map { share in
            OpenAPIOperations.CreateSplitBatch.Body.SplitsItem(
                recipientId: share.recipientId, amount: share.amount, note: share.note)
        }
        let body = try NativeRequest.body(
            OpenAPIOperations.CreateSplitBatch.Body(transactionId: transactionId, splits: rows))
        try await call { session in
            _ = try SplitsArea.createBatch(session, body: try Self.parsed(body))
        }
    }

    public func bulkSplit(
        transactionIds: [TransactionID], recipientId: RecipientID, mode: BulkSplitMode
    ) async throws -> OpenAPI.BulkSplitResult {
        let request = try NativeRequest.make(
            OpenAPIOperations.CreateBulkSplits(
                body: .init(
                    transactionIds: transactionIds, recipientId: recipientId,
                    mode: OpenAPIOperations.CreateBulkSplits.Body.Mode(rawValue: mode.rawValue))))
        return try await call { session in
            try SplitsArea.createBulk(session, body: try Self.parsed(request.body ?? Data())).data
                .decode(OpenAPI.BulkSplitResult.self)
        }
    }

    public func owedSummary(currency: CurrencyCode) async throws -> OwedSummaryPage {
        try await call { session in
            let request = try NativeRequest.make(OpenAPIOperations.GetSplitsOwed(currency: currency))
            let page = try SplitsArea.owedSummaryResult(session, request: request).data
                .decode(OpenAPIOperations.GetSplitsOwed.Response.self)
            return OwedSummaryPage(items: page.items, summary: page.summary)
        }
    }

    public func owed(recipientId: RecipientID, currency: CurrencyCode) async throws -> OwedDetailPage {
        try await call { session in
            let request = try NativeRequest.make(
                OpenAPIOperations.GetSplitOwedByRecipient(id: recipientId, currency: currency))
            let page = try SplitsArea.owedByRecipientResult(session, request: request).data
                .decode(OpenAPIOperations.GetSplitOwedByRecipient.Response.self)
            return OwedDetailPage(items: page.items, summary: page.summary)
        }
    }

    public func exportOwedCsv(recipientId: RecipientID) async throws -> Data {
        try await call { session in
            let request = try NativeRequest.make(OpenAPIOperations.ExportSplitsOwedCsv(id: recipientId))
            guard let file = try SplitsArea.owedExport(session, request: request).file else {
                throw DomainError.internal("the owed export wrote no file")
            }
            return file
        }
    }

    public func recordPayment(splitId: SplitID, amount: Decimal) async throws {
        let body = try NativeRequest.body(OpenAPIOperations.PaySplit.Body(amount: amount))
        try await call { session in
            _ = try SplitsArea.pay(session, id: splitId, body: try Self.parsed(body))
        }
    }

    public func settle(splitId: SplitID) async throws {
        try await call { session in
            _ = try SplitsArea.settle(session, id: splitId)
        }
    }

    public func settleAll(recipientId: RecipientID) async throws -> Int {
        try await call { session in
            let answer = try SplitsArea.settleAll(session, recipient: recipientId).data
                .decode(JSONValue.self)
            return answer["settled_count"].flatMap(Self.wholeNumber) ?? 0
        }
    }

    public func deleteSplit(id: SplitID) async throws {
        try await call { session in
            _ = try SplitsArea.delete(session, id: id)
        }
    }

    public func recipientTransactions(
        groupId: RecipientGroupID, offset: Int, limit: Int
    ) async throws -> TransactionPage {
        try await call { session in
            var query = TransactionsArea.ListQuery()
            query.filters.recipientGroupId = RecipientID(rawValue: groupId.rawValue)
            query.limit = JavaScriptInteger(value: Double(limit))
            query.offset = JavaScriptInteger(value: Double(offset))
            query.sortBy = "transaction_date"
            query.sortDir = "desc"
            let list = try TransactionsArea.list(session, query).data.decode(OpenAPI.TransactionList.self)
            return TransactionPage(items: list.items, total: list.total)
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

    static func parsed(_ body: Data) throws -> JSValue? {
        try RequestBody.parseJavaScript(body)
    }

    static func wholeNumber(_ value: JSONValue?) -> Int? {
        if case .int(let number) = value { return number }
        if case .double(let number) = value { return number.isFinite ? Int(number) : nil }
        return nil
    }
}

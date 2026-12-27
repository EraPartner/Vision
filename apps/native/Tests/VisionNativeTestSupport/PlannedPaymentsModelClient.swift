import Foundation
public import VisionNativeCore

extension APIClient: PlannedPaymentsService {
    public func plannedTotals(currency: CurrencyCode) async throws -> OpenAPI.PlannedTotals? {
        try await send(OpenAPIOperations.GetPlannedTotals(currency: currency))
    }

    public func plannedPayments(includePaused: Bool) async throws -> [OpenAPI.PlannedTransaction] {
        try await send(OpenAPIOperations.GetPlannedTransactions(limit: 1000, active: !includePaused)).items
    }

    public func setPlannedPaymentActive(id: PlannedTransactionID, isActive: Bool) async throws -> OpenAPI.PlannedTransaction {
        try await send(
            OpenAPIOperations.UpdatePlannedTransaction(
                id: id, body: OpenAPIOperations.UpdatePlannedTransaction.Body(isActive: isActive)))
    }

    public func deletePlannedPayment(id: PlannedTransactionID) async throws {
        _ = try await send(OpenAPIOperations.DeletePlannedTransaction(id: id))
    }

    public func transaction(id: TransactionID) async throws -> OpenAPI.Transaction? {
        try await send(OpenAPIOperations.GetTransactions(limit: 1, transactionId: id)).items.first
    }
}

public import VisionNativeCore

extension BackendAccountsService {
    public func openingAnchor(
        id: AccountID, currency: CurrencyCode
    ) async throws -> OpenAPI.Account.StatementBalancesItem? {
        try await database.run { session in
            try AccountsArea.openingAnchor(session, id: id, currency: currency)
        }
    }
}

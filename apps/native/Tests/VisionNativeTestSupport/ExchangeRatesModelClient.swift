import Foundation
public import VisionNativeCore

extension APIClient: ExchangeRatesService {
    public func exchangeRates() async throws -> OpenAPI.ExchangeRates {
        try await send(OpenAPIOperations.GetExchangeRates(dbOnly: true))
    }

    public func refreshExchangeRates() async throws -> OpenAPI.InfoMessage {
        try await send(OpenAPIOperations.RefreshExchangeRates())
    }
}

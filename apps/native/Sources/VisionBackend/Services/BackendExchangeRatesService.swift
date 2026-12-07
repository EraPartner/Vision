import Foundation
public import VisionNativeCore

/// The native exchange-rates service of ADR-275: the screens' `ExchangeRatesService` served
/// from the in-process `ExchangeRatesArea` — the stored list and the provider refresh, Swift
/// values in and out, `DomainError` failures, no envelope, no path, no status. The network
/// policy of Settings › Privacy (ADR-271) still gates the providers the refresh fetches.
public struct BackendExchangeRatesService: ExchangeRatesService, Sendable {
    private let database: BackendDatabase
    private let ungated: any ProviderFetching

    public init(database: BackendDatabase, fetcher: any ProviderFetching = URLSessionProviderFetcher()) {
        self.database = database
        self.ungated = fetcher
    }

    /// The stored rates (`dbOnly: true`): the screens never ask a read to warm the cache.
    public func exchangeRates() async throws -> OpenAPI.ExchangeRates {
        let listed = try await database.run { session in
            try ExchangeRatesArea.list(session)
        }
        return try JSONDecoder().decode(OpenAPI.ExchangeRates.self, from: Data(listed.body.jsonText.utf8))
    }

    /// The refresh: both providers, ECB winning where they overlap. A refresh that stored no
    /// rate is a failure (Astra report 1, finding 15).
    public func refreshExchangeRates() async throws -> OpenAPI.InfoMessage {
        let fetcher = NetworkPolicyFetcher(ungated, source: .exchangeRates, database: database)
        guard await ExchangeRatesArea.refresh(database: database, fetcher: fetcher) else {
            throw DomainError.internal("No exchange-rate provider returned rates")
        }
        return OpenAPI.InfoMessage(message: "Exchange rates refreshed from ECB")
    }
}

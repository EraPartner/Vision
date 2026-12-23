import Foundation
public import VisionNativeCore

/// The native exchange-rates service of ADR-275: the screens' `ExchangeRatesService` served
/// from the in-process `ExchangeRatesArea` — the stored list and the provider refresh, Swift
/// values in and out, `DomainError` failures, no envelope, no path, no status. The network
/// policy of Settings › Privacy (ADR-271) still gates the providers the refresh fetches.
public struct BackendExchangeRatesService: ExchangeRatesService, Sendable {
    let scope: ServiceScope
    private let fetcher: NetworkPolicyFetcher

    public init(dependencies: InProcessBackend.AppDependencies) {
        scope = ServiceScope(dependencies.database)
        fetcher = dependencies.network.fetcher(for: .exchangeRates)
    }

    /// The stored rates (`dbOnly: true`): the screens never ask a read to warm the cache.
    public func exchangeRates() async throws -> OpenAPI.ExchangeRates {
        try await call { session in
            try ExchangeRatesArea.list(session).body.envelopeValue.decode(OpenAPI.ExchangeRates.self)
        }
    }

    /// The refresh: both providers, ECB winning where they overlap. A refresh that stored no
    /// rate is a failure (Astra report 1, finding 15).
    public func refreshExchangeRates() async throws -> OpenAPI.InfoMessage {
        try await perform { try await ExchangeRatesArea.userRefresh(database: database, fetcher: fetcher) }
        return OpenAPI.InfoMessage(message: "Exchange rates refreshed from ECB")
    }
}

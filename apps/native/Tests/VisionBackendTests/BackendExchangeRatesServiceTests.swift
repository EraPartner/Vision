import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The native exchange-rates service of ADR-275: the stored list and the provider refresh
/// served from the in-process area, beside the envelope path the parity corpus replays.
@Suite struct BackendExchangeRatesServiceTests {
    static let seed: [String] = [
        """
        INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at) VALUES
        ('USD', vision_numeric('0.9123456789', 20, 10), '2099-01-02', 1, '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z'),
        ('AUD', vision_numeric('0.61', 20, 10), '2099-01-01', 1, '2025-03-02T10:00:00.123456Z', '2025-03-01T09:00:00.000000Z')
        """
    ]

    static func service(fetcher: any ProviderFetching = ParityTests.StubFetcher(stubs: [:]))
        throws -> (BackendExchangeRatesService, URL)
    {
        let file = try ParityTests.migratedDatabase(seed: seed)
        return (BackendExchangeRatesService(dependencies: .init(database: BackendDatabase(path: file.path), fetcher: fetcher)), file)
    }

    @Test func listsTheStoredRates() async throws {
        let (service, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let rates = try await service.exchangeRates()
        #expect(rates.totalRates == 2)
        #expect(rates.source == .database)
        #expect(rates.isStale == false)
        #expect(rates.rates.count == 2)
        #expect(rates.rates.first { ($0.currency.rawValue == "USD") }?.rateToEur == Decimal(string: "0.9123456789"))
    }

    @Test func refreshStoresTheProvidersAnswer() async throws {
        let ecb = "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml"
        let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <gesmes:Envelope><Cube><Cube time='2026-12-07'>
            <Cube currency='USD' rate='1.0812'/>
            </Cube></Cube></gesmes:Envelope>
            """
        let fetcher = ParityTests.StubFetcher(stubs: [ecb: .init(status: 200, body: xml)])
        let (service, file) = try Self.service(fetcher: fetcher)
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let message = try await service.refreshExchangeRates()
        #expect(message.message == "Exchange rates refreshed from ECB")
        let rates = try await service.exchangeRates()
        // The ECB quotes USD per 1 EUR, so the stored rate to EUR is the reciprocal.
        #expect(
            rates.rates.first { ($0.currency.rawValue == "USD") }?.rateToEur
                == Decimal(string: "0.9248982612"))
    }

    @Test func aRefreshThatStoresNothingFails() async throws {
        let (service, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        await #expect(throws: DomainError.self) { try await service.refreshExchangeRates() }
    }
}

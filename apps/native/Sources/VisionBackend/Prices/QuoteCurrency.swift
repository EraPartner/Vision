import Foundation
import VisionNativeCore

/// The one rule that turns a provider's price into the currency of the holding it prices, for the
/// live prices, the price history and the backfill alike (bug sweep A09-1, A09-2). A provider quotes
/// in its own currency, for some exchanges in hundredths of it: London in pence (`GBp`). A price
/// whose rate is not stored is left out, never stored as it came.
enum QuoteCurrency {
    /// The currency a provider's unit belongs to, and how many of the unit make one of it. A
    /// provider that names no currency (the user's own address) quotes in the holding's own.
    static func unit(_ text: String?, for investment: PricesArea.Investment) -> (code: String, parts: Double) {
        guard let text, !text.isEmpty else { return (own(investment), 1) }
        if let major = ResearchMoney.minorUnits[text] { return (major, 100) }
        return (text.uppercased(), 1)
    }

    /// The holding's currency.
    static func own(_ investment: PricesArea.Investment) -> String {
        AccountsArea.storedCurrencyCode(investment.currency)
    }

    /// A live price in the holding's currency at the latest stored rates.
    static func price(
        _ price: Double, in text: String?, for investment: PricesArea.Investment, rates: [String: PrecisionDecimal]
    ) -> Double? {
        let unit = unit(text, for: investment)
        let amount = price / unit.parts
        return unit.code == own(investment) ? amount : PricesArea.latestConvert(amount, unit.code, own(investment), rates)
    }

    /// Closes in the holding's currency, each at the stored rate on or before its own day. The daily
    /// rates of the days are fetched first when they are not stored yet.
    static func closes(
        _ points: [PricePoint], in text: String?, for investment: PricesArea.Investment, database: BackendDatabase,
        service: PricesService
    ) async throws -> [PricePoint] {
        let unit = unit(text, for: investment)
        let target = own(investment)
        let amounts = points.map { PricePoint(timestampMs: $0.timestampMs, price: $0.price / unit.parts) }
        guard unit.code != target, let first = amounts.map(\.timestampMs).min(), let start = try PriceHistory.dateOnly(first)
        else { return amounts }
        await service.completeRates(of: [unit.code, target], from: start, in: database)
        let index = try await database.run { session in
            try PricesArea.historicalRateIndex(session, currencies: [unit.code, target])
        }
        return try amounts.compactMap { point in
            guard let day = try PriceHistory.dateOnly(point.timestampMs),
                let from = PricesArea.findRate(index, unit.code, day), let to = PricesArea.findRate(index, target, day),
                from > 0, to > 0
            else { return nil }
            return PricePoint(timestampMs: point.timestampMs, price: point.price * from / to)
        }
    }
}

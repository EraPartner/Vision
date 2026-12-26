import Foundation

/// What the stored closes of an investment were computed from: the source, the holding's currency
/// and the bookings that say in which units the user counts. When one of them changes the closes mean
/// something else, and the next backfill fetches them again. An investment without a record has
/// closes from before the bug sweep of December 2026, which stored a provider's numbers as they came,
/// so the first backfill after it is the one-time clean-up (A09-1, A09-2, A09-13, A09-16).
enum QuoteBasis {
    /// The setting that remembers the basis per investment id: `{ "3": "…" }`.
    static let settingKey = "quote_history_basis"

    static func stored(_ session: BackendSession) throws -> WireObject {
        try WarmupAdapters.storedSetting(session, settingKey)?.objectValue ?? WireObject()
    }

    /// The basis of closes stored now, nil for an investment that is priced by hand. The source is
    /// hashed: a custom address can hold a key.
    static func current(_ session: BackendSession, _ investment: PricesArea.Investment) throws -> String? {
        guard let source = PricesArea.closeSource(investment) ?? (isCoinPair(investment) ? "" : nil) else { return nil }
        let units = investment.provider == "yahoo"  // lint:allow string-literal-compare the recorded provider name, from the investment column
            ? try PricesArea.bookedUnits(session, investment.id) : PricesArea.BookedUnits()
        let digest = String(SHA256Digest.hex(Array(source.utf8)).prefix(16))
        let days = units.splits + units.windows.compactMap(\.toDate).map { "-\($0)" }
        return ([digest, QuoteCurrency.own(investment)] + days).joined(separator: " ")
    }

    /// Whether an investment names a Binance pair that is quoted in another coin. No source has its
    /// closes in money, and those that were stored are in that coin (bug sweep A09-14).
    static func isCoinPair(_ investment: PricesArea.Investment) -> Bool {
        investment.provider == "binance" && investment.providerID?.isEmpty == false  // lint:allow string-literal-compare the recorded provider name, from the investment column
            && PricesArea.binancePair(investment).isEmpty
    }

    /// Whether the stored closes have to be fetched again.
    static func isStale(_ session: BackendSession, _ investment: PricesArea.Investment) throws -> Bool {
        guard let current = try current(session, investment) else { return false }
        guard let known = try stored(session)[String(investment.id)] else { return mayBeAsQuoted(investment) }
        return known != .string(current)
    }

    /// Remembers `basis`, the one from before the closes were asked for: a split booked meanwhile
    /// makes them stale again.
    static func record(_ session: BackendSession, _ investment: PricesArea.Investment, _ basis: String?) throws {
        guard let basis else { return }
        var all = try stored(session)
        guard all[String(investment.id)] != .string(basis) else { return }
        all[String(investment.id)] = .string(basis)
        try WarmupAdapters.upsertSetting(session, settingKey, .object(all))
    }

    /// Whether closes without a record can be wrong. Yahoo's can: in pence, in another currency,
    /// restated for a split or on the day before. Binance and Kinesis closes are wrong only in
    /// another currency or coin than the holding's, except those of a Kinesis euro pair, which were
    /// always converted. The user's own address answers in the holding's currency.
    private static func mayBeAsQuoted(_ investment: PricesArea.Investment) -> Bool {
        func differs(_ unit: String?) -> Bool {
            QuoteCurrency.unit(unit, for: investment).code != QuoteCurrency.own(investment)
        }
        switch investment.providerOrManual {
        case "yahoo": return true  // lint:allow string-literal-compare the recorded provider name, from the investment column
        case "binance":  // lint:allow string-literal-compare the recorded provider name, from the investment column
            return isCoinPair(investment)
                || differs(PriceProviders.binanceQuoteCurrency(PricesArea.binancePair(investment)))
        case "kinesis":  // lint:allow string-literal-compare the recorded provider name, from the investment column
            let config = PriceProviders.kinesis(investment.settings)
            return !config.needsUsdToEur && differs(PriceProviders.kinesisUnit(config.symbol))
        default: return false  // lint:allow switch-default a custom address is not converted
        }
    }
}

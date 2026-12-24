/// The stored exchange rates by currency and day, as one session has read them: each currency is
/// read once and kept until a row of `exchange_rates` changes.
final class HistoricalRates {
    typealias DayRates = [(day: String, rate: Double)]

    private var writes = -1
    /// A currency without a stored rate holds an empty list, so it is not looked up again.
    private var byCurrency: [String: DayRates] = [:]

    /// The rates of `currencies` (stored codes, without EUR) in day order; a currency without any
    /// is left out.
    func index(_ session: BackendSession, currencies: Set<String>) throws -> [String: DayRates] {
        let now = session.connection.writes(to: "exchange_rates")
        if now != writes { byCurrency = [:] }
        let missing = currencies.filter { byCurrency[$0] == nil }
        let read = missing.isEmpty ? [:] : try Self.read(session, missing.sorted())
        // An open transaction may still be rolled back, which does not move the count.
        guard session.connection.isAutocommit || missing.isEmpty else {
            return read.merging(byCurrency.filter { currencies.contains($0.key) && !$0.value.isEmpty }) { new, _ in new }
        }
        writes = now
        for currency in missing { byCurrency[currency] = read[currency] ?? [] }
        return byCurrency.filter { currencies.contains($0.key) && !$0.value.isEmpty }
    }

    private static func read(_ session: BackendSession, _ currencies: [String]) throws -> [String: DayRates] {
        let codes = WireValue.array(currencies.map { .string($0) }).jsonText
        let rows = try session.rows(
            """
            SELECT currency_code, CAST(rate_date AS TEXT) AS rate_date, rate_to_eur FROM exchange_rates \
            WHERE currency_code IN (SELECT value FROM json_each(?)) ORDER BY currency_code ASC, rate_date ASC
            """,
            [.text(codes)])
        var index: [String: DayRates] = [:]
        for row in rows {
            guard let currency = try row.optionalText("currency_code")?.uppercased(),
                let day = try row.optionalText("rate_date"),
                !day.isEmpty, let text = try row.optionalText("rate_to_eur")
            else { continue }
            let rate = NumberText.fromString(text)
            guard rate.isFinite else { continue }
            index[currency, default: []].append((day, rate))
        }
        return index
    }
}

/// One currency's rate on days asked in order: the rate on or before the day, as
/// `PricesArea.findRate` answers it, without a search per day.
struct RateWalk {
    private let rates: HistoricalRates.DayRates
    /// The rate of a day before the first stored one.
    private let latest: Double?
    private var next = 0

    init(_ rates: HistoricalRates.DayRates, latest: Double?) {
        self.rates = rates
        self.latest = latest
    }

    mutating func rate(on day: String) -> Double? {
        while next < rates.count, rates[next].day <= day { next += 1 }
        return next > 0 ? rates[next - 1].rate : latest
    }
}

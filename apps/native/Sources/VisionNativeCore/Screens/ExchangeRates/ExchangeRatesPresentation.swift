public import Foundation

/// Everything `ExchangeRatesPage` renders from a loaded result, as text.
public struct ExchangeRatesPresentation: Equatable, Sendable {
    public struct SummaryCard: Equatable, Sendable, Identifiable {
        public let id: String
        public let symbol: String
        public let title: String
        public let value: String
        public let subtext: String
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public let currency: CurrencyCode
        /// `1 CUR = x EUR`, six fraction digits.
        public let rate: String
        /// `1 EUR = x CUR`, four fraction digits.
        public let inverse: String
        /// `100 CUR` in euros, with the money decimal places.
        public let hundredInEuro: String
        /// The day of the rate, when it is older than the newest one the page names (A18-8).
        public let olderRateDate: String?

        public var id: String { currency.rawValue }
    }

    public struct Table: Equatable, Sendable {
        public let title: String
        public let description: String
        public let rows: [Row]
    }

    public enum Content: Equatable, Sendable {
        /// The live tab without stored rates: the empty state with a Refresh button.
        case empty(title: String, message: String)
        case table(Table)
    }

    public let cards: [SummaryCard]
    public let content: Content
    public let columns: [String]

    public init(
        data: OpenAPI.ExchangeRates, settings: NativeAppSettings, strings: any Localizing,
        timeZone: TimeZone = .current
    ) {
        let locale = settings.numberFormat.locale
        let live = data.rates
        // The newest of all: the first currency may come from a source that failed (A18-8).
        let rateDate = live.map(\.rateDate).max()
        let fetchedAt = data.lastFetchedAt ?? live.map(\.fetchedAt).max()
        let formattedRateDate = rateDate.map { VisionFormat.appDate($0, format: settings.dateFormat) } ?? "—"
        let formattedFetchedAt = fetchedAt.map {
            VisionFormat.appDateTime($0, format: settings.dateFormat, locale: locale, timeZone: timeZone)
        }

        cards = [
            SummaryCard(
                id: "stored", symbol: "cylinder.split.1x2", title: strings.t(.exchangeRatesStoredRates),
                value: VisionFormat.integer(data.totalRates, locale: locale),
                subtext: strings.t(.exchangeRatesStoredRatesDesc)),
            SummaryCard(
                id: "latest", symbol: "arrow.clockwise", title: strings.t(.exchangeRatesLatestFetch),
                value: formattedRateDate,
                subtext: formattedFetchedAt.map { strings.t(.exchangeRatesFetchedAt, ["date": $0]) }
                    ?? strings.t(.exchangeRatesNoDataFetched)),
        ]
        columns = [
            strings.t(.exchangeRatesColCurrency), strings.t(.exchangeRatesColUnitToEur),
            strings.t(.exchangeRatesColEurToUnit), strings.t(.exchangeRatesColHundredInEur),
        ]

        func row(_ item: OpenAPI.ExchangeRate) -> Row {
            let rate = item.rateToEur
            return Row(
                currency: item.currency,
                rate: VisionFormat.decimal(rate, fractionDigits: 6, locale: locale),
                inverse: VisionFormat.inverse(rate, fractionDigits: 4, locale: locale),
                hundredInEuro: BalancePrivacy.revealed {
                    VisionFormat.currency(
                        100 * rate, code: LedgerCurrency.eur, locale: locale,
                        fractionDigits: settings.showDecimalPlaces)
                },
                olderRateDate: item.rateDate == rateDate
                    ? nil : VisionFormat.appDate(item.rateDate, format: settings.dateFormat))
        }

        if live.isEmpty {
            content = .empty(title: strings.t(.exchangeRatesLatestEcbRates), message: strings.t(.exchangeRatesNoRates))
        } else {
            content = .table(
                Table(
                    title: strings.t(.exchangeRatesLatestEcbRates),
                    description: strings.t(
                        "exchangeRates.latestEcbDesc",
                        ["count": String(live.count), "date": formattedRateDate, "fetchedAt": formattedFetchedAt ?? ""]),
                    rows: live.map(row)))
        }
    }
}

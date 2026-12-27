public import Foundation

public struct ResearchMeta: Equatable, Sendable {
    public let raw: JSONValue?
    public let provider: String?
    public let source: String
    public let requestId: String?  // lint:allow raw-id client-generated correlation token for an in-flight request, not a stored entity
    public init(raw: JSONValue? = nil) {
        self.raw = raw
        provider = raw?["provider"]?.stringValue
        source = raw?["source"]?.stringValue ?? Self.unavailable
        requestId = raw?["requestId"]?.stringValue
    }
    private static let unavailable = "unavailable"
    private static let cache = "cache"
    /// No provider answered.
    public var isUnavailable: Bool { source == Self.unavailable }
    /// The answer was stored before; the provider was not asked now.
    public var isCached: Bool { source == Self.cache }
}
public struct ResearchSnapshot<Value: Sendable>: Sendable {
    public let data: Value
    public let meta: ResearchMeta
    public init(data: Value, meta: ResearchMeta = .init()) {
        self.data = data
        self.meta = meta
    }
}
extension ResearchSnapshot: Equatable where Value: Equatable {}

public struct ResearchRangeOption: Equatable, Sendable, Identifiable {
    public let label: String
    public let range: String
    public let interval: String
    public var id: String { range }
    public init(label: String, range: String, interval: String) {
        self.label = label
        self.range = range
        self.interval = interval
    }
    public static let research: [Self] = [
        .init(label: "1M", range: "1mo", interval: "1d"), .init(label: "3M", range: "3mo", interval: "1d"),
        .init(label: "6M", range: "6mo", interval: "1d"), .init(label: "1Y", range: "1y", interval: "1wk"),
        .init(label: "5Y", range: "5y", interval: "1mo"),
    ]
    public static let lookup: [Self] =
        [.init(label: "1D", range: "1d", interval: "5m"), .init(label: "5D", range: "5d", interval: "15m")] + research
        + [.init(label: "MAX", range: "max", interval: "1mo")]
}

public struct ResearchSearchItem: Codable, Equatable, Sendable, Identifiable {
    public let raw: TaxValue
    public let symbol: String?
    public let name: String?
    public let type: String?
    public let exchange: String?
    public var id: String { (symbol ?? "") + "|" + (exchange ?? "") + "|" + (name ?? "") }

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        symbol = try ResearchDecode.optionalString(raw["symbol"])
        name = try ResearchDecode.optionalString(raw["name"])
        type = try ResearchDecode.optionalString(raw["type"])
        exchange = try ResearchDecode.optionalString(raw["exchange"])
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }
}

public struct ResearchSearchData: Codable, Equatable, Sendable {
    public let raw: TaxValue
    public let items: [ResearchSearchItem]

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        items = try ResearchDecode.required(raw["items"], [ResearchSearchItem].self)
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }
}

/// Provider regular-price time and the session reported when the quote was retrieved.
/// A closing price may predate the reported session. Neither value is a refresh timer.
public struct ResearchMarketObservation: Equatable, Sendable {
    public enum Session: String, Sendable {
        case regular = "REGULAR"
        case pre = "PRE"
        case post = "POST"
        case closed = "CLOSED"
    }
    public let time: Date
    public let session: Session?
    public let from: Date?
    public let prices: [Decimal]

    init?(raw: TaxValue?, price: Decimal?) {
        guard let raw, let price, let seconds = raw["time"]?.decimalValue,
            seconds >= 946_684_800, seconds < 4_102_444_800
        else { return nil }
        time = Date(timeIntervalSince1970: NSDecimalNumber(decimal: seconds).doubleValue)
        session = raw["state"]?.stringValue.flatMap(Session.init(rawValue:))
        if let start = raw["from"]?.decimalValue, start < seconds, seconds - start <= 86_400,
            let points = raw["prices"]?.arrayValue, (3...24).contains(points.count),
            points.allSatisfy({ $0.decimalValue != nil }), points.last?.decimalValue == price
        {
            from = Date(timeIntervalSince1970: NSDecimalNumber(decimal: start).doubleValue)
            prices = points.compactMap(\.decimalValue)
        } else {
            from = nil
            prices = []
        }
    }
}

public struct ResearchQuote: Codable, Equatable, Sendable, Identifiable {
    public let raw: TaxValue
    public let symbol: String
    public let currency: String
    public let name: String?
    public let exchange: String?
    public let type: String?
    public let price: Decimal?
    public let change: Decimal?
    public let changePercent: Decimal?
    public let open: Decimal?
    public let dayHigh: Decimal?
    public let dayLow: Decimal?
    public let prevClose: Decimal?
    public let volume: Decimal?
    public let avgVolume: Decimal?
    public let high52w: Decimal?
    public let low52w: Decimal?
    public let marketCap: Decimal?
    public let pe: Decimal?
    public let forwardPE: Decimal?
    public let dividendYield: Decimal?
    public let eps: Decimal?
    public let beta: Decimal?
    public let priceToBook: Decimal?
    public var observation: ResearchMarketObservation? {
        ResearchMarketObservation(raw: raw["marketObservation"], price: price)
    }
    public var id: String { symbol }

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        symbol = try ResearchDecode.string(raw["symbol"])
        currency = try ResearchDecode.string(raw["currency"])
        name = try ResearchDecode.optionalString(raw["name"])
        exchange = try ResearchDecode.optionalString(raw["exchange"])
        type = try ResearchDecode.optionalString(raw["type"])
        price = try ResearchDecode.optionalDecimal(raw["price"])
        change = try ResearchDecode.optionalDecimal(raw["change"])
        changePercent = try ResearchDecode.optionalDecimal(raw["changePercent"])
        open = try ResearchDecode.optionalDecimal(raw["open"])
        dayHigh = try ResearchDecode.optionalDecimal(raw["dayHigh"])
        dayLow = try ResearchDecode.optionalDecimal(raw["dayLow"])
        prevClose = try ResearchDecode.optionalDecimal(raw["prevClose"])
        volume = try ResearchDecode.optionalDecimal(raw["volume"])
        avgVolume = try ResearchDecode.optionalDecimal(raw["avgVolume"])
        high52w = try ResearchDecode.optionalDecimal(raw["high52w"])
        low52w = try ResearchDecode.optionalDecimal(raw["low52w"])
        marketCap = try ResearchDecode.optionalDecimal(raw["marketCap"])
        pe = try ResearchDecode.optionalDecimal(raw["pe"])
        forwardPE = try ResearchDecode.optionalDecimal(raw["forwardPE"])
        dividendYield = try ResearchDecode.optionalDecimal(raw["dividendYield"])
        eps = try ResearchDecode.optionalDecimal(raw["eps"])
        beta = try ResearchDecode.optionalDecimal(raw["beta"])
        priceToBook = try ResearchDecode.optionalDecimal(raw["priceToBook"])
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }
}

public struct ResearchChartPoint: Codable, Equatable, Sendable {
    public let raw: TaxValue
    public let time: Decimal
    public let close: Decimal?
    public let high: Decimal?
    public let low: Decimal?
    public let volume: Decimal?

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        time = try ResearchDecode.decimal(raw["time"])
        close = try ResearchDecode.optionalDecimal(raw["close"])
        high = try ResearchDecode.optionalDecimal(raw["high"])
        low = try ResearchDecode.optionalDecimal(raw["low"])
        volume = try ResearchDecode.optionalDecimal(raw["volume"])
    }
    private init(_ point: Self, prices convert: (Decimal) -> Decimal?) {
        raw = point.raw
        time = point.time
        close = point.close.flatMap(convert)
        high = point.high.flatMap(convert)
        low = point.low.flatMap(convert)
        volume = point.volume
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }

    /// The bar with its prices in another unit. `raw` keeps the provider's own answer.
    func converted(_ convert: (Decimal) -> Decimal?) -> Self { Self(self, prices: convert) }
}

public struct ResearchChartData: Codable, Equatable, Sendable {
    public let raw: TaxValue
    public let symbol: String?
    public let currency: String?
    public let points: [ResearchChartPoint]

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        symbol = try ResearchDecode.optionalString(raw["symbol"])
        currency = try ResearchDecode.optionalString(raw["currency"])
        points = try ResearchDecode.required(raw["points"] ?? raw["items"], [ResearchChartPoint].self)
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }

    /// The month of the last value. An economic series can have stopped long ago, and its range counts
    /// back from that value. A period starts at midnight UTC.
    public func lastMonth(format: AppDateFormat) -> String? {
        guard let time = points.last(where: { $0.close != nil })?.time else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let date = Date(timeIntervalSince1970: NSDecimalNumber(decimal: time / 1000).doubleValue)
        let parts = calendar.dateComponents([.year, .month], from: date)
        guard let year = parts.year, let month = parts.month else { return nil }
        return VisionFormat.monthYear(year: year, month: month, format: format)
    }
}

public struct ResearchNewsArticle: Codable, Equatable, Sendable, Identifiable {
    public let raw: TaxValue
    public let title: String?
    public let link: String?
    public let publisher: String?
    public let thumbnail: String?
    public let publishedAt: Decimal?
    public let relatedSymbols: [String]
    public var id: String { link ?? ((title ?? "") + "|" + (publisher ?? "")) }

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        title = try ResearchDecode.optionalString(raw["title"])
        link = try ResearchDecode.optionalString(raw["link"])
        publisher = try ResearchDecode.optionalString(raw["publisher"])
        thumbnail = try ResearchDecode.optionalString(raw["thumbnail"])
        publishedAt = try ResearchDecode.optionalDecimal(raw["publishedAt"])
        relatedSymbols = try ResearchDecode.required(raw["relatedSymbols"], [String].self)
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }
}

public struct ResearchNewsData: Codable, Equatable, Sendable {
    public let raw: TaxValue
    public let articles: [ResearchNewsArticle]

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        articles = try ResearchDecode.required(raw["articles"], [ResearchNewsArticle].self)
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }
}

/// How much a finding of the scorecard matters.
public enum ResearchSeverity: String, Sendable { case ok, caution, warn, risk }
/// The scorecard's grade, best first.
public enum ResearchGrade: String, Sendable { case strong, healthy, mixed, weak, poor }

public struct ResearchScorecardFlag: Codable, Equatable, Sendable, Identifiable {
    public let raw: TaxValue
    public let metric: String
    public let category: String
    public let better: String
    public let value: Decimal
    public let severity: String
    public let code: String
    public let reasonKey: String
    public let reason: String
    public let benchmark: String
    public var id: String { code + "|" + reasonKey + "|" + metric }
    /// The reason in the language of `strings`; the backend's own text for a reason without one.
    public func reasonText(_ strings: any Localizing) -> String {
        let key = "research.scorecard.reason." + reasonKey
        let text = strings.t(key)
        return text == key ? reason : text
    }

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        metric = try ResearchDecode.string(raw["metric"])
        category = try ResearchDecode.string(raw["category"])
        better = try ResearchDecode.string(raw["better"])
        value = try ResearchDecode.decimal(raw["value"])
        severity = try ResearchDecode.string(raw["severity"])
        code = try ResearchDecode.string(raw["code"])
        reasonKey = try ResearchDecode.string(raw["reasonKey"])
        reason = try ResearchDecode.string(raw["reason"])
        benchmark = try ResearchDecode.string(raw["benchmark"])
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }
}

public struct ResearchScorecard: Codable, Equatable, Sendable {
    public let raw: TaxValue
    public let score: Decimal?
    public let grade: String
    public let evaluated: Int
    public let counts: [String: Int]
    public let flags: [ResearchScorecardFlag]

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        score = try ResearchDecode.optionalDecimal(raw["score"])
        grade = try ResearchDecode.string(raw["grade"])
        evaluated = try ResearchDecode.count(raw["evaluated"])
        counts = try ResearchDecode.required(raw["counts"], [String: Int].self)
        flags = try ResearchDecode.required(raw["flags"], [ResearchScorecardFlag].self)
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }
}

public struct ResearchScorecardData: Codable, Equatable, Sendable {
    public let raw: TaxValue
    public let symbol: String
    public let fundamentals: TaxValue
    public let scorecard: ResearchScorecard

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        symbol = try ResearchDecode.string(raw["symbol"])
        fundamentals = try ResearchDecode.object(raw["fundamentals"])
        scorecard = try ResearchDecode.required(raw["scorecard"], ResearchScorecard.self)
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }

    /// The company totals, which a provider gives in the currency of the company's accounts.
    private static let accountTotals: Set<String> = ["freeCashFlow", "revenue"]

    /// The currency a money metric is in. `currency` is the unit of the share price, and only the
    /// price itself is ever in pence: earnings per share are in the whole unit (0.92 pounds for a
    /// share quoted in `GBp`), company totals in `financialCurrency`.
    public func currency(of metric: String) -> String? {
        let trading = fundamentals["currency"]?.stringValue.map { ResearchMoney.code($0)?.rawValue ?? $0 }
        guard Self.accountTotals.contains(metric) else { return trading }
        return fundamentals["financialCurrency"]?.stringValue ?? trading
    }
}

public struct ResearchAnalystConsensus: Codable, Equatable, Sendable {
    public let raw: TaxValue
    public let strongBuy: Decimal
    public let buy: Decimal
    public let hold: Decimal
    public let sell: Decimal
    public let strongSell: Decimal

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        strongBuy = try ResearchDecode.decimal(raw["strongBuy"])
        buy = try ResearchDecode.decimal(raw["buy"])
        hold = try ResearchDecode.decimal(raw["hold"])
        sell = try ResearchDecode.decimal(raw["sell"])
        strongSell = try ResearchDecode.decimal(raw["strongSell"])
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }
}

public struct ResearchAnalystAction: Codable, Equatable, Sendable {
    public let raw: TaxValue
    public let date: TaxValue?
    public let firm: String?
    public let toGrade: String?
    public let fromGrade: String?
    public let action: String?

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        date = raw["date"] == .null ? nil : raw["date"]
        firm = try ResearchDecode.optionalString(raw["firm"])
        toGrade = try ResearchDecode.optionalString(raw["toGrade"])
        fromGrade = try ResearchDecode.optionalString(raw["fromGrade"])
        action = try ResearchDecode.optionalString(raw["action"])
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }
}

public struct ResearchAnalystData: Codable, Equatable, Sendable {
    public let raw: TaxValue
    public let symbol: String
    public let consensus: ResearchAnalystConsensus?
    public let targetMean: Decimal?
    public let targetHigh: Decimal?
    public let targetLow: Decimal?
    public let numberOfAnalysts: Decimal?
    public let recentActions: [ResearchAnalystAction]

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        symbol = try ResearchDecode.string(raw["symbol"])
        consensus = try ResearchDecode.optional(raw["consensus"], ResearchAnalystConsensus.self)
        targetMean = try ResearchDecode.optionalDecimal(raw["targetMean"])
        targetHigh = try ResearchDecode.optionalDecimal(raw["targetHigh"])
        targetLow = try ResearchDecode.optionalDecimal(raw["targetLow"])
        numberOfAnalysts = try ResearchDecode.optionalDecimal(raw["numberOfAnalysts"])
        recentActions = try ResearchDecode.required(raw["recentActions"], [ResearchAnalystAction].self)
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }
}

public struct ResearchWatchlistItem: Decodable, Equatable, Sendable, Identifiable {
    public let id: WatchlistItemID
    public let name: String
    public let symbol: String?
    public let assetClass: String
    public let targetPrice: Decimal
    public let addedPrice: Decimal?
    public let currency: CurrencyCode
    public let notes: String?
    public let priceProviderId: String?  // lint:allow raw-id provider symbol, not a Vision entity (UNTYPED_IDS)
    public let createdAt: String
    public let updatedAt: String

    public init(
        id: WatchlistItemID, name: String, symbol: String? = nil, assetClass: String, targetPrice: Decimal,
        addedPrice: Decimal? = nil, currency: CurrencyCode, notes: String? = nil, priceProviderId: String? = nil,  // lint:allow raw-id provider symbol, not a Vision entity (UNTYPED_IDS)
        createdAt: String, updatedAt: String
    ) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.assetClass = assetClass
        self.targetPrice = targetPrice
        self.addedPrice = addedPrice
        self.currency = currency
        self.notes = notes
        self.priceProviderId = priceProviderId
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        id = WatchlistItemID(try ResearchDecode.count(raw["id"]))
        name = try ResearchDecode.string(raw["name"])
        symbol = try ResearchDecode.optionalString(raw["symbol"])
        assetClass = try ResearchDecode.string(raw["asset_class"])
        targetPrice = try ResearchDecode.decimal(raw["target_price"])
        addedPrice = try ResearchDecode.optionalDecimal(raw["added_price"])
        guard let code = CurrencyCode(rawValue: try ResearchDecode.string(raw["currency"])) else {
            throw ResearchDecode.failure("Invalid watchlist currency")
        }
        currency = code
        notes = try ResearchDecode.optionalString(raw["notes"])
        priceProviderId = try ResearchDecode.optionalString(raw["price_provider_id"])
        createdAt = try ResearchDecode.string(raw["created_at"])
        updatedAt = try ResearchDecode.string(raw["updated_at"])
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
}

public struct ResearchWatchlistPage: Decodable, Equatable, Sendable {
    public let items: [ResearchWatchlistItem]
    public let total: Int
    public let limit: Int
    public let offset: Int

    public init(items: [ResearchWatchlistItem], total: Int, limit: Int, offset: Int) {
        self.items = items
        self.total = total
        self.limit = limit
        self.offset = offset
    }

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        items = try ResearchDecode.required(raw["items"], [ResearchWatchlistItem].self)
        total = try ResearchDecode.count(raw["total"])
        limit = try ResearchDecode.count(raw["limit"])
        offset = try ResearchDecode.count(raw["offset"])
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
}

public struct ResearchPriceHistoryPoint: Decodable, Equatable, Sendable {
    public let timestampMs: Decimal
    public let price: Decimal

    public init(timestampMs: Decimal, price: Decimal) {
        self.timestampMs = timestampMs
        self.price = price
    }

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        timestampMs = try ResearchDecode.decimal(raw["timestampMs"])
        price = try ResearchDecode.decimal(raw["price"])
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
}

public struct ResearchPriceHistoryData: Decodable, Equatable, Sendable {
    public let investmentId: InvestmentID
    public let provider: String
    public let points: [ResearchPriceHistoryPoint]

    public init(investmentId: InvestmentID, provider: String, points: [ResearchPriceHistoryPoint]) {
        self.investmentId = investmentId
        self.provider = provider
        self.points = points
    }

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        investmentId = InvestmentID(try ResearchDecode.count(raw["investment_id"]))
        provider = try ResearchDecode.string(raw["provider"])
        points = try ResearchDecode.required(raw["points"], [ResearchPriceHistoryPoint].self)
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
}

public struct ResearchMapping: Decodable, Equatable, Sendable, Identifiable {
    public let id: InstrumentProviderMappingID
    public let instrumentKey: String
    public let keyType: String
    public let provider: String
    public let providerSymbol: String?
    public let resolvedName: String?
    public let exchange: String?
    public let currency: String?
    public let verifiedAt: String?
    public let status: String
    public let createdAt: String
    public let updatedAt: String

    public init(
        id: InstrumentProviderMappingID, instrumentKey: String, keyType: String, provider: String,
        providerSymbol: String? = nil, resolvedName: String? = nil, exchange: String? = nil,
        currency: String? = nil, verifiedAt: String? = nil, status: String, createdAt: String, updatedAt: String
    ) {
        self.id = id
        self.instrumentKey = instrumentKey
        self.keyType = keyType
        self.provider = provider
        self.providerSymbol = providerSymbol
        self.resolvedName = resolvedName
        self.exchange = exchange
        self.currency = currency
        self.verifiedAt = verifiedAt
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        id = InstrumentProviderMappingID(try ResearchDecode.count(raw["id"]))
        instrumentKey = try ResearchDecode.string(raw["instrument_key"])
        keyType = try ResearchDecode.string(raw["key_type"])
        provider = try ResearchDecode.string(raw["provider"])
        providerSymbol = try ResearchDecode.optionalString(raw["provider_symbol"])
        resolvedName = try ResearchDecode.optionalString(raw["resolved_name"])
        exchange = try ResearchDecode.optionalString(raw["exchange"])
        currency = try ResearchDecode.optionalString(raw["currency"])
        verifiedAt = try ResearchDecode.optionalString(raw["verified_at"])
        status = try ResearchDecode.string(raw["status"])
        createdAt = try ResearchDecode.string(raw["created_at"])
        updatedAt = try ResearchDecode.string(raw["updated_at"])
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
}

public struct ResearchMappingProposal: Codable, Equatable, Sendable {
    public let raw: TaxValue
    public let provider: String
    public let status: String
    public let providerSymbol: String?
    public let resolvedName: String?
    public let exchange: String?
    public let currency: String?
    public let reason: String?
    public let error: String?
    public let fromHolding: Bool?
    public let fromStore: Bool?
    public let candidates: [ResearchSearchItem]?
    public var isConfirmable: Bool {
        !(providerSymbol ?? "").isEmpty && fromHolding != true && ["auto", "confirmed"].contains(status)
    }

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        provider = try ResearchDecode.string(raw["provider"])
        status = try ResearchDecode.string(raw["status"])
        providerSymbol = try ResearchDecode.optionalString(raw["providerSymbol"])
        resolvedName = try ResearchDecode.optionalString(raw["resolvedName"])
        exchange = try ResearchDecode.optionalString(raw["exchange"])
        currency = try ResearchDecode.optionalString(raw["currency"])
        reason = try ResearchDecode.optionalString(raw["reason"])
        error = try ResearchDecode.optionalString(raw["error"])
        fromHolding = try ResearchDecode.optionalBool(raw["fromHolding"])
        fromStore = try ResearchDecode.optionalBool(raw["fromStore"])
        candidates = try ResearchDecode.optional(raw["candidates"], [ResearchSearchItem].self)
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }
}

public struct ResearchMappingsData: Decodable, Equatable, Sendable {
    public let items: [ResearchMapping]
    public let total: Int

    public init(items: [ResearchMapping], total: Int) {
        self.items = items
        self.total = total
    }

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        items = try ResearchDecode.required(raw["items"], [ResearchMapping].self)
        total = try ResearchDecode.count(raw["total"])
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
}

public struct ResearchMappingResolveData: Codable, Equatable, Sendable {
    public let raw: TaxValue
    public let instrumentKey: String
    public let keyType: String
    public let proposals: [ResearchMappingProposal]
    public let existing: [ResearchMapping]

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        instrumentKey = try ResearchDecode.string(raw["instrument_key"])
        keyType = try ResearchDecode.string(raw["key_type"])
        proposals = try ResearchDecode.required(raw["proposals"], [ResearchMappingProposal].self)
        existing = try ResearchDecode.required(raw["existing"], [ResearchMapping].self)
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }
}

public struct ResearchMappingAuditData: Codable, Equatable, Sendable {
    public let raw: TaxValue
    /// Whether at least two providers gave a price and the prices agree.
    public let ok: Bool
    public let quotes: [TaxValue]
    public let discrepancies: [TaxValue]
    /// The quotes without a price: the provider failed, or its quota is used up.
    public var unanswered: [TaxValue] { quotes.filter { $0["price"]?.decimalValue == nil } }

    public init(raw: TaxValue) throws {
        try ResearchDecode.requireObject(raw)
        self.raw = raw
        ok = try ResearchDecode.bool(raw["ok"])
        quotes = try ResearchDecode.required(raw["quotes"], [TaxValue].self)
        discrepancies = try ResearchDecode.required(raw["discrepancies"], [TaxValue].self)
    }
    public init(from decoder: any Decoder) throws { try self.init(raw: TaxValue(from: decoder)) }
    public func encode(to encoder: any Encoder) throws { try raw.encode(to: encoder) }
}

public enum ResearchDecode: Sendable {
    public static func failure(_ message: String) -> DomainError {
        .defect(message)
    }
    static func requireObject(_ value: TaxValue) throws {
        guard value.objectValue != nil else { throw failure("Expected research object") }
    }
    static func object(_ value: TaxValue?) throws -> TaxValue {
        guard let value, value.objectValue != nil else { throw failure("Expected research object") }
        return value
    }
    public static func string(_ value: TaxValue?) throws -> String {
        guard let value = value?.stringValue else { throw failure("Expected research string") }
        return value
    }
    static func optionalString(_ value: TaxValue?) throws -> String? {
        guard let value, value != .null else { return nil }
        return try string(value)
    }
    static func decimal(_ value: TaxValue?) throws -> Decimal {
        guard let value = value?.decimalValue, !value.isNaN else { throw failure("Expected research decimal") }
        return value
    }
    static func optionalDecimal(_ value: TaxValue?) throws -> Decimal? {
        guard let value, value != .null else { return nil }
        return try decimal(value)
    }
    public static func count(_ value: TaxValue?) throws -> Int {
        let number = try decimal(value)
        guard number >= 0, number <= 9_007_199_254_740_991 else { throw failure("Invalid research count") }
        let count = NSDecimalNumber(decimal: number).intValue
        guard Decimal(count) == number else { throw failure("Invalid research count") }
        return count
    }
    static func bool(_ value: TaxValue?) throws -> Bool {
        guard let value = value?.boolValue else { throw failure("Expected research boolean") }
        return value
    }
    static func optionalBool(_ value: TaxValue?) throws -> Bool? {
        guard let value, value != .null else { return nil }
        return try bool(value)
    }
    public static func required<T: Decodable>(_ value: TaxValue?, _ type: T.Type) throws -> T {
        guard let value else { throw failure("Missing research data") }
        return try value.decode(type)
    }
    static func optional<T: Decodable>(_ value: TaxValue?, _ type: T.Type) throws -> T? {
        guard let value, value != .null else { return nil }
        return try value.decode(type)
    }
}

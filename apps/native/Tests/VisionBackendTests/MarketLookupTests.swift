import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The market quote shaping the corpus cannot reach: the crumb chase a stub without cookies
/// fails keeps every quote step on the degraded empty batch, so `buildQuote`'s core and
/// summary merge (the precedence order, the consensus buckets, the ten analyst actions with
/// their coerced dates) and the news publish-time coercion are pinned here instead, against
/// the parsed payloads the Yahoo client hands the service.
@Suite struct MarketLookupTests {
    /// A `WireObject` from a JSON text, as `WireValue.parse` reads the client's answers.
    static func object(_ text: String) -> WireObject? {
        WireValue.parse(Data(text.utf8))?.objectValue
    }

    /// The expected reply as a `JSONValue`.
    static func expected(_ text: String) throws -> JSONValue {
        normalized(try JSONValue.parse(Data(text.utf8)))
    }

    /// The reply object without the `undefined` keys `JSON.stringify` drops, compared as
    /// JSON values.
    static func json(_ fields: [String: JSONValue]?) throws -> JSONValue? {
        fields.map { normalized(JSONValue.object($0)) }
    }

    /// One number form for both sides: a whole double compares as the integer the
    /// envelope writes, so `52300000` equals `52300000.0`.
    static func normalized(_ value: JSONValue) -> JSONValue {
        switch value {
        case .double(let number):
            if number.rounded(.towardZero) == number, abs(number) < 9.0e15 { return .int(Int(number)) }
            return value
        case .array(let items): return .array(items.map(normalized))
        case .object(let fields): return .object(fields.mapValues(normalized))
        default: return value
        }
    }

    /// `mapQuoteCore`: every price field of a full quote answer, with the dropped keys.
    @Test func observationsRequireOrderedDistinctSamplesWithinOneCurrency() throws {
        var history = MarketQuoteHistory()
        let start = 1_800_000_000.0
        func quote(_ offset: Double, _ currency: String = "EUR") -> WireObject {
            WireObject([("symbol", .string("SYN")), ("currency", .string(currency)),
                ("regularMarketTime", .number(start + offset)), ("regularMarketPrice", .number(10 + offset))])
        }
        let now = (start + 100) * 1000
        #expect(history.record(quote(101), nowMs: now) == nil)
        for value in [quote(0), quote(1), quote(1), quote(2, "USD"), quote(0)] {
            #expect(history.record(value, nowMs: now)?["prices"] == nil)
        }
        let result = history.record(quote(2), nowMs: now)
        #expect(result?["prices"]?.arrayValue?.compactMap(\.numberCoercion) == [10, 11, 12])
    }

    @Test func quoteCore() throws {
        let quote = try #require(Self.object(
            #"""
            {
              "symbol": "AAPL",
              "shortName": "Apple Inc.",
              "regularMarketPrice": 189.5,
              "regularMarketChange": 1.25,
              "regularMarketChangePercent": 0.66,
              "currency": "USD",
              "fullExchangeName": "NasdaqGS",
              "quoteType": "EQUITY",
              "regularMarketOpen": 188.25,
              "regularMarketDayHigh": 190.1,
              "regularMarketDayLow": 187.9,
              "regularMarketPreviousClose": 188.25,
              "regularMarketVolume": 52300000,
              "averageDailyVolume3Month": 55000000,
              "fiftyTwoWeekHigh": 199.62,
              "fiftyTwoWeekLow": 164.08
            }
            """#))
        let core = MarketLookupService.quoteCore(quote)
        #expect(try Self.json(core) == Self.expected(
            #"""
            {"symbol":"AAPL","name":"Apple Inc.","price":189.5,"change":1.25,
             "changePercent":0.66,"currency":"USD","exchange":"NasdaqGS","type":"EQUITY",
             "open":188.25,"dayHigh":190.1,"dayLow":187.9,"prevClose":188.25,
             "volume":52300000,"avgVolume":55000000,"high52w":199.62,"low52w":164.08}
            """#))
    }

    /// `mapQuoteCore`'s fallbacks: the long name, the default currency and exchange, the
    /// dropped absent fields.
    @Test func quoteCoreFallbacks() throws {
        let quote = try #require(Self.object(
            #"""
            {"symbol": "BRK.B", "longName": "Berkshire Hathaway", "exchange": "NYQ"}
            """#))
        let core = MarketLookupService.quoteCore(quote)
        #expect(try Self.json(core) == Self.expected(
            #"""
            {"symbol":"BRK.B","name":"Berkshire Hathaway","currency":"USD","exchange":"NYQ"}
            """#))
    }

    /// `buildQuote`'s summary merge: each field through the service's precedence order,
    /// the trend's `0m` bucket with its `?? 0` defaults, and the first ten actions with the
    /// grade dates as the reply serializes the coerced Dates (the client's milliseconds and
    /// a date-shaped string as ISO text, a kept null).
    @Test func fullQuoteMerge() throws {
        let quote = try #require(Self.object(
            #"""
            {"symbol": "AAPL", "shortName": "Apple Inc.", "regularMarketPrice": 189.5,
             "currency": "USD", "marketCap": 2900000000000, "beta": 1.21}
            """#))
        let summary = try #require(Self.object(
            #"""
            {"summaryDetail": {"marketCap": 3000000000000, "trailingPE": 30.1, "beta": 1.2,
                               "dividendYield": 0.44},
             "defaultKeyStatistics": {"priceToBook": 44.5, "trailingEps": 6.01},
             "price": {"epsTrailingTwelveMonths": 6.04, "marketCap": 3100000000000},
             "recommendationTrend": {"trend": [
               {"period": "-1m", "strongBuy": 9},
               {"period": "0m", "strongBuy": 3, "buy": 12, "hold": null},
               {"period": "-2m", "sell": 4}
             ]},
             "upgradeDowngradeHistory": {"history": [
               {"epochGradeDate": 1767225600000, "firm": "Morgan Stanley", "toGrade": "Overweight",
                "fromGrade": "Equal-weight", "action": "up", "currentPriceTarget": 220.5},
               {"epochGradeDate": "2025-11-01", "firm": "JP", "toGrade": "Neutral", "action": "down"},
               {"epochGradeDate": null, "firm": "UBS", "toGrade": "Buy", "fromGrade": "",
                "action": "init", "currentPriceTarget": 0}
             ]}}
            """#))
        let full = try #require(MarketLookupService.buildQuote(quote, summary: summary))
        #expect(try Self.json(full) == Self.expected(
            #"""
            {"symbol":"AAPL","name":"Apple Inc.","price":189.5,"currency":"USD",
             "marketCap":3000000000000,"pe":30.1,"dividendYield":0.44,
             "eps":6.04,"beta":1.2,"priceToBook":44.5,
             "analystConsensus":{"strongBuy":3,"buy":12,"hold":0,"sell":0,"strongSell":0},
             "recentAnalystActions":[
               {"date":"2026-01-01T00:00:00.000Z","firm":"Morgan Stanley","toGrade":"Overweight",
                "fromGrade":"Equal-weight","action":"up","priceTarget":220.5},
               {"date":"2025-11-01T00:00:00.000Z","firm":"JP","toGrade":"Neutral","fromGrade":null,
                "action":"down","priceTarget":null},
               {"date":null,"firm":"UBS","toGrade":"Buy","fromGrade":null,"action":"init",
                "priceTarget":0}]}
            """#))
    }

    /// A missing quote answer is the unavailable quote. Without a summary (`detail=basic`)
    /// the answer is `mapQuoteCore`, whose name falls back to the symbol; an empty summary
    /// (the full path's rejected one) adds the null consensus and no analyst actions.
    @Test func quoteAvailability() throws {
        #expect(MarketLookupService.buildQuote(nil, summary: nil) == nil)
        let quote = try #require(Self.object(#"{"symbol": "AAPL"}"#))
        let bare = try #require(MarketLookupService.buildQuote(quote, summary: nil))
        #expect(try Self.json(bare) == Self.expected(
            #"{"symbol":"AAPL","name":"AAPL","currency":"USD"}"#))
        let unsummarized = try #require(MarketLookupService.buildQuote(quote, summary: WireObject()))
        #expect(try Self.json(unsummarized) == Self.expected(
            #"{"symbol":"AAPL","name":"AAPL","currency":"USD","analystConsensus":null,"recentAnalystActions":[]}"#))
    }

    /// `publishedAt`: the coercion's milliseconds, the strings the coercion left alone, and
    /// the nulls of a null, empty or unparseable publish time.
    @Test func newsPublishedAt() {
        // The client has already coerced the publish time's seconds to milliseconds.
        #expect(MarketLookupService.publishedAt(.number(1_767_225_600_000)) == .double(1_767_225_600_000))
        #expect(MarketLookupService.publishedAt(.number(0)) == .double(0))
        #expect(MarketLookupService.publishedAt(.null) == .null)
        #expect(MarketLookupService.publishedAt(.string("")) == .null)
        #expect(MarketLookupService.publishedAt(nil) == .null)
        #expect(MarketLookupService.publishedAt(.string("not-a-date")) == .null)
        #expect(
            MarketLookupService.publishedAt(.string("2026-01-01"))
                == .double(1_767_225_600_000))
        #expect(
            MarketLookupService.publishedAt(.string("2026-01-01T10:30:00Z"))
                == .double(1_767_263_400_000))
        #expect(
            MarketLookupService.publishedAt(.string("2026-01-01T10:30:00.250Z"))
                == .double(1_767_263_400_250))
    }

    /// `nonZeroOr(parseInt(count, 10), 20)` capped at 50: the fallback, the zero, a bad
    /// text and the cap.
    @Test func newsCountCap() {
        #expect(MarketLookupService.newsCount(nil) == 20)
        #expect(MarketLookupService.newsCount("0") == 20)
        #expect(MarketLookupService.newsCount("abc") == 20)
        #expect(MarketLookupService.newsCount("3") == 3)
        #expect(MarketLookupService.newsCount("500") == 50)
    }

    /// `pickBestThumbnail`: the last resolution that normalizes, with the `//` and
    /// `http://` upgrades and the refused schemes.
    @Test func thumbnails() throws {
        let thumbnail = try #require(Self.object(
            #"""
            {"resolutions": [{"url": "https://img.yahoo.com/small.png"},
                             {"url": "http://img.yahoo.com/insecure.jpg"},
                             {"url": "//cdn.yahoo.com/two-slash.png"},
                             {"url": "ftp://refused"}]}
            """#))
        #expect(
            MarketLookupService.pickBestThumbnail(.object(thumbnail))
                == "https://cdn.yahoo.com/two-slash.png")
        #expect(MarketLookupService.pickBestThumbnail(.null) == nil)
        #expect(
            MarketLookupService.pickBestThumbnail(.object(try #require(Self.object(#"{"resolutions": []}"#))))
                == nil)
    }
}

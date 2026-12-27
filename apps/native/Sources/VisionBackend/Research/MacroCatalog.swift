import Foundation
import VisionNativeCore

/// `services/research/adapters/macroCatalog.ts` and `macroRange.ts` (ADR-082): the curated
/// macro series catalog that keeps the highest-value EU/Belgian indicators keylessly
/// discoverable, the per-provider seriesId shape guards, and the period/range helpers the
/// macro adapters share.
enum MacroCatalog {
    /// One curated catalog entry.
    struct Entry: Sendable {
        let provider: String
        let seriesId: String  // lint:allow raw-id the provider's own series identifier
        let title: String
        let region: String
        let units: String
        let frequency: String
        let keywords: [String]
    }

    /// The plain identifier character the shape guards share with `_`.
    static let underscore = Character("_")

    /// The three macro providers, as `MACRO_PROVIDERS` declares them.
    static let fred = "fred"
    static let eurostat = "eurostat"
    static let dbnomics = "dbnomics"

    /// `MACRO_PROVIDERS`, in their declared order.
    static let providers = [fred, eurostat, dbnomics]

    /// `SOURCE_LABEL`.
    static let sourceLabels = ["fred": "FRED", "eurostat": "Eurostat", "dbnomics": "DBnomics"]

    /// `MACRO_CATALOG`.
    static let catalog: [Entry] = [
        Entry(
            provider: "eurostat", seriesId: "prc_hicp_midx?geo=BE&coicop=CP00&unit=I15",
            title: "HICP — All items, Belgium (2015=100)", region: "BE",
            units: "Index 2015=100", frequency: "monthly",
            keywords: [
                "inflation", "cpi", "hicp", "consumer prices", "belgium", "inflatie", "prijzen",
            ]),
        Entry(
            provider: "eurostat", seriesId: "prc_hicp_midx?geo=EA&coicop=CP00&unit=I15",
            title: "HICP — All items, Euro area (2015=100)", region: "EA",
            units: "Index 2015=100", frequency: "monthly",
            keywords: [
                "inflation", "cpi", "hicp", "consumer prices", "euro area", "eurozone",
            ]),
        Entry(
            provider: "eurostat", seriesId: "une_rt_m?geo=BE&s_adj=SA&sex=T&age=TOTAL&unit=PC_ACT",
            title: "Unemployment rate, Belgium (% of active pop.)", region: "BE",
            units: "% of active population", frequency: "monthly",
            keywords: ["unemployment", "jobless", "labour market", "belgium", "werkloosheid"]),
        Entry(
            provider: "eurostat",
            seriesId: "une_rt_m?geo=EU27_2020&s_adj=SA&sex=T&age=TOTAL&unit=PC_ACT",
            title: "Unemployment rate, European Union (% of active pop.)", region: "EU",
            units: "% of active population", frequency: "monthly",
            keywords: [
                "unemployment", "jobless", "labour market", "european union", "eu", "europe",
            ]),
        Entry(
            provider: "eurostat",
            seriesId: "namq_10_gdp?geo=BE&na_item=B1GQ&unit=CLV_PCH_PRE&s_adj=SCA",
            title: "Real GDP growth, Belgium (% q/q)", region: "BE",
            units: "% change on previous quarter", frequency: "quarterly",
            keywords: ["gdp", "growth", "economy", "output", "belgium", "bbp", "groei"]),
        Entry(
            provider: "eurostat",
            seriesId: "namq_10_gdp?geo=EA20&na_item=B1GQ&unit=CLV_PCH_PRE&s_adj=SCA",
            title: "Real GDP growth, Euro area (% q/q)", region: "EA",
            units: "% change on previous quarter", frequency: "quarterly",
            keywords: [
                "gdp", "growth", "economy", "output", "euro area", "eurozone", "bbp",
            ]),
    ]

    /// `toItem`: the wire `MacroSeriesItem` shape of one entry.
    static func item(_ entry: Entry) -> WireValue {
        .object(
            WireObject([
                ("provider", .string(entry.provider)),
                ("seriesId", .string(entry.seriesId)),
                ("title", .string(entry.title)),
                ("region", .string(entry.region)),
                ("units", .string(entry.units)),
                ("frequency", .string(entry.frequency)),
                ("source", .string(sourceLabels[entry.provider] ?? entry.provider)),
            ]))
    }

    /// `searchCatalog`: the case-insensitive AND-match of the query's terms over each entry's
    /// title, region and keywords.
    static func search(_ provider: String, _ query: String) -> [WireValue] {
        let q = TextWhitespace.trim(query)
        if q.isEmpty { return [] }
        let terms = UnicodeCase.lowercased(q)
            .split(whereSeparator: { $0.isWhitespace }).map(String.init)
        return catalog.filter { entry in
            guard entry.provider == provider else { return false }
            let hay = UnicodeCase.lowercased(
                "\(entry.title) \(entry.region) \(entry.keywords.joined(separator: " "))")
            return terms.allSatisfy { hay.contains($0) }
        }.map(item)
    }

    /// `catalogEntry`.
    static func entry(
        _ provider: String,
        _ seriesId: String,  // lint:allow raw-id the provider's own series identifier
    ) -> Entry? {
        catalog.first { $0.provider == provider && $0.seriesId == seriesId }
    }

    // MARK: Series id shapes

    /// `SERIES_ID_PATTERN`, as character-class scans: `fred` up to 64 of its class, `dbnomics`
    /// two plain segments and a series segment, `eurostat` a dataset and a dimension query.
    static func isValidSeriesId(
        _ provider: String,
        _ seriesId: String?,  // lint:allow raw-id the provider's own series identifier
    ) -> Bool {
        guard let seriesId, !seriesId.isEmpty else { return false }
        func plain(_ character: Character) -> Bool {
            character.isASCII && (character.isLetter || character.isNumber || character == underscore)
        }
        switch provider {
        case Self.fred:
            guard seriesId.count <= 64 else { return false }
            return seriesId.allSatisfy { plain($0) || "_.@-".contains($0) }
        case Self.dbnomics:
            let parts = seriesId.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 3, !parts[0].isEmpty, !parts[1].isEmpty, !parts[2].isEmpty else {
                return false
            }
            return parts[0].allSatisfy(plain) && parts[1].allSatisfy(plain)
                && parts[2].allSatisfy { plain($0) || ".:+-".contains($0) }
        case Self.eurostat:
            guard let query = seriesId.firstIndex(of: "?"),
                seriesId.index(after: query) < seriesId.endIndex
            else { return false }
            let dataset = seriesId[seriesId.startIndex..<query]
            let dimensions = seriesId[seriesId.index(after: query)...]
            guard !dataset.isEmpty, !dimensions.isEmpty else { return false }
            // `[a-z0-9_]+`: no capitals in the dataset code, digits and underscores allowed.
            return dataset.allSatisfy { plain($0) && !$0.isUppercase }
                && dimensions.allSatisfy { plain($0) || "=&%.,:+-".contains($0) }
        default:  // lint:allow switch-default the provider is text of the request
            return false
        }
    }

    // MARK: macroRange.ts

    /// `RANGE_MONTHS`: the month lookback each chart range stands for.
    static let rangeMonths: [String: Int] = [
        "1d": 1, "5d": 1, "1mo": 1, "3mo": 3, "6mo": 6, "1y": 12, "2y": 24, "5y": 60, "max": 0,
    ]

    /// `trimToRange`: the last `range` months measured back from the most recent point, in the
    /// app timezone's calendar.
    static func trim(_ points: [(time: Double, close: Double)], _ range: String?) -> [(time: Double, close: Double)] {
        guard let range, range != "max", let last = points.last,
            let months = rangeMonths[range], months > 0
        else { return points }
        // `setMonth` keeps the local wall clock: the same local time `months` earlier, so a
        // daylight-saving change in between moves the start as Bun does (Astra audit-102 #10).
        var parts = AppTimeZone.app.parts(at: Date(timeIntervalSince1970: last.time / 1000))
        let month = parts.year * 12 + parts.month - 1 - months
        parts.year = month / 12
        parts.month = month % 12 + 1
        // The last day of a month too short for the day, where `setMonth` runs into the next one.
        parts.day = min(parts.day, CalendarDay.daysInMonth(year: parts.year, month: parts.month))
        let fraction = last.time - (last.time / 1000).rounded(.down) * 1000
        let start = AppTimeZone.app.instant(parts).timeIntervalSince1970 * 1000 + fraction
        return points.filter { $0.time >= start }
    }

    /// `periodToMs`: the statistical period shapes, at their period starts, in UTC.
    static func periodToMs(_ period: String?) -> Double? {
        guard let period, !period.isEmpty else { return nil }
        let s = TextWhitespace.trim(period)
        let bytes = Array(s.utf8)
        func digits(_ range: Range<Int>) -> Bool {
            range.allSatisfy { (48...57).contains(bytes[$0]) }
        }
        func number(_ range: Range<Int>) -> Int {
            range.reduce(0) { $0 * 10 + Int(bytes[$1] - 48) }
        }
        func at(_ year: Int, _ monthIndex: Int, _ day: Int) -> Double {
            Double(CalendarDays.carriedEpochMilliseconds(year: year, monthIndex: monthIndex, day: day))
        }
        guard bytes.count >= 4, digits(0..<4) else { return Self.parsed(s) }
        let year = number(0..<4)
        if bytes.count == 4 { return at(year, 0, 1) }
        // `YYYY-?Qn` / `YYYY-?Sn` accept both spellings, case-insensitively.
        var offset = 4
        if bytes[4] == UInt8(ascii: "-") { offset = 5 }
        guard bytes.count == offset + 2 else { return Self.parsed(s) }
        let marker = bytes[offset]
        let digit = bytes[offset + 1]
        guard (48...57).contains(digit) else { return Self.parsed(s) }
        let n = Int(digit - 48)
        switch marker {
        case UInt8(ascii: "Q"), UInt8(ascii: "q"):
            guard (1...4).contains(n) else { return Self.parsed(s) }
            return at(year, (n - 1) * 3, 1)
        case UInt8(ascii: "S"), UInt8(ascii: "s"):
            guard (1...2).contains(n) else { return Self.parsed(s) }
            return at(year, (n - 1) * 6, 1)
        default:
            return Self.parsed(s)
        }
    }

    /// The `YYYY-MM` and `YYYY-MM-DD` shapes and the `Date.parse` fallback.
    static func parsed(_ text: String) -> Double? {
        let bytes = Array(text.utf8)
        func digits(_ range: Range<Int>) -> Bool {
            range.allSatisfy { (48...57).contains(bytes[$0]) }
        }
        guard bytes.count == 7 || bytes.count == 10, digits(0..<4), bytes[4] == UInt8(ascii: "-"),
            digits(5..<7)
        else { return MarketLookupService.parsedDate(text) }
        let year = Int(String(decoding: bytes[0..<4], as: UTF8.self)) ?? 0
        let month = Int(String(decoding: bytes[5..<7], as: UTF8.self)) ?? 0
        guard (1...12).contains(month) else { return MarketLookupService.parsedDate(text) }
        if bytes.count == 7 {
            return Double(CalendarDays.carriedEpochMilliseconds(year: year, monthIndex: month - 1, day: 1))
        }
        guard bytes[7] == UInt8(ascii: "-"), digits(8..<10) else {
            return MarketLookupService.parsedDate(text)
        }
        let day = Int(String(decoding: bytes[8..<10], as: UTF8.self)) ?? 0
        return Double(CalendarDays.carriedEpochMilliseconds(year: year, monthIndex: month - 1, day: day))
    }

    /// `num` of `httpClient.ts`: null and the empty string answer undefined, anything else
    /// must coerce to a finite number.
    static func num(_ value: WireValue?) -> Double? {
        switch value {
        case nil, .null?, .string("")?:
            return nil
        case .number(let number)?:
            return number.isFinite ? number : nil
        case .bool?, .string?, .array?, .object?:
            let number = value?.wireNumber ?? .nan
            return number.isFinite ? number : nil
        }
    }

    /// `valueText` over a JSON leaf: primitives as their string form, objects as JSON.
    static func valueText(_ value: WireValue?) -> String {
        guard let value else { return "undefined" }
        switch value {
        case .null: return "null"
        case .string(let text): return text
        case .bool(let flag): return flag ? "true" : "false"
        case .number, .array, .object: return value.jsonText
        }
    }
}

/// `services/research/adapters/{eurostatAdapter,dbnomicsAdapter}.ts`: the two keyless macro
/// adapters — the Eurostat JSON-stat parser and the DBnomics series envelope, each trimming
/// to the requested range and titled from the catalog, the payload's own label, or the id.
enum MacroAdapters {
    static let eurostatBase = "https://ec.europa.eu/eurostat/api/dissemination/statistics/1.0/data"
    static let dbnomicsBase = "https://api.db.nomics.world/v22/series"

    /// `getJson`: a GET that fails on a non-2xx answer or an unparseable body.
    static func getJson(_ fetcher: any ProviderFetching, _ urlString: String) async throws -> WireValue {
        let response = try await fetcher.fetched(urlString, timeout: 8.0)
        guard response.ok else { throw YahooError("HTTP \(response.status)") }
        guard let parsed = WireValue.parse(response.body) else {
            throw YahooError("JSON parse error")
        }
        return parsed
    }

    static func eurostatSeries(
        _ fetcher: any ProviderFetching,
        _ seriesId: String,  // lint:allow raw-id the provider's own series identifier
        range: String?
    ) async throws -> WireObject {
        let data = try await getJson(fetcher, "\(eurostatBase)/\(seriesId)")
        var points: [(time: Double, close: Double)] = []
        // `parseJsonStat`: the time index and the observations each come as a map or as a
        // dense array (JSON-stat allows either, independently). The index becomes
        // `[String(id), position]` pairs; an observation is `values[String(position)]`.
        let body = data.objectValue
        let index = body?["dimension"]?.objectValue?["time"]?.objectValue?["category"]?
            .objectValue?["index"]
        let values = body?["value"]
        let indexIsContainer = index?.objectValue != nil || index?.arrayValue != nil
        let valuesAreContainer = values?.objectValue != nil || values?.arrayValue != nil
        if let index, let values, indexIsContainer, valuesAreContainer {
            let entries: [(String, WireValue)] =
                index.arrayValue?.enumerated().map { ($1.wireString, .number(Double($0))) }
                ?? index.objectValue?.entries ?? []
            func observation(_ key: String) -> WireValue? {
                if let object = values.objectValue { return object[key] }
                guard let items = values.arrayValue, let position = Int(key), String(position) == key,
                    position >= 0, position < items.count
                else { return nil }
                return items[position]
            }
            for (period, position) in entries {
                guard let close = MacroCatalog.num(observation(position.wireString)) else { continue }
                guard let time = MacroCatalog.periodToMs(period) else { continue }
                points.append((time, close))
            }
        }
        points.sort { $0.time < $1.time }
        let trimmed = MacroCatalog.trim(points, range ?? "5y")
        let entry = MacroCatalog.entry("eurostat", seriesId)
        var out = WireObject([
            ("provider", .string("eurostat")),
            ("seriesId", .string(seriesId)),
            (
                "title",
                .string(entry?.title ?? data.objectValue?["label"]?.stringValue ?? seriesId)
            ),
            ("points", .array(trimmed.map { point in
                .object(WireObject([("time", .number(point.time)), ("close", .number(point.close))]))
            })),
        ])
        if let units = entry?.units { out["units"] = .string(units) }
        if let frequency = entry?.frequency { out["frequency"] = .string(frequency) }
        return out
    }

    static func dbnomicsSeries(
        _ fetcher: any ProviderFetching,
        _ seriesId: String,  // lint:allow raw-id the provider's own series identifier
        range: String?
    ) async throws -> WireObject {
        let data = try await getJson(fetcher, "\(dbnomicsBase)/\(seriesId)?observations=1")
        let docs = data.objectValue?["series"]?.objectValue?["docs"]?.arrayValue ?? []
        guard let doc = docs.first?.objectValue else {
            throw YahooError("dbnomics: series not found")
        }
        let days = doc["period_start_day"]?.arrayValue ?? []
        let periods = doc["period"]?.arrayValue ?? []
        let values = doc["value"]?.arrayValue ?? []
        var points: [(time: Double, close: Double)] = []
        for index in values.indices {
            guard let close = MacroCatalog.num(values[index]) else { continue }
            let day = index < days.count ? days[index] : nil
            let truthy: Bool
            switch day {
            case .none, .some(.null), .some(.string("")), .some(.number(0)):
                truthy = false
            case .bool?, .number?, .string?, .array?, .object?:
                truthy = true
            }
            let time: Double?
            if truthy {
                let parsed = MarketLookupService.parsedDate(MacroCatalog.valueText(day))
                time = parsed.flatMap { $0.isFinite ? $0 : nil }
            } else {
                time = MacroCatalog.periodToMs(
                    index < periods.count ? MacroCatalog.valueText(periods[index]) : nil)
            }
            guard let time, time.isFinite else { continue }
            points.append((time, close))
        }
        points.sort { $0.time < $1.time }
        let trimmed = MacroCatalog.trim(points, range ?? "5y")
        let entry = MacroCatalog.entry("dbnomics", seriesId)
        var out = WireObject([
            ("provider", .string("dbnomics")),
            ("seriesId", .string(seriesId)),
            (
                "title",
                .string(entry?.title ?? doc["series_name"]?.stringValue ?? seriesId)
            ),
            ("points", .array(trimmed.map { point in
                .object(WireObject([("time", .number(point.time)), ("close", .number(point.close))]))
            })),
        ])
        if let units = entry?.units { out["units"] = .string(units) }
        if let frequency = entry?.frequency ?? doc["@frequency"]?.stringValue {
            out["frequency"] = .string(frequency)
        }
        return out
    }
}

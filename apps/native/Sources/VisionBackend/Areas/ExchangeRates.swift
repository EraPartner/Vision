import Foundation
import VisionNativeCore

/// `routes/info/rates.ts` (the exchange-rate half) with `currencyConversionService.warmCache`,
/// `rateFetcher.ts` (latest ECB and open.er-api rates, `saveToDatabase`) and the provider
/// health writes, for `getExchangeRates` and `refreshExchangeRates`. The inflation-rate
/// routes are not in the generated client and stay on Bun.
///
/// The Swift backend keeps no rate cache. Bun's latest-rate and historical-index caches reload
/// when another connection has committed (`externalWriteVersion`), so a Swift refresh never
/// leaves them stale (ADR-270 decision 4). The routes' rate limiters guard a network listener;
/// in-process calls have none.
enum ExchangeRatesArea {
    static let ecbLatest = "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml"
    static let erApiLatest = "https://open.er-api.com/v6/latest/EUR"

    static func register(_ backend: inout InProcessBackend, database: BackendDatabase, fetcher: NetworkPolicyFetcher) {
        // Settings › Privacy (ADR-271): refused while offline mode is on or exchange rates are off.
        backend.serve(OpenAPIOperations.GetExchangeRates.self) { request in
            let raw = request.queryItems.filter { $0.name == "db_only" }.map { $0.value ?? "" }
            // `parseBooleanQueryParam` of a repeated parameter reads the comma-joined array.
            let dbOnly = QueryInput.boolean(raw.isEmpty ? nil : raw.joined(separator: ","), default: false)
            let listed = try await database.run { session in
                try ExchangeRatesArea.list(session)
            }
            if listed.isStale && !dbOnly {
                // `warmCache()` in the background; its failures are only logged.
                Task.detached { await ExchangeRatesArea.refresh(database: database, fetcher: fetcher) }
            }
            return HandlerResult(data: listed.body.envelopeValue)
        }
        backend.serve(OpenAPIOperations.RefreshExchangeRates.self) { _ in
            try await ExchangeRatesArea.userRefresh(database: database, fetcher: fetcher)
            return HandlerResult(data: .object(["message": .string("Exchange rates refreshed from ECB")]))
        }
    }

    // MARK: - GET /api/info/exchange-rates

    /// The list body and whether any currency's latest rate predates today.
    struct Listed: Sendable {
        let body: WireValue
        let isStale: Bool
    }

    /// The latest stored rate of each currency, by code, stale when any of them predates today.
    static func list(_ session: BackendSession) throws -> Listed {
        let rows = try session.rows(
            """
            SELECT currency_code, rate_to_eur, rate_date, fetched_at FROM exchange_rates \
            WHERE is_latest = 1 ORDER BY currency_code ASC
            """)
        var rates: [WireValue] = []
        var oldestDate: String?
        var lastFetched: Instant?
        for row in rows {
            let date = try row.text("rate_date")
            let fetched = try row.instant("fetched_at")
            if oldestDate.map({ date < $0 }) ?? true { oldestDate = date }
            if fetched.date.timeIntervalSince1970 > 0, lastFetched.map({ fetched > $0 }) ?? true { lastFetched = fetched }
            rates.append(
                .object(
                    WireObject([
                        ("currency", .string(try row.text("currency_code"))),
                        ("rate_to_eur", .number(NumberText.fromString(try row.text("rate_to_eur")))),
                        ("rate_date", .string(date)),
                        ("fetched_at", .string(fetched.text)),
                    ])))
        }
        // One fresh currency may not hide stale ones: a provider that refreshes only some
        // currencies leaves mixed dates (Astra report 4, finding 13). Swift only: the
        // TypeScript checks the first currency alphabetically.
        let isStale = oldestDate.map { $0 < session.today() } ?? true
        let body = WireObject([
            ("total_rates", .int(rates.count)),
            ("rates", .array(rates)),
            ("source", .string(rates.isEmpty ? "fallback" : "database")),
            ("is_stale", .bool(isStale)),
            ("last_fetched_at", lastFetched.map { .string($0.text) } ?? .null),
        ])
        return Listed(body: .object(body), isStale: isStale)
    }

    // MARK: - Refresh (`warmCache`)

    /// The refresh the user asked for: it fails with the Settings › Privacy switch that refuses
    /// it, and when no rate was stored (Astra report 1, finding 15).
    static func userRefresh(database: BackendDatabase, fetcher: NetworkPolicyFetcher) async throws {
        try await fetcher.preflight()
        guard await refresh(database: database, fetcher: fetcher) else {
            throw BackendHTTPError(
                status: 502, code: "BAD_GATEWAY", message: "No exchange-rate provider returned rates")
        }
    }

    /// Both providers at once; ECB wins where they overlap, and only the fetched rates are
    /// written, dated today. With neither, nothing is written. Failures are swallowed; the
    /// answer is whether any rate was stored.
    ///
    /// Callers that ask while a refresh of the same database is running wait for that one: the
    /// providers are asked once and the rates are written once.
    @discardableResult
    static func refresh(database: BackendDatabase, fetcher: any ProviderFetching) async -> Bool {
        await RefreshFlights.shared.join(database) { await fetchAndStore(database: database, fetcher: fetcher) }
    }

    /// The running refresh per database, until it ends.
    private actor RefreshFlights {
        static let shared = RefreshFlights()
        private var running: [ObjectIdentifier: Task<Bool, Never>] = [:]

        func join(_ database: BackendDatabase, _ start: @escaping @Sendable () async -> Bool) async -> Bool {
            let key = ObjectIdentifier(database)
            if let running = running[key] { return await running.value }
            let task = Task { await start() }  // lint:allow fire-and-forget-task awaited by every caller; ends with the two provider reads
            running[key] = task
            let stored = await task.value
            running[key] = nil
            return stored
        }
    }

    private static func fetchAndStore(database: BackendDatabase, fetcher: any ProviderFetching) async -> Bool {
        // A request the user's own privacy choice refuses says nothing about the providers' health.
        do { try await fetcher.preflight() } catch { return false }
        async let ecb = fetchEcb(fetcher)
        async let erApi = fetchErApi(fetcher)
        let (ecbRates, erApiRates) = await (ecb, erApi)
        let stored = try? await database.run { session -> Bool in
            recordProvider(session, "ecb", succeeded: ecbRates != nil, error: "ECB fetch returned no rates")
            recordProvider(
                session, "open.er-api", succeeded: erApiRates != nil, error: "open.er-api fetch returned no rates")
            guard ecbRates != nil || erApiRates != nil else { return false }
            var fresh = erApiRates ?? WireObject()
            for (currency, rate) in ecbRates?.entries ?? [] { fresh[currency] = rate }
            return save(session, fresh)
        }
        return stored ?? false
    }

    /// `fetchFromEcb`: the daily feed, 5 seconds at most.
    static func fetchEcb(_ fetcher: any ProviderFetching) async -> WireObject? {
        guard let url = URL(string: ecbLatest),
            let response = try? await fetcher.get(url, timeout: 5), response.ok
        else { return nil }
        return parseEcbXml(response.text)
    }

    /// `fetchFromErApi`: `result` must be "success" and `rates` a plain object; each finite
    /// numeric quote in range but EUR is inverted.
    static func fetchErApi(_ fetcher: any ProviderFetching) async -> WireObject? {
        guard let url = URL(string: erApiLatest),
            let response = try? await fetcher.get(url, timeout: 5), response.ok,
            let data = WireValue.parse(response.body)?.objectValue,
            data["result"] == .string("success"), let quotes = data["rates"]?.objectValue
        else { return nil }
        var rates = WireObject([("EUR", .number(1))])
        for (currency, quote) in quotes.entries where currency != "EUR" && currency != "__proto__" {
            guard case .number(let eurToX) = quote, eurToX.isFinite, eurToX > 0.0001, eurToX < 100_000 else {
                continue
            }
            rates[currency] = .number(1 / eurToX)
        }
        return rates
    }

    /// JavaScript's `\s`, spelled out: ICU's `\s` leaves out U+000B and U+FEFF.
    private static let space = #"[\t\n\x{0B}\f\r\x{20}\x{A0}\x{1680}\x{2000}-\x{200A}\x{2028}\x{2029}\x{202F}\x{205F}\x{3000}\x{FEFF}]"#
    private static let cubePattern: NSRegularExpression? = try? NSRegularExpression(
        pattern: "<Cube\(space)+currency=['\"]([A-Z]{3})['\"]\(space)+rate=['\"]([0-9.]+)['\"]\(space)*/>")

    /// `parseEcbXml`: every `<Cube currency=… rate=…/>` in document order, EUR→X inverted to
    /// X→EUR when the quote is in range; nil without one.
    static func parseEcbXml(_ text: String) -> WireObject? {
        guard let cubePattern else { return nil }
        var rates = WireObject([("EUR", .number(1))])
        let source = text as NSString
        for match in cubePattern.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let currency = source.substring(with: match.range(at: 1))
            let eurToX = parseFloat(source.substring(with: match.range(at: 2)))
            if eurToX.isFinite, eurToX > 0.0001, eurToX < 100_000 { rates[currency] = .number(1 / eurToX) }
        }
        return rates.count > 1 ? rates : nil
    }

    /// `parseFloat` of a `[0-9.]+` run: the longest `digits[.digits]` prefix, NaN without a digit.
    static func parseFloat(_ text: String) -> Double {
        var literal = ""
        var seenDot = false
        var digits = 0
        for scalar in text.unicodeScalars {
            if scalar == "." {
                if seenDot { break }
                seenDot = true
            } else if ("0"..."9").contains(scalar) {
                digits += 1
            } else {
                break
            }
            literal.unicodeScalars.append(scalar)
        }
        guard digits > 0 else { return .nan }
        if literal.hasPrefix(".") { literal = "0" + literal }
        if literal.hasSuffix(".") { literal += "0" }
        return Double(literal) ?? .nan
    }

    /// `saveToDatabase`: in one transaction, clear the latest marker of the fetched currencies
    /// and upsert each rate dated today as the latest. A failure rolls back and is only logged;
    /// the answer is whether a rate was stored.
    @discardableResult
    static func save(_ session: BackendSession, _ rates: WireObject) -> Bool {
        let entries = rates.entries.filter { $0.0 != "EUR" }
        guard !entries.isEmpty else { return false }
        let today = session.today()
        let codes = WireValue.array(entries.map { .string($0.0) }).jsonText
        let stored: Void? = try? session.transaction {
            _ = try session.rows(
                """
                UPDATE exchange_rates SET is_latest = 0, updated_at = now() \
                WHERE currency_code IN (SELECT value FROM json_each(?)) AND is_latest = 1
                """, [.text(codes)])
            for (currency, rate) in entries {
                guard case .number(let value) = rate else { continue }
                _ = try session.rows(
                    """
                    INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest) \
                    VALUES (?, vision_numeric(?, 20, 10), ?, 1) \
                    ON CONFLICT (currency_code, rate_date) DO UPDATE SET rate_to_eur = excluded.rate_to_eur, \
                    is_latest = 1, fetched_at = now(), updated_at = now()
                    """,
                    [.text(currency), .text(SQLArguments.wireText(value)), .text(today)])
            }
        }
        return stored != nil
    }

    /// `providerHealthService.recordSuccess` / `recordError` for an FX provider; a failed
    /// write is only logged.
    static func recordProvider(_ session: BackendSession, _ provider: String, succeeded: Bool, error: String) {
        if succeeded {
            _ = try? session.rows(
                """
                INSERT INTO provider_health (provider, kind, last_success_at, consecutive_failures, updated_at) \
                VALUES (?, 'fx', now(), 0, now()) ON CONFLICT (provider) DO UPDATE SET \
                last_success_at = now(), consecutive_failures = 0, updated_at = now()
                """, [.text(provider)])
        } else {
            _ = try? session.rows(
                """
                INSERT INTO provider_health (provider, kind, last_error_at, last_error, consecutive_failures, \
                updated_at) VALUES (?, 'fx', now(), ?, 1, now()) ON CONFLICT (provider) DO UPDATE SET \
                last_error_at = now(), last_error = ?, \
                consecutive_failures = provider_health.consecutive_failures + 1, updated_at = now()
                """, [.text(provider), .text(error), .text(error)])
        }
    }
}

// MARK: - The historical half of `rateFetcher.ts`

/// The message Bun throws for `new Date(NaN).toISOString()`, as the corpus records it.
enum RateHistoryError: Error {
    case invalidDate

    /// The recorded message of `epochMsToUtcYmd` on a NaN instant.
    var message: String { "Invalid Date" }
}

extension ExchangeRatesArea {
    /// A `[date, rate]` point of the historical index, `HistoricalRatePoint`.
    struct HistoricalRatePoint: Sendable {
        let date: String
        let rate: Double
    }

    /// A per-currency, date-ascending index, `HistoricalRateIndex`.
    typealias HistoricalRateIndex = [(currency: String, entries: [HistoricalRatePoint])]

    private static let historicalBlockPattern: NSRegularExpression? = try? NSRegularExpression(
        pattern: "<Cube\(space)+time=['\"][0-9]{4}-[0-9]{2}-[0-9]{2}['\"][\\s\\S]*?</Cube>")
    private static let historicalTimePattern: NSRegularExpression? = try? NSRegularExpression(
        pattern: "time=['\"]([0-9]{4}-[0-9]{2}-[0-9]{2})['\"]")

    /// `parseEcbHistoricalXml`: each day block of an ECB history document split into its
    /// rate table, a later block of the same day overwriting the earlier one in place.
    static func parseEcbHistoricalXml(_ text: String) -> WireObject {
        var byDate = WireObject()
        guard let historicalBlockPattern, let historicalTimePattern else { return byDate }
        let source = text as NSString
        for match in historicalBlockPattern.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            let block = source.substring(with: match.range)
            guard let time = historicalTimePattern.firstMatch(in: block, range: NSRange(location: 0, length: (block as NSString).length)),
                time.numberOfRanges > 1
            else { continue }
            let day = (block as NSString).substring(with: time.range(at: 1))
            if let rates = parseEcbXml(block) {
                byDate[day] = .object(rates)
            }
        }
        return byDate
    }

    /// `normalizeDateInput`: the leading 'YYYY-MM-DD' of a stringy day; nil when absent or
    /// unparseable. A `Date` (the pg driver's DATE shape) cannot arrive over JSON; the
    /// SQLite driver's text days are the shape this backend reads.
    static func normalizeDateInput(_ value: WireValue) -> String? {
        guard case .string(let text) = value else { return nil }
        let bytes = Array(text.utf8)
        guard bytes.count >= 10,
            bytes[4] == UInt8(ascii: "-"), bytes[7] == UInt8(ascii: "-"),
            [0, 1, 2, 3, 5, 6, 8, 9].allSatisfy({ (48...57).contains(bytes[$0]) })
        else { return nil }
        return String(decoding: bytes[0..<10], as: UTF8.self)
    }

    /// `rateOnOrBeforeFromMap`: the most recent published rate on or before the day,
    /// walking back at most `maxLookbackDays` calendar days. A date whose parts are not
    /// numbers throws `RateHistoryError.invalidDate`, as `epochMsToUtcYmd` throws on the
    /// NaN instant Bun's `toISOString` refuses.
    static func rateOnOrBefore(_ byDate: WireObject, currency: String, date: String, maxLookbackDays: Int = 7) throws -> Double? {
        if byDate.isEmpty { return nil }
        let parts = date.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        var ts = utcFromParts(
            year: parts.count > 0 ? NumberText.fromString(parts[0]) : .nan,
            monthIndex: parts.count > 1 ? NumberText.fromString(parts[1]) - 1 : .nan,
            day: parts.count > 2 ? NumberText.fromString(parts[2]) : .nan)
        for _ in 0...maxLookbackDays {
            guard ts.isFinite else { throw RateHistoryError.invalidDate }
            if case .object(let rates)? = byDate[utcYmd(ms: ts)], let rate = rates[currency] {
                return rate.wireNumber
            }
            ts -= 86_400_000
        }
        return nil
    }

    /// `buildHistoricalRateIndex`: stored `exchange_rates` rows grouped per currency,
    /// date-ascending, the currencies in first-seen order. An unparseable rate throws, as
    /// `toDecimal` does; an absent or nullish rate reads as zero.
    static func buildHistoricalRateIndex(_ rows: [WireObject]) throws -> HistoricalRateIndex {
        var order: [String] = []
        var byCurrency: [String: [HistoricalRatePoint]] = [:]
        for row in rows {
            let currency = TextWhitespace.trim(row["currency_code"]?.stringValue ?? "").uppercased()
            let date = row["rate_date"].flatMap(normalizeDateInput)
            let rate: Double
            switch row["rate_to_eur"] {
            case .number(let value)?: rate = value
            case .string(let text)?: rate = text.isEmpty ? 0 : try PrecisionDecimal(text).toNumber
            case .null?, nil: rate = 0
            case .some(let other): rate = try PrecisionDecimal(other.wireString).toNumber
            }
            guard !currency.isEmpty, let date, rate.isFinite else { continue }
            if byCurrency[currency] == nil { order.append(currency) }
            byCurrency[currency, default: []].append(HistoricalRatePoint(date: date, rate: rate))
        }
        return order.map { currency in
            (currency: currency, entries: (byCurrency[currency] ?? []).sorted {
                $0.date.utf8.lexicographicallyPrecedes($1.date.utf8)
            })
        }
    }

    /// `findRateOnOrBeforeInIndex`: the binary search of the date-sorted entries, exact hit
    /// first, else the nearest entry on or before the day.
    static func findRateOnOrBefore(_ index: HistoricalRateIndex, currency: String, date: String) -> Double? {
        if currency == "EUR" { return 1 }  // lint:allow string-literal-compare the currency code of `searchRateIndex`'s shortcut
        guard let match = index.first(where: { $0.currency == currency }), !match.entries.isEmpty else { return nil }
        let entries = match.entries
        var low = 0
        var high = entries.count - 1
        while low <= high {
            let middle = (low + high) >> 1
            let entry = entries[middle]
            if entry.date == date { return entry.rate }
            if entry.date < date { low = middle + 1 } else { high = middle - 1 }
        }
        return high >= 0 ? entries[high].rate : nil
    }

    /// `Date.UTC(year, monthIndex, day)`: the parts truncate, months carry into the year,
    /// and a year 0–99 adds 1900.
    private static func utcFromParts(year: Double, monthIndex: Double, day: Double) -> Double {
        guard year.isFinite, monthIndex.isFinite, day.isFinite else { return .nan }
        var civilYear = Int(year.rounded(.towardZero))
        let month = Int(monthIndex.rounded(.towardZero))
        let dayOfMonth = Int(day.rounded(.towardZero))
        if (0...99).contains(civilYear) { civilYear += 1900 }
        let totalMonths = civilYear * 12 + month
        let carryYear = totalMonths >= 0 ? totalMonths / 12 : (totalMonths - 11) / 12
        let carryMonth = totalMonths - carryYear * 12
        let days = daysFromCivil(year: carryYear, month: carryMonth + 1, day: 1) + dayOfMonth - 1
        return Double(days) * 86_400_000
    }

    /// `epochMsToUtcYmd`: 'YYYY-MM-DD' of the instant's UTC day.
    private static func utcYmd(ms: Double) -> String {
        let (year, month, day) = civilFromDays(Int(floor(ms / 86_400_000)))
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    /// A day count since 1970-01-01 from a civil date (Howard Hinnant's algorithm).
    private static func daysFromCivil(year: Int, month: Int, day: Int) -> Int {
        let y = month <= 2 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let yoe = y - era * 400
        let doy = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146_097 + doe - 719_468
    }

    /// The civil date of a day count since 1970-01-01.
    private static func civilFromDays(_ day: Int) -> (year: Int, month: Int, day: Int) {
        let z = day + 719_468
        let era = (z >= 0 ? z : z - 146_096) / 146_097
        let doe = z - era * 146_097
        let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365
        let year = yoe + era * 400
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let dayOfMonth = doy - (153 * mp + 2) / 5 + 1
        let month = mp < 10 ? mp + 3 : mp - 9
        return (month <= 2 ? year + 1 : year, month, dayOfMonth)
    }
}

import Foundation
import VisionNativeCore

/// The parsing rules of `services/belgianInflationService.ts`: month-input normalisation, the
/// month-name table, the numeric leaf parser, the generic provider-row flattening (EN/NL/FR
/// key sets), the Statbel facts payload, the Eurostat JSON-stat index payload, the database
/// month key and the range filter. The fetch retries, the settings-gated network policy, the
/// provider-health writes and the `belgian_inflation_rates` read/save stay with the warmup
/// port; every rule here answers the recorded vectors of `parity/plans/inflation.jsonl`.
///
/// The database month key renders SQLite's `month_date` text ('YYYY-MM-DD'). A `Date`
/// instance (the pg driver's shape) cannot arrive over JSON; a string the TypeScript would
/// hand to `new Date` after the month forms fail is host-timezone-dependent there and reads
/// as no month here.
public enum BelgianInflation {
    /// `BelgianInflationRate`.
    public struct Rate: Equatable, Sendable {
        public let month: String
        public let monthlyRate: Double

        /// `RATE_DECIMALS`: the stored scale of `monthly_rate`.
        static let rateDecimals = 8

        public init(month: String, monthlyRate: Double) {
            self.month = month
            self.monthlyRate = monthlyRate
        }

        /// `roundMoney(monthlyRate, RATE_DECIMALS)`; the caller has checked the rate is
        /// finite, so the decimal construction cannot fail.
        init(month: String, unroundedRate: Double) {
            self.init(
                month: month,
                monthlyRate: (try? DecimalMoney.roundMoney(PrecisionDecimal(unroundedRate), places: Rate.rateDecimals))
                    ?? unroundedRate)
        }
    }

    // MARK: Loose inputs

    /// `isTruthy`.
    static func isTruthy(_ value: WireValue) -> Bool {
        switch value {
        case .bool(let flag): return flag
        case .number(let number): return number == 1
        case .string(let text):
            let normalized = TextWhitespace.trim(text).lowercased()
            return normalized == "true" || normalized == "1"  // lint:allow string-literal-compare the truthy strings of `isTruthy`
        default: return false
        }
    }

    /// The JavaScript falsy values a JSON value can hold.
    private static func isFalsey(_ value: WireValue) -> Bool {
        switch value {
        case .null, .bool(false): return true
        case .number(let number): return number == 0 || number.isNaN
        case .string(let text): return text.isEmpty
        default: return false
        }
    }


    /// `parseNumeric`: a finite number, or a string sanitized to digits, dot, sign and comma
    /// as the decimal mark, read with `Number`.
    static func parseNumeric(_ value: WireValue) -> Double? {
        switch value {
        case .number(let number): return number.isFinite ? number : nil
        case .string(let text):
            var sanitized = ""
            var commaReplaced = false
            for scalar in text.unicodeScalars {
                if !commaReplaced, scalar == "," {  // lint:allow string-literal-compare the decimal mark `parseNumeric` replaces
                    sanitized.append(".")
                    commaReplaced = true
                    continue
                }
                // lint:allow string-literal-compare the kept characters of the sanitizer
                let allowed = (48...57).contains(scalar.value) || scalar == "." || scalar == "+" || scalar == "-"
                if allowed { sanitized.unicodeScalars.append(scalar) }
            }
            let trimmed = TextWhitespace.trim(sanitized)
            guard !trimmed.isEmpty else { return nil }
            let parsed = NumberText.fromString(trimmed)
            return parsed.isFinite ? parsed : nil
        default: return nil
        }
    }

    // MARK: Month forms

    /// `normalizeMonthInput`: 'YYYY-MM', from the plain form, an ISO date prefix or a slash
    /// date prefix.
    static func normalizeMonthInput(_ value: WireValue) -> String? {
        if isFalsey(value) { return nil }
        let text = TextWhitespace.trim(value.wireString)
        let bytes = Array(text.utf8)
        func digits(_ range: Range<Int>) -> Bool {
            range.allSatisfy { (48...57).contains(bytes[$0]) }
        }
        // ^(\d{4})-(\d{2})$
        if bytes.count == 7, bytes[4] == UInt8(ascii: "-"), digits(0..<4), digits(5..<7) {
            return text
        }
        // ^(\d{4})-(\d{2})-(\d{2})
        if bytes.count >= 10, bytes[4] == UInt8(ascii: "-"), bytes[7] == UInt8(ascii: "-"),
            digits(0..<4), digits(5..<7), digits(8..<10)
        {
            return String(decoding: bytes[0..<7], as: UTF8.self)
        }
        // ^(\d{4})\/(\d{2})
        if bytes.count >= 7, bytes[4] == UInt8(ascii: "/"), digits(0..<4), digits(5..<7) {
            var month = bytes[0..<4]
            month.append(UInt8(ascii: "-"))
            month.append(contentsOf: bytes[5..<7])
            return String(decoding: month, as: UTF8.self)
        }
        return nil
    }

    /// `monthKeyFromDatabaseValue`: the month of a stored `month_date`, as text or as an
    /// epoch-ms number.
    static func monthKeyFromDatabaseValue(_ value: WireValue) -> String? {
        if case .null = value { return nil }
        if let month = normalizeMonthInput(value) { return month }
        switch value {
        case .number(let epochMs): return utcMonth(epochMs: epochMs)
        default: return nil
        }
    }

    /// `new Date(value).toISOString().slice(0, 7)` for the epoch-ms number the SQLite
    /// driver never sends but the schema allows.
    private static func utcMonth(epochMs: Double) -> String? {
        guard epochMs.isFinite else { return nil }
        let days = Int(floor(epochMs / 86_400_000))
        let (year, month, _) = civilFromDays(days)
        return String(format: "%04d-%02d", year, month)
    }

    /// The civil date of a day count since 1970-01-01 (Howard Hinnant's algorithm).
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

    /// `MONTH_NAME_TO_NUMBER`, own keys only.
    private static let monthNames: [String: Int] = [
        "january": 1, "jan": 1, "januari": 1, "janvier": 1,
        "february": 2, "feb": 2, "februari": 2, "fevrier": 2, "février": 2,
        "march": 3, "mar": 3, "maart": 3, "mars": 3,
        "april": 4, "avr": 4,
        "may": 5, "mei": 5, "mai": 5,
        "june": 6, "jun": 6, "juni": 6, "juin": 6,
        "july": 7, "jul": 7, "juli": 7, "juillet": 7,
        "august": 8, "aug": 8, "augustus": 8, "aout": 8, "août": 8,
        "september": 9, "sep": 9, "sept": 9,
        "october": 10, "oct": 10, "oktober": 10, "octobre": 10,
        "november": 11, "nov": 11,
        "december": 12, "dec": 12, "decembre": 12, "décembre": 12,
    ]

    /// `monthNumberForName`.
    private static func monthNumberForName(_ name: String) -> Int? {
        monthNames[name]
    }

    /// `parseMonthName`.
    static func parseMonthName(_ value: WireValue) -> Int? {
        if isFalsey(value) { return nil }
        return monthNumberForName(TextWhitespace.trim(value.wireString).lowercased())
    }

    /// `parseStatbelMonthString`: 'January 2024' and its neighbours, from 1900 to 2100.
    static func parseStatbelMonthString(_ value: WireValue) -> String? {
        if isFalsey(value) { return nil }
        let text = TextWhitespace.trim(value.wireString)
        let parts = text
            .split(whereSeparator: { $0.unicodeScalars.allSatisfy(TextWhitespace.contains) })
            .map(String.init)
        guard parts.count >= 2, let monthNumber = monthNumberForName(parts[0].lowercased()),
            let year = parseNumeric(.string(parts[parts.count - 1])), year >= 1900, year <= 2100
        else { return nil }
        return "\(Int(year))-\(String(format: "%02d", monthNumber))"
    }

    // MARK: Generic provider rows

    /// `row[key]` under `??`: the first own value that is present and not null.
    private static func coalescing(_ row: WireObject, _ keys: [String]) -> WireValue? {
        for key in keys {
            guard let value = row[key] else { continue }
            if case .null = value { continue }
            return value
        }
        return nil
    }

    /// `parseMonthFromRow`: 'YYYY-MM' from a raw provider row, EN/NL/FR key sets.
    static func parseMonthFromRow(_ row: WireObject) -> String? {
        let direct = coalescing(row, ["month", "maand", "mois", "period", "periode", "time", "date"])
        if let direct, let month = normalizeMonthInput(direct) { return month }
        guard let year = coalescing(row, ["year", "jaar", "annee", "année"]).flatMap(parseNumeric) else { return nil }
        let rawMonth = coalescing(
            row, ["month_number", "monthnr", "maand_nr", "mois_nr", "month", "maand", "mois"])
        let monthNumber = rawMonth.flatMap(parseNumeric)
            ?? rawMonth.flatMap(parseMonthName).map { Double($0) }
        guard let monthNumber, monthNumber >= 1, monthNumber <= 12 else { return nil }
        return "\(Int(year))-\(String(format: "%02d", Int(monthNumber)))"
    }

    /// The rate keys `parseMonthlyRateFromRow` tries, in order.
    private static let rateKeys = [
        "monthly_rate", "monthly_inflation_rate", "inflation_monthly", "inflation_rate_monthly",
        "inflatie_maandelijks", "taux_inflation_mensuel", "inflation", "inflatie", "value", "valeur",
    ]

    /// The keys the numeric fallback of `parseMonthlyRateFromRow` skips.
    private static let fallbackExcludedKeys = [
        "year", "jaar", "annee", "année", "month", "maand", "mois", "period", "periode", "time", "date",
    ]

    /// `parseMonthlyRateFromRow`: the first present rate key (null counts as present), else
    /// the first finite non-date value, scaled from percentage form when it is too large.
    static func parseMonthlyRateFromRow(_ row: WireObject) -> Double? {
        var rawValue: WireValue?
        for key in rateKeys {
            if let value = row[key] {
                rawValue = value
                break
            }
        }
        if rawValue == nil {
            for (key, value) in row.entries where !fallbackExcludedKeys.contains(key) {
                if let numeric = parseNumeric(value), numeric.isFinite {
                    rawValue = .number(numeric)
                    break
                }
            }
        }
        guard let parsed = rawValue.flatMap(parseNumeric), parsed.isFinite else { return nil }
        if parsed.magnitude > 1 { return parsed / 100 }
        if parsed.magnitude > 0.05 { return parsed / 100 }
        return parsed
    }

    /// `value === null`.
    private static func isNull(_ value: WireValue) -> Bool {
        if case .null = value { return true }
        return false
    }

    /// `isJsonObject` for a WireValue: any non-null object, arrays included.
    private static func isObjectLike(_ value: WireValue) -> Bool {
        switch value {
        case .array, .object: return true
        default: return false
        }
    }

    /// `extractObjectRows`: the leaf row-like objects of a nested provider payload, container
    /// objects kept before the rows they hold.
    static func extractObjectRows(_ payload: WireValue) -> [WireObject] {
        switch payload {
        case .array(let items):
            return items.flatMap(extractObjectRows)
        case .object(let object):
            let values = object.entries.map(\.1)
            let objectValues = values.filter(isObjectLike)
            let looksLikeRow = values.contains { value in
                switch value {
                case .string, .number: return true
                default: return false
                }
            }
            let nestedRows = objectValues.flatMap(extractObjectRows)
            return looksLikeRow ? [object] + nestedRows : nestedRows
        default:
            return []
        }
    }

    /// `normalizeRatesFromPayload`: one rate per month, the later row winning, sorted by
    /// month.
    static func normalizeRatesFromPayload(_ payload: WireValue) -> [Rate] {
        var byMonth: [String: Rate] = [:]
        for row in extractObjectRows(payload) {
            guard let month = parseMonthFromRow(row), let rate = parseMonthlyRateFromRow(row),
                rate.isFinite
            else { continue }
            byMonth[month] = Rate(month: month, unroundedRate: rate)
        }
        return byMonth.values.sorted { $0.month.utf8.lexicographicallyPrecedes($1.month.utf8) }
    }

    // MARK: Statbel

    /// `normalizeRatesFromStatbelPayload`: the global rows' CPI chain, one monthly rate per
    /// consecutive pair.
    static func normalizeRatesFromStatbelPayload(_ payload: WireValue) -> [Rate] {
        guard case .object(let object) = payload else { return [] }
        let facts: [WireValue] = {
            guard case .array(let items)? = object["facts"] else { return [] }
            return items.map { isObjectLike($0) ? $0 : .null }
        }()
        var indexed: [(month: String, cpi: Double)] = []
        for fact in facts {
            guard case .object(let row) = fact else { continue }
            if let level = row["Level 1"], !isNull(level) { continue }
            guard let month = row["Month"].flatMap({ parseStatbelMonthString($0) }),
                let cpi = row["Consumer price index"].flatMap({ parseNumeric($0) }),
                cpi.isFinite, cpi > 0
            else { continue }
            indexed.append((month, cpi))
        }
        indexed.sort { $0.month.utf8.lexicographicallyPrecedes($1.month.utf8) }
        guard indexed.count >= 2 else { return [] }
        var rates: [Rate] = []
        for index in 1..<indexed.count {
            let monthlyRate = indexed[index].cpi / indexed[index - 1].cpi - 1
            guard monthlyRate.isFinite, monthlyRate.magnitude <= 1 else { continue }
            rates.append(Rate(month: indexed[index].month, unroundedRate: monthlyRate))
        }
        return rates
    }

    // MARK: Eurostat

    /// `normalizeRatesFromEurostatIndexPayload`: the JSON-stat time index and value series,
    /// sorted by index position, one monthly rate per consecutive pair.
    static func normalizeRatesFromEurostatIndexPayload(_ payload: WireValue) -> [Rate] {
        guard case .object(let object) = payload,
            case .object(let dimension)? = object["dimension"],
            case .object(let time)? = dimension["time"],
            case .object(let category)? = time["category"],
            case .object(let timeIndex)? = category["index"],
            let values = object["value"], isObjectLike(values)
        else { return [] }
        var timeline: [(month: String, index: Double)] = []
        for (rawMonth, rawIndex) in timeIndex.entries {
            if let month = normalizeMonthInput(.string(rawMonth)), let index = parseNumeric(rawIndex) {
                timeline.append((month, index))
            }
        }
        timeline.sort { $0.index < $1.index }
        guard timeline.count >= 2 else { return [] }
        var monthlyIndex: [(month: String, indexValue: Double)] = []
        for item in timeline {
            guard let indexValue = seriesValue(values, index: item.index).flatMap({ parseNumeric($0) }),
                indexValue.isFinite, indexValue > 0
            else { continue }
            monthlyIndex.append((item.month, indexValue))
        }
        guard monthlyIndex.count >= 2 else { return [] }
        var rates: [Rate] = []
        for position in 1..<monthlyIndex.count {
            let monthlyRate = monthlyIndex[position].indexValue / monthlyIndex[position - 1].indexValue - 1
            guard monthlyRate.isFinite, monthlyRate.magnitude <= 1 else { continue }
            rates.append(Rate(month: monthlyIndex[position].month, unroundedRate: monthlyRate))
        }
        return rates
    }

    /// `values[item.index] ?? values[String(item.index)]`: a number key reads the JS way for
    /// both objects and dense arrays.
    private static func seriesValue(_ values: WireValue, index: Double) -> WireValue? {
        switch values {
        case .object(let object):
            return object[SQLArguments.wireText(index)]
        case .array(let items):
            guard index == index.rounded(), index >= 0, index < Double(items.count) else { return nil }
            return items[Int(index)]
        default:
            return nil
        }
    }

    // MARK: Range

    /// `filterRates`: the start and end months included.
    static func filterRates(_ rates: [Rate], startMonth: String?, endMonth: String?) -> [Rate] {
        rates.filter { rate in
            if let startMonth, rate.month.utf8.lexicographicallyPrecedes(startMonth.utf8) { return false }
            if let endMonth, endMonth.utf8.lexicographicallyPrecedes(rate.month.utf8) { return false }
            return true
        }
    }
}

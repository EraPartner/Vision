/// Whether `new Date(value)` is a valid date (`getTime()` not NaN) for a JSON request
/// value: the saved-chart date bounds (`SavedChartsArea.dateField`).
///
/// A number is a time value within ±8.64e15 ms; `null` and booleans convert to numbers; an
/// array converts to its comma-joined text and an object to `[object Object]`. Text is the
/// ECMAScript date-time string format (`2025-01-15`, `2025-01-15T10:00:00Z`, …) or the
/// engine's legacy fallback, read here as a month name with a day and a year
/// (`March 3 2025`, `Mon, 3 Mar 2025 10:00 GMT+0100`) or a slash date (`01/15/2025`),
/// each with an optional time and zone. Bun's date-only rule (any day 1–31 of a real month)
/// is `SavedChartsArea.dateIsValid`'s.
enum WireDate {
    /// The largest time value `Date` keeps (TimeClip).
    static let maxTime = 8.64e15

    static func isValid(_ value: WireValue?) -> Bool {
        switch value {
        case nil: return false
        case .null?, .bool?: return true
        case .number(let number)?: return number.isFinite && abs(number) <= maxTime
        case .string(let text)?: return isValid(text: text)
        case .array(let items)?: return isValid(text: joined(items))
        case .object?: return false
        }
    }

    /// `Array.prototype.join(",")`: `null` items join as empty text.
    private static func joined(_ items: [WireValue]) -> String {
        items.map { item -> String in
            switch item {
            case .null: return ""
            case .array(let inner): return joined(inner)
            case .bool, .number, .string, .object: return item.wireString
            }
        }.joined(separator: ",")
    }

    static func isValid(text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        return isoForm(scalars) || legacyForm(text)
    }

    // MARK: - Date-time string format

    /// `YYYY[-MM[-DD]][THH:mm[:ss[.s…]][Z|±HH:mm]]`, or a signed six-digit year.
    private static func isoForm(_ scalars: [Unicode.Scalar]) -> Bool {
        var reader = DigitReader(scalars: scalars)
        let negative = reader.take("-")
        if negative || reader.take("+") {
            guard let year = reader.digits(exactly: 6), !(negative && year == 0) else { return false }
        } else {
            guard reader.digits(exactly: 4) != nil else { return false }
        }
        if reader.take("-") {
            guard let month = reader.digits(exactly: 2), (1...12).contains(month) else { return false }
            if reader.take("-") {
                guard let day = reader.digits(exactly: 2), (1...31).contains(day) else { return false }
            }
        }
        if reader.atEnd { return true }
        guard reader.take("T") else { return false }
        guard let hour = reader.digits(exactly: 2), reader.take(":"), let minute = reader.digits(exactly: 2),
            hour <= 24, minute <= 59
        else { return false }
        var second = 0
        var fraction = 0
        if reader.take(":") {
            guard let seconds = reader.digits(exactly: 2), seconds <= 59 else { return false }
            second = seconds
            if reader.take(".") {
                guard let digits = reader.digitRun(), digits.count > 0 else { return false }
                fraction = digits.contains { $0 != 0 } ? 1 : 0
            }
        }
        if hour == 24, minute != 0 || second != 0 || fraction != 0 { return false }
        if reader.atEnd || reader.take("Z") { return reader.atEnd }
        guard reader.take("+") || reader.take("-") else { return false }
        guard let zoneHour = reader.digits(exactly: 2), reader.take(":"), let zoneMinute = reader.digits(exactly: 2),
            zoneHour <= 23, zoneMinute <= 59
        else { return false }
        return reader.atEnd
    }

    private struct DigitReader {
        let scalars: [Unicode.Scalar]
        var index = 0

        var atEnd: Bool { index >= scalars.count }

        mutating func take(_ scalar: Unicode.Scalar) -> Bool {
            guard index < scalars.count, scalars[index] == scalar else { return false }
            index += 1
            return true
        }

        mutating func digitRun() -> [Int]? {
            var digits: [Int] = []
            while index < scalars.count, (48...57).contains(scalars[index].value) {
                digits.append(Int(scalars[index].value - 48))
                index += 1
            }
            return digits.isEmpty ? nil : digits
        }

        mutating func digits(exactly count: Int) -> Int? {
            let start = index
            guard let run = digitRun(), run.count == count else {
                index = start
                return nil
            }
            return run.reduce(0) { $0 * 10 + $1 }
        }
    }

    // MARK: - Legacy fallback

    private static let months = [
        "january", "february", "march", "april", "may", "june", "july", "august", "september", "october",
        "november", "december",
    ]
    private static let weekdays = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
    private static let zones: Set<String> = ["gmt", "utc", "ut", "z"]
    private static let meridiems: Set<String> = ["am", "pm"]
    private static let signs: Set<Character> = ["+", "-"]
    private static let separators: Set<Character> = [" ", ","]

    /// A prefix of at least three letters of one of `names`.
    private static func abbreviates(_ word: String, _ names: [String]) -> Bool {
        word.count >= 3 && names.contains { $0.hasPrefix(word) }
    }

    private static func isNumber(_ word: Substring) -> Bool {
        !word.isEmpty && word.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// `HH:mm[:ss[.s…]]`.
    private static func isTime(_ word: Substring) -> Bool {
        let parts = word.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(parts.count), parts[0].count <= 2, isNumber(parts[0]), parts[1].count == 2,
            isNumber(parts[1]), let hour = Int(parts[0]), let minute = Int(parts[1]), hour <= 24, minute <= 59
        else { return false }
        guard parts.count == 3 else { return true }
        let seconds = parts[2].split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        return seconds[0].count == 2 && isNumber(seconds[0]) && (Int(seconds[0]) ?? 60) <= 59
            && (seconds.count == 1 || isNumber(seconds[1]))
    }

    /// `±hhmm` or `±hh:mm`.
    private static func isOffset(_ word: Substring) -> Bool {
        guard let sign = word.first, signs.contains(sign) else { return false }
        let rest = word.dropFirst().filter { $0 != ":" }
        return rest.count == 4 && isNumber(Substring(rest))
    }

    /// `M/D/Y` or `Y/M/D` with a real month and a day 1–31.
    private static func isSlashDate(_ word: Substring) -> Bool {
        let parts = word.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 3, parts.allSatisfy(isNumber), let first = Int(parts[0]), let second = Int(parts[1]),
            let third = Int(parts[2])
        else { return false }
        if parts[0].count == 4 { return (1...12).contains(second) && (1...31).contains(third) }
        return (1...12).contains(first) && (1...31).contains(second) && parts[2].count <= 4 && third >= 0
    }

    private static func legacyForm(_ text: String) -> Bool {
        let words = text.lowercased().split(whereSeparator: { separators.contains($0) || $0.isWhitespace })
        var month = false
        var slashDate = false
        var numbers: [Int] = []
        var time = false
        for word in words {
            if word.hasSuffix("."), word.dropLast().allSatisfy(\.isLetter), !word.dropLast().isEmpty {
                guard abbreviates(String(word.dropLast()), months) || abbreviates(String(word.dropLast()), weekdays)
                else { return false }
                if abbreviates(String(word.dropLast()), months) { month = true }
                continue
            }
            if word.allSatisfy(\.isLetter) {
                let text = String(word)
                if abbreviates(text, months) {
                    guard !month else { return false }
                    month = true
                } else if abbreviates(text, weekdays) || zones.contains(text) || (time && meridiems.contains(text)) {
                    continue
                } else {
                    return false
                }
            } else if isNumber(word), let number = Int(word) {
                numbers.append(number)
            } else if isTime(word) {
                guard !time else { return false }
                time = true
            } else if isSlashDate(word) {
                guard !slashDate else { return false }
                slashDate = true
            } else if isOffset(word) {
                continue
            } else if let zone = zones.first(where: { word.hasPrefix($0) }), isOffset(word.dropFirst(zone.count)) {
                continue
            } else {
                return false
            }
        }
        if slashDate { return !month && numbers.isEmpty }
        return month && numbers.count == 2 && numbers.contains { (1...31).contains($0) }
    }
}

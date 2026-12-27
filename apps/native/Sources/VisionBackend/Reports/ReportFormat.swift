import Foundation
import VisionNativeCore

/// How the report sections read their data: the fetched JSON, with its missing and null fields.
extension Optional where Wrapped == WireValue {
    /// `value?.[key]`: `nil` is `undefined`.
    subscript(key: String) -> WireValue? { self?.objectValue?[key] }
    /// `Number(value)`; `undefined` is NaN.
    var n: Double { self?.wireNumber ?? .nan }
    /// `String(value)`.
    var s: String { self?.wireString ?? "undefined" }
    /// The elements of an array; anything else has none.
    var items: [WireValue] {
        if case .array(let items)? = self { return items }
        return []
    }
    /// `value == null`.
    var isNullish: Bool { self == nil || self == .some(.null) }
}

extension WireValue {
    subscript(key: String) -> WireValue? { objectValue?[key] }
    var n: Double { wireNumber }
    var s: String { wireString }
    var items: [WireValue] { Optional(self).items }
}

/// What the sections share: their order and sums, and the texts of dates and amounts.
enum ReportFormat {
    /// A stable sort by the sign of `compare(a, b)`.
    static func sorted<T>(_ items: [T], _ compare: (T, T) -> Double) -> [T] {
        items.enumerated().sorted { a, b in
            let order = compare(a.element, b.element)
            if order < 0 { return true }
            if order > 0 { return false }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// For a sort from high to low.
    static func descending(_ a: Double, _ b: Double) -> Double { b > a ? 1 : b < a ? -1 : 0 }

    /// The decimal sum of the numbers' shortest texts.
    static func decimalSum(_ values: [Double]) -> Double {
        var total = PrecisionDecimal.zero
        for value in values {
            guard let decimal = try? PrecisionDecimal(value) else { return .nan }
            total = total.plus(decimal)
        }
        return total.toNumber
    }

    static func tone(_ amount: Double) -> NativeReportTone { amount > 0 ? .positive : amount < 0 ? .negative : .plain }

    // MARK: - Texts

    /// One of two texts by `count`, with its `{count}` filled in.
    static func counted(
        _ one: NativeTextKey, _ other: NativeTextKey, _ count: Double, _ values: [String: NativeReportText] = [:]
    ) -> NativeReportText {
        .words(count == 1 ? one : other, values.merging(["count": .count(count)]) { given, _ in given })
    }

    static func year(_ year: Double) -> NativeReportText { .verbatim(NumberText.text(year)) }

    /// The civil date of an instant at an offset from UTC.
    static func day(_ epochMs: Double, offsetSeconds: Int = 0) -> NativeReportDay {
        let days = Int(((epochMs / 1000 + Double(offsetSeconds)) / 86_400).rounded(.down))
        let date = CivilCalendar.date(ofDay: days)
        // Day 0 (1 January 1970) was a Thursday.
        return NativeReportDay(year: date.year, month: date.month, day: date.day, weekday: ((days % 7) + 11) % 7)
    }

    static func day(_ epochMs: Double, zone: TimeZone) -> NativeReportDay {
        day(epochMs, offsetSeconds: zone.secondsFromGMT(for: Date(timeIntervalSince1970: epochMs / 1000)))
    }

    /// A stored date, or a dash for none. A `YYYY-MM-DD` text is that calendar day; any other
    /// ISO 8601 text is the day in `zone`.
    static func date(_ value: WireValue?, zone: TimeZone, style: NativeReportDayStyle = .table) -> NativeReportText {
        guard case .string(let text)? = value, !text.isEmpty, let time = XLSXWorkbook.isoTime(text), time.isFinite else { return .none }
        let units = Array(text.utf8)
        let isCalendarDay =
            units.count == 10 && units[4] == 0x2D && units[7] == 0x2D
            && units.enumerated().allSatisfy { $0.offset == 4 || $0.offset == 7 || ($0.element >= 0x30 && $0.element <= 0x39) }
        return .day(isCalendarDay ? day(time) : day(time, zone: zone), style)
    }

    static func month(_ row: WireValue) -> NativeReportText {
        guard let year = Int(exactly: row["year"].n), let month = Int(exactly: row["month"].n) else { return .none }
        return .month(year: year, month: month)
    }

    private static let assetClasses: [String: (one: NativeTextKey, many: NativeTextKey)] = [
        "stock": (.portfolioAssetClassStock, .performanceStock), "etf": (.portfolioAssetClassEtf, .performanceEtf),
        "crypto": (.performanceCrypto, .performanceCrypto), "metals": (.performanceMetals, .performanceMetals),
        "savings": (.performanceSavings, .performanceSavings), "bond": (.portfolioAssetClassBond, .performanceBond),
        "real_estate": (.performanceRealEstate, .performanceRealEstate),
        "other": (.reportAssetClassOther, .reportAssetClassOther),
    ]

    static func assetClass(_ assetClass: String, isPlural: Bool = false) -> NativeReportText {
        guard let keys = assetClasses[assetClass] else { return .verbatim(assetClass) }
        return .words(isPlural ? keys.many : keys.one)
    }

    static func symbol(_ row: WireValue) -> NativeReportText { row["symbol"].isNullish ? .none : .verbatim(row["symbol"].s) }

    /// The currencies a total leaves out for want of a rate.
    static func currencies(_ rows: [WireValue]) -> NativeReportText {
        .list(rows.map { .verbatim($0 == .null ? "" : $0.s) }, separator: ", ")
    }
}

/// Short forms of the blocks the sections are written in.
enum ReportBlocks {
    typealias Cell = NativeReportCell
    typealias Column = NativeReportTable.Column

    /// A section with nothing to show.
    static func missing(
        _ id: String, _ title: NativeTextKey, _ subtitle: NativeReportText, heading: NativeTextKey? = nil, message: NativeReportText
    ) -> NativeReportChapter {
        NativeReportChapter(
            id: id, title: .words(title), subtitle: subtitle,
            blocks: [.missing(heading: heading.map { .words($0) }, message: message)])
    }

    static func text(_ key: NativeTextKey) -> Column { Column(.words(key)) }
    static func number(_ key: NativeTextKey) -> Column { Column(.words(key), isNumber: true) }
    static let rank = Column(.verbatim("#"))

    /// The place of a row in a ranking.
    static func rank(_ index: Int) -> Cell { Cell(.verbatim(String(index + 1)), look: .small) }
    static func money(_ amount: Double, _ code: String, _ tone: NativeReportTone = .plain) -> Cell { Cell(.money(amount, code), tone: tone) }
    static func signed(_ percent: Double, _ tone: NativeReportTone = .plain) -> Cell {
        Cell(.percent(percent, digits: 1, isSigned: true), tone: tone)
    }

    /// A rate or a share of a total: no change, so no plus sign.
    static func share(_ percent: Double, digits: Int = 1) -> Cell { Cell(.percent(percent, digits: digits, isSigned: false)) }

    /// The line above a section's figures that names what they leave out.
    static func incomplete(_ text: NativeReportText) -> NativeReportBlock {
        .paragraph(NativeReportParagraph(lead: .words(.reportWarningIncomplete), text: text, tone: .warning))
    }

    /// Names the currencies whose amounts `data` leaves out for want of an exchange rate; empty
    /// when everything converted.
    static func unconvertedNote(_ data: WireValue?) -> [NativeReportBlock] {
        let currencies = data["unconverted_currencies"].items
        if currencies.isEmpty { return [] }
        return [
            incomplete(
                .words(
                    currencies.count == 1 ? .reportWarningMissingRateOne : .reportWarningMissingRateOther,
                    ["currencies": ReportFormat.currencies(currencies)]))
        ]
    }

    /// Names the holdings of `breakdown` that have no price or exchange rate, and those whose cost
    /// and gain are unknown; empty when all have both.
    static func unvaluedNote(_ breakdown: [WireValue]) -> [NativeReportBlock] {
        func note(_ flag: String, one: NativeTextKey, other: NativeTextKey) -> [NativeReportBlock] {
            let names = breakdown.filter { $0[flag].isTruthy }.map { NativeReportText.verbatim($0["name"].s) }
            if names.isEmpty { return [] }
            return [incomplete(.words(names.count == 1 ? one : other, ["names": .list(names, separator: ", ")]))]
        }
        return note("gainUnavailable", one: .reportWarningUnknownGainOne, other: .reportWarningUnknownGainOther)
            + note("valuationUnavailable", one: .reportWarningMissingPriceOne, other: .reportWarningMissingPriceOther)
    }

    static func card(
        _ label: NativeTextKey, _ value: NativeReportText, _ tone: NativeReportTone = .plain, detail: Cell? = nil
    ) -> NativeReportCard {
        NativeReportCard(label: .words(label), value: Cell(value, tone: tone), detail: detail)
    }

    static func bar(_ label: NativeReportText, _ value: Double, _ code: String) -> NativeReportBar {
        NativeReportBar(label: label, value: value, amount: .money(value, code))
    }

    /// One allocation bucket: a label with its current value and invested amount.
    struct Bucket {
        let label: NativeReportText
        var value: Double
        var invested: Double
    }

    /// What the portfolio holds per asset class: from its last snapshot, or from the holdings
    /// when there is none.
    static func assetClassBuckets(latest: WireValue?, breakdown: [WireValue]) -> [Bucket] {
        if latest.isTruthy {
            func amount(_ key: String) -> Double { latest[key].isNullish ? 0 : latest[key].n }
            // `cash_value` is every other class together; the money in it is what is left of the
            // snapshot's total.
            let rest = amount("cash_value")
            let restInvested = ReportFormat.decimalSum(
                [amount("invested")] + ["stocks_etfs_invested", "crypto_invested", "metals_invested"].map { -amount($0) })
            return [
                Bucket(
                    label: .words(.reportAssetClassStocksAndEtfs), value: amount("stocks_etfs_value"),
                    invested: amount("stocks_etfs_invested")),
                Bucket(label: .words(.performanceCrypto), value: amount("crypto_value"), invested: amount("crypto_invested")),
                Bucket(label: .words(.performanceMetals), value: amount("metals_value"), invested: amount("metals_invested")),
                Bucket(
                    label: .words(.reportAssetClassRest), value: rest, invested: rest > 0 ? max(restInvested, 0) : 0),
            ].filter { $0.value > 0 || $0.invested > 0 }
        }
        var order: [String] = []
        var grouped: [String: Bucket] = [:]
        for investment in breakdown where !investment["valuationUnavailable"].isTruthy {
            let assetClass = investment["assetClass"].s
            if grouped[assetClass] == nil {
                order.append(assetClass)
                grouped[assetClass] = Bucket(label: ReportFormat.assetClass(assetClass, isPlural: true), value: 0, invested: 0)
            }
            grouped[assetClass]?.value += investment["currentValue"].n
            grouped[assetClass]?.invested += investment["totalInvested"].n
        }
        return order.compactMap { grouped[$0] }
    }
}

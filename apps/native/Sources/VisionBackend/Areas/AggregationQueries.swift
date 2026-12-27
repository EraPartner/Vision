import Foundation
import VisionNativeCore

/// The query parsing and row plumbing the P20 aggregation reads share: the
/// `routes/aggregations.ts` query schemas (zod, root-level issues), the canonical exclusion
/// clauses of `lib/filterBuilder.ts` and the unconverted tally of `lib/unconvertedTally.ts`.
extension AggregationsArea {
    // MARK: - Query schemas

    /// Every value a query key carries, in request order: Express's `req.query` holds a
    /// scalar for one occurrence and an array for a repeated key.
    static func queryValues(_ request: InProcessRequest, _ name: String) -> [String] {
        request.queryItems.filter { $0.name == name }.map { $0.value ?? "" }
    }

    /// `idList` over `optionalValue`: absent or `""` is no exclusion; every element must be a
    /// valid int4 id (`validateIntArray`'s accept set), a bad one rejecting the whole request.
    static func idList(_ request: InProcessRequest, _ name: String, _ issues: inout [String]) -> [Int] {
        let values = queryValues(request, name)
        if values.isEmpty || values == [""] { return [] }
        var ids: [Int] = []
        for value in values {
            guard let id = RequestID.valid(.string(value)), let exact = Int(exactly: id) else {
                issues.append("\(name) contains invalid value: \(value)")
                return []
            }
            ids.append(exact)
        }
        return ids
    }

    /// `percentilesQuery`: every occurrence contributes one percentile (`Number`), the
    /// non-finite drop out, and an empty result falls back to the default bands.
    static func percentiles(_ request: InProcessRequest, _ name: String) -> [Double] {
        let values = queryValues(request, name)
        let parsed = values.compactMap { NumberText.fromString($0) }.filter { $0.isFinite }
        return parsed.isEmpty ? [10, 50, 90] : parsed
    }

    /// `pivotBucketQuery`: unknown or non-string values fall back to "monthly".
    static func bucket(_ request: InProcessRequest, _ name: String) -> String {
        let values = queryValues(request, name)
        return values.first == "yearly" ? "yearly" : "monthly"  // lint:allow string-literal-compare the bucket query's two fixed spellings
    }

    /// `singleQueryString`: nil when absent, one value, or the 400 issue on a repeated key.
    static func singleString(_ request: InProcessRequest, _ name: String, _ issues: inout [String]) -> String? {
        let values = queryValues(request, name)
        if values.isEmpty { return nil }
        if values.count > 1 {
            issues.append("\(name) must be a single value")
            return nil
        }
        return values[0]
    }

    /// `booleanQuery` (`parseBooleanQueryParam`): absent, empty or unrecognised uses the default.
    static func boolean(_ request: InProcessRequest, _ name: String, default defaultValue: Bool) -> Bool {
        QueryInput.boolean(request.query(name), default: defaultValue)
    }

    /// `clampedIntQuery` (`parseIntClamped`): a missing or unparseable value falls back, a
    /// parsed one is clamped to `[1, max]`.
    static func clampedInt(_ request: InProcessRequest, _ name: String, max: Double, fallback: Double) -> Int {
        IntegralDouble.clamped(request.query(name), max: max, fallback: fallback).intValue
    }

    /// `parseAggregationDateRange` (`lib/aggregationDateRange.ts`): the retired `start`/`end`
    /// aliases reject, both bounds must be real `YYYY-MM-DD` days, and the start may not lie
    /// after the end. The whole route shares one issue list, joined `"; "` as `parseInput` does.
    static func dateRange(_ request: InProcessRequest, _ issues: inout [String]) -> (startDate: String?, endDate: String?) {
        if !queryValues(request, "start").isEmpty || !queryValues(request, "end").isEmpty {
            issues.append("Use \"start_date\" and \"end_date\"; \"start\" and \"end\" are no longer supported")
        }
        func ymd(_ name: String) -> String? {
            let values = queryValues(request, name)
            guard let raw = values.first else { return nil }
            // A repeated key arrives as an array, which the regex would otherwise accept
            // through string coercion.
            guard values.count == 1, TransactionsArea.isYmdShape(raw) || raw.isEmpty else {
                if !raw.isEmpty || values.count > 1 { issues.append("\(name) must be in YYYY-MM-DD format") }
                return nil
            }
            guard !raw.isEmpty else { return nil }
            guard (try? CalendarDays.epochDay(raw)) != nil else {
                issues.append("\(name) is not a valid date")
                return nil
            }
            return raw
        }
        let startDate = ymd("start_date")
        let endDate = ymd("end_date")
        if let startDate, let endDate,
            endDate.utf16.lexicographicallyPrecedes(startDate.utf16)
        {
            issues.append("start_date must not be after end_date")
        }
        return (startDate, endDate)
    }

    /// The joined issue list of a route's query parse, as `parseInput` answers it.
    static func queryIssues(_ issues: [String]) throws {
        guard issues.isEmpty else { throw BackendHTTPError.validation(issues.joined(separator: "; ")) }
    }

    // MARK: - Exclusion clauses

    /// `exclusionClauses` of `lib/filterBuilder.ts`: a selected category excludes its direct
    /// assignments and every descendant (`NOT EXISTS` keeps uncategorised rows), a selected
    /// recipient excludes its whole primary group, also when the selected one was merged into
    /// another since (A10-8; the trailing `-1` keeps recipient-less rows). The joins are
    /// conditional: only a predicate needs `r`/`pr`.
    struct ExclusionClauses {
        let joins: String
        let whereClause: String
        let active: Bool

        /// The filtered table, named by its alias.
        enum Table: String {
            case ledger = "t"
            case planned = "pt"
        }

        static func build(
            excludedCategoryIds: [Int], excludedRecipientIds: [Int], table: Table = .ledger
        ) -> ExclusionClauses {
            let alias = table.rawValue
            var clauses: [String] = []
            if !excludedCategoryIds.isEmpty {
                let ids = excludedCategoryIds.map(String.init).joined(separator: ", ")
                // Only a transaction can say that it has no category; a planned payment cannot.
                let payees = "COALESCE(r.default_category_id, pr.default_category_id)"
                let category = table == .ledger ? "CASE WHEN t.category_is_none = 0 THEN \(payees) END" : payees
                clauses.append(
                    """
                    NOT EXISTS (SELECT 1 FROM category_ancestors excluded
                        WHERE excluded.category_id = COALESCE(\(alias).category_id, \(category))
                          AND excluded.ancestor_id IN (\(ids)))
                    """)
            }
            if !excludedRecipientIds.isEmpty {
                let ids = excludedRecipientIds.map(String.init).joined(separator: ", ")
                clauses.append(
                    """
                    COALESCE(r.primary_recipient_id, \(alias).recipient_id, -1) NOT IN (
                        SELECT COALESCE(primary_recipient_id, id) FROM recipients WHERE id IN (\(ids)))
                    """)
            }
            let active = !clauses.isEmpty
            return ExclusionClauses(
                joins: active ? "LEFT JOIN recipients r ON \(alias).recipient_id = r.id\nLEFT JOIN recipients pr ON r.primary_recipient_id = pr.id" : "",
                whereClause: active ? "AND " + clauses.joined(separator: " AND ") : "",
                active: active)
        }
    }

    /// `exclusions` with everything their ids cover by `ExclusionClauses`, for the rows the
    /// client filters itself: Home's recent transactions and category chart (A10-9).
    static func covering(_ exclusions: InsightExclusions, _ session: BackendSession) throws -> InsightExclusions {
        func ids(_ sql: String, _ selected: [Int]) throws -> [Int] {
            guard !selected.isEmpty else { return [] }
            return try session.rows(sql, [.text(WireValue.array(selected.map { WireValue.int($0) }).jsonText)])
                .map { try $0.integerId("id") }
        }
        let categories = try ids(
            "SELECT category_id AS id FROM category_ancestors WHERE ancestor_id IN (SELECT value FROM json_each(?))",
            exclusions.categoryIds.map(\.rawValue))
        let recipients = try ids(
            """
            SELECT id FROM recipients WHERE COALESCE(primary_recipient_id, id) IN (
                SELECT COALESCE(primary_recipient_id, id) FROM recipients WHERE id IN (SELECT value FROM json_each(?)))
            """,
            exclusions.recipientIds.map(\.rawValue))
        return exclusions.covering(
            categoryIds: categories.map { CategoryID(rawValue: $0) },
            recipientIds: recipients.map { RecipientID(rawValue: $0) })
    }

    // MARK: - The unconverted tally

    /// `UnconvertedTally`: how many source records a missing stored rate left out, and in
    /// which currencies (empty means EUR).
    struct UnconvertedTally {
        var count = 0
        var currencies: Set<String> = []

        /// `noteUnconverted`.
        mutating func note(_ currency: String?, _ count: Int = 1) {
            self.count += count
            let code = TextWhitespace.trim((currency ?? "").uppercased())
            currencies.insert(code.isEmpty ? "EUR" : code)
        }

        /// `unconvertedFields`: the additive `unconverted_count` and sorted
        /// `unconverted_currencies` response fields.
        func fields(_ object: inout WireObject) {
            object["unconverted_count"] = .int(count)
            object["unconverted_currencies"] = .array(currencies.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }.map(WireValue.string))
        }
    }

    /// An aggregation's value and the rows left out of it for want of a stored rate.
    struct Tallied<Value: Codable & Equatable & Sendable>: Sendable {
        let value: Value
        let tally: UnconvertedTally
        /// The fields the wire form leaves out when they have no value.
        var omitting: Set<String> = []

        var json: WireObject {
            get throws {
                guard var data = WireValue(try JSONValue.wire(value, omitting: omitting)).objectValue else {
                    return WireObject()
                }
                tally.fields(&data)
                return data
            }
        }
    }

    // MARK: - Row conversion

    /// One grouped row the aggregation reads convert: a signed amount in a currency observed
    /// on a day, standing for `count` source records, with the identity columns the pivots and
    /// insights group by.
    struct ConvertibleRow {
        var amount: Double
        var currency: String
        var date: String
        var count: Int = 1
        var entityId: Int = 0  // lint:allow raw-id a pivot row's grouping key, not a stored entity id
        var label: String = ""
        /// `amount_eur` after conversion; nil when no stored rate converts the amount.
        var amountEur: Double?
        /// `used_fallback_rate`: the historical index had no rate for the row's day, and the
        /// latest stored rate converted it instead.
        var usedFallbackRate = false
    }

    /// `convertRowsToEur` with `useHistoricalRatesByDate` and `partitionConvertedRows`: each
    /// row converts at its own day's rate (the stored rate of that day or before, else the
    /// latest stored rate), a row without a stored rate is left out and tallied.
    static func convert(
        _ session: BackendSession, rows: [ConvertibleRow], target: String, tally: inout UnconvertedTally
    ) throws -> [ConvertibleRow] {
        let converter = try RateConverter(
            session, target: target, currencies: rows.map { $0.currency })
        var converted: [ConvertibleRow] = []
        for row in rows {
            var next = row
            next.amountEur = converter.convert(row.amount, from: row.currency, on: row.date)
            next.usedFallbackRate = next.amountEur != nil && !hasHistoricalRate(converter, row.currency, row.date)
            if next.amountEur == nil { tally.note(row.currency, row.count) }
            converted.append(next)
        }
        return converted
    }

    /// Whether the historical index itself carries the row's day for both sides of the
    /// conversion: `fromResolved.fellBack || toResolved.fellBack`, so a reporting currency
    /// that converted at its latest rate is disclosed too (Astra audit-102 #44).
    private static func hasHistoricalRate(_ converter: RateConverter, _ currency: String, _ day: String) -> Bool {
        let from = AccountsArea.storedCurrencyCode(currency)
        if from == converter.target { return true }
        return [from, converter.target].allSatisfy { side in
            side == "EUR" || PricesArea.findRate(converter.index, side, day) != nil  // lint:allow string-literal-compare the fixed base currency of the FX index
        }
    }

    /// `roundMoney(value)`: the cents rounding of `lib/money.ts`, from a double.
    static func roundMoney(_ value: Double) throws -> Double {
        DecimalMoney.roundMoney(try PrecisionDecimal(value))
    }
}

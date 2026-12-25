import Foundation
import VisionNativeCore

/// The recurring-pattern detector's answer as the planned screen reads it.
struct RecurringPatternsAnswer: Decodable, Equatable {
    let patterns: [PlannedRecurringPattern]
}

/// `routes/info/statistics.ts`'s three metadata the Import screen reads: the adapter registry
/// (`listAdapters`), the account labels (`infoRepository.getBanks`) and the recurring-pattern
/// detector (`services/recurringDetectionService.ts`).
enum InfoArea {
    /// A JSON number printed as JavaScript prints it, for the route answer's figures.
    static func number(_ value: Double) -> JSONValue { WireValue.number(value).envelopeValue }

    /// `assertOptionalId`'s `account_id` query key.
    private static let accountFilterKey = "account_id"

    // MARK: - Register

    static func register(
        _ backend: inout InProcessBackend, database: BackendDatabase, caches: BackendResponseCaches? = nil
    ) {
        backend.serve(OpenAPIOperations.GetSupportedAdapters.self) { request in
            try await database.run { session in try InfoArea.supportedAdapters(session, request: request) }
        }
        backend.serve(OpenAPIOperations.GetInfoBanks.self) { request in
            try await database.run { session in try InfoArea.banks(session, request: request) }
        }
        backend.serve(OpenAPIOperations.GetRecurringPatterns.self) { request in
            try await database.run { session in
                try InfoArea.recurringPatterns(session, request: request, caches: caches)
            }
        }
        backend.serve(OpenAPIOperations.GetTransactionCount.self) { request in
            try await database.run { session in try InfoArea.transactionCount(session, request: request) }
        }
        backend.serve(OpenAPIOperations.GetDeductionCandidates.self) { request in
            try await database.run { session in
                try DeductionCandidates.deductionCandidates(session, request: request)
            }
        }
        backend.serve(OpenAPIOperations.GetPortfolioPerformanceByBroker.self) { request in
            try await database.run { session in try InfoArea.brokerPerformance(session, request: request) }
        }
    }

    // MARK: - The routes

    /// `GET /supported-adapters`: `{ key, name }` for every registered adapter but `generic`,
    /// in registry order.
    static func supportedAdapters(
        _ session: BackendSession, request: InProcessRequest
    ) throws -> Answer<OpenAPIOperations.GetSupportedAdapters.Response> {
        try supportedAdapters(session)
    }

    /// The adapter list over no options (ADR-276): the native service needs no request
    /// value; the parity envelope keeps the route shape above.
    static func supportedAdapters(_ session: BackendSession) throws
        -> Answer<OpenAPIOperations.GetSupportedAdapters.Response>
    {
        let items = BankAdapters.Bank.allCases.map { bank in
            OpenAPIOperations.GetSupportedAdapters.Response.ItemsItem(key: bank.rawValue, name: bank.displayName)
        }
        return Answer(.init(items: items, total: items.count), omitting: ["adapterClass", "adapter_class"])
    }

    /// `GET /banks`: account names with at least one active transaction (the `info_get_banks`
    /// query), `a.name` ascending.
    static func banks(_ session: BackendSession, request: InProcessRequest) throws
        -> Answer<OpenAPIOperations.GetInfoBanks.Response>
    {
        try banks(session)
    }

    /// The bank labels over no options (ADR-276): the native service needs no request value;
    /// the parity envelope keeps the route shape above.
    static func banks(_ session: BackendSession) throws -> Answer<OpenAPIOperations.GetInfoBanks.Response> {
        let rows = try session.rows(
            "select \"a\".\"name\" as \"bank_account\" from \"accounts\" as \"a\" where \"a\".\"id\" in"
                + " (select \"t\".\"account_id\" from \"transactions\" as \"t\" where \"t\".\"is_active\" = ?"
                + " and \"t\".\"account_id\" is not null) order by \"a\".\"name\"",
            [.integer(1)])
        let items = try rows.map { try $0.text("bank_account") }
        return Answer(.init(items: items, total: items.count))
    }

    // MARK: - The broker performance series

    /// `z.iso.date`: a strict `YYYY-MM-DD` calendar day (a real one — February 31st fails).
    static func isCalendarYmd(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard bytes.count == 10, bytes[4] == 45, bytes[7] == 45,
            [0, 1, 2, 3, 5, 6, 8, 9].allSatisfy({ (48...57).contains(bytes[$0]) })
        else { return false }
        let year = 1000 * Int(bytes[0] - 48) + 100 * Int(bytes[1] - 48)
            + 10 * Int(bytes[2] - 48) + Int(bytes[3] - 48)
        let month = 10 * Int(bytes[5] - 48) + Int(bytes[6] - 48)
        let day = 10 * Int(bytes[8] - 48) + Int(bytes[9] - 48)
        guard (1...12).contains(month), day >= 1 else { return false }
        let leap = year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)
        let monthDays = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        return day <= monthDays[month - 1]
    }

    /// `GET /portfolio-performance/by-broker`: the stored broker snapshot series.
    static func brokerPerformance(_ session: BackendSession, request: InProcessRequest) throws
        -> Answer<PortfolioBrokerPerformance>
    {
        func single(_ name: String, _ issues: inout [String]) -> String? {
            let values = request.queryItems.filter { $0.name == name }.map { $0.value ?? "" }
            if values.count > 1 {
                issues.append("\(name) must be a single value")
                return nil
            }
            return values.first
        }
        var issues: [String] = []
        let currencyRaw = single("currency", &issues)
        let targetRaw = single("target_currency", &issues)
        let fromRaw = single("from", &issues)
        let toRaw = single("to", &issues)
        guard issues.isEmpty else {
            throw BackendHTTPError.validation(issues[0])
        }
        // `normalizeTargetCurrency`: absent or empty is EUR; otherwise the trimmed
        // uppercase text when it is a code, else EUR.
        var target = "EUR"
        if let raw = currencyRaw ?? targetRaw, !raw.isEmpty {
            let text = raw.uppercased().trimmingCharacters(in: .whitespaces)
            if let code = CurrencyCode(rawValue: text) { target = code.rawValue }
        }
        func dateParam(_ raw: String?, _ name: String) throws -> String? {
            guard let raw, !raw.isEmpty else { return nil }
            guard isCalendarYmd(raw) else {
                throw BackendHTTPError.validation("\(name) must be a YYYY-MM-DD date")
            }
            return raw
        }
        return try brokerPerformance(
            session, target: target,
            from: try dateParam(fromRaw, "from"), to: try dateParam(toRaw, "to"))
    }

    /// The broker performance over typed options (ADR-276): the native service passes the
    /// target currency and the optional bounds directly; the parity envelope keeps the query
    /// parse above.
    static func brokerPerformance(_ session: BackendSession, target: String, from: String?, to: String?) throws  // lint:allow raw-currency the normalized target currency of the route
        -> Answer<PortfolioBrokerPerformance>
    {
        let startDate = from ?? "2000-01-01"
        let endDate = to ?? session.today()
        let rows = try session.rows(
            """
            SELECT snapshot_date, currency, account_key, account_id, account_name, value,
                   invested, gain_loss, computed_at
              FROM portfolio_broker_snapshots
             WHERE currency = ? AND snapshot_date >= ? AND snapshot_date <= ?
             ORDER BY snapshot_date ASC, account_key ASC
            """,
            [.text(target), .text(startDate), .text(endDate)])
        var dates: [String] = []
        var seriesKeys: [String] = []
        var series: [PortfolioBrokerSeries] = []
        var mapped: [PortfolioBrokerRow] = []
        for row in rows {
            let date = String(try row.text("snapshot_date").prefix(10))
            if !dates.contains(date) { dates.append(date) }
            let accountKey = try row.text("account_key")
            // A JavaScript Map keeps each key's first position and its last value.
            let entryId = (try row.optionalInt64("account_id")).flatMap { Int(exactly: $0) }
            let entry = PortfolioBrokerSeries(
                accountKey: accountKey, accountId: entryId.map { AccountID(rawValue: $0) },
                accountName: try row.text("account_name"), assignment: entryId == nil ? .unassigned : .account)
            if let position = seriesKeys.firstIndex(of: accountKey) {
                series[position] = entry
            } else {
                seriesKeys.append(accountKey)
                series.append(entry)
            }
            mapped.append(
                PortfolioBrokerRow(
                    date: date, currency: try ScreenValue.currency(try row.text("currency")), accountKey: accountKey,
                    accountId: entry.accountId, accountName: entry.accountName, assignment: entry.assignment,
                    value: try ScreenValue.decimal(NumberText.fromString(try row.text("value"))),
                    invested: try ScreenValue.decimal(NumberText.fromString(try row.text("invested"))),
                    gainLoss: try ScreenValue.decimal(NumberText.fromString(try row.text("gain_loss"))),
                    // `Date#toISOString()`: the stored instant cut to milliseconds.
                    computedAt: try SQLRow.isoMilliseconds(fromCanonical: row.text("computed_at"))
                        ?? row.text("computed_at")))
        }
        return Answer(
            PortfolioBrokerPerformance(
                currency: try ScreenValue.currency(target), startDate: startDate, endDate: endDate, dates: dates,
                series: series, rows: mapped))
    }

    /// `GET /transaction-count`: one `count(*)` over the active transactions, with the
    /// optional exact-FK account filter of ADR-088. `assertOptionalId`: absent or empty means
    /// no filter, a repeated key is Express's array and fails `validateId`, and anything but
    /// an ASCII-digit string (or number) from 1 to 2147483647 is the bare-message 400
    /// `account_id must be a positive integer`.
    static func transactionCount(
        _ session: BackendSession, request: InProcessRequest
    ) throws -> Answer<TransactionCount> {
        let values = request.queryItems.filter { $0.name == Self.accountFilterKey }.map { $0.value ?? "" }
        var account: Int? = nil
        if values.count > 1 {
            throw BackendHTTPError.validation("account_id must be a positive integer")
        }
        if let raw = values.first, !raw.isEmpty {
            guard let id = RequestID.valid(.string(raw)) else {
                throw BackendHTTPError.validation("account_id must be a positive integer")
            }
            account = Int(id)
        }
        return try transactionCount(session, account: account)
    }

    /// The count over the typed optional account filter (ADR-276): the native service passes
    /// the value directly; the parity envelope keeps the query parse above.
    static func transactionCount(_ session: BackendSession, account: Int?) throws -> Answer<TransactionCount> {
        let rows: [SQLRow]
        if let account {
            rows = try session.rows(
                "select CAST(count(*) AS TEXT) as \"count\" from \"transactions\""
                    + " where \"is_active\" = ? and \"account_id\" = ?",
                [.integer(1), .integer(Int64(account))])
        } else {
            rows = try session.rows(
                "select CAST(count(*) AS TEXT) as \"count\" from \"transactions\""
                    + " where \"is_active\" = ?",
                [.integer(1)])
        }
        struct MissingCountRow: Error {}
        guard let first = rows.first, let text = try first.optionalText("count") else {
            throw MissingCountRow()
        }
        return Answer(TransactionCount(count: try ScreenValue.integer(NumberText.fromString(text))))
    }

    struct TransactionCount: Codable, Equatable {
        let count: Int

        private enum CodingKeys: String, CodingKey { case count = "total_transactions" }
    }

    // MARK: - The recurring-pattern detection

    /// One candidate row of `detectRecurringPatterns`' query (`recurringCandidateRowSchema`):
    /// the date is the stored calendar day, the amount its canonical text.
    struct Candidate: Sendable {
        let id: Int
        let date: String?
        let amountText: String
        let currency: String?
        let accountId: AccountID?
        let bankAccount: String?
        let recipientId: RecipientID
        let recipientName: String?
        let effectiveCategoryId: CategoryID?
        let categoryName: String?
    }

    /// One detected pattern: a payee and a flow direction with a regular interval.
    struct RecurringPattern: Sendable {
        let recipientId: RecipientID
        let recipientName: String
        let income: Bool
        let detectedPattern: String
        let intervalDays: Int
        let consistency: Int
        let occurrences: Int
        let averageAmount: Double
        let latestAmount: Double
        let currency: String
        let categoryId: CategoryID?
        let categoryName: String?
        let bankAccount: String?
        let accountId: AccountID?
        let firstSeen: String?
        let lastSeen: String
        let predictedNext: String
        let amountChanges: [AmountChange]
        let isAlreadyPlanned: Bool
        let confidence: Int

        /// The pattern as the planned screen holds it.
        func screenValue() throws -> PlannedRecurringPattern {
            PlannedRecurringPattern(
                recipientId: recipientId, recipientName: recipientName, direction: income ? .income : .expense,
                detectedPattern: detectedPattern, intervalDays: intervalDays, occurrences: occurrences,
                latestAmount: try ScreenValue.decimal(latestAmount), currency: try ScreenValue.currency(currency),
                categoryId: categoryId, categoryName: categoryName, accountId: accountId, predictedNext: predictedNext,
                amountChanges: try amountChanges.map { try $0.screenValue() }, isAlreadyPlanned: isAlreadyPlanned,
                confidence: Decimal(confidence))
        }

        var json: JSONValue {
            .object([
                "recipientId": .int(recipientId.rawValue),
                "recipientName": .string(recipientName),
                "direction": .string(income ? "income" : "expense"),
                "detectedPattern": .string(detectedPattern),
                "intervalDays": .int(intervalDays),
                "consistency": .int(consistency),
                "occurrences": .int(occurrences),
                "averageAmount": number(averageAmount),
                "latestAmount": number(latestAmount),
                "currency": .string(currency),
                "categoryId": categoryId.map { JSONValue.int($0.rawValue) } ?? .null,
                "categoryName": categoryName.map { JSONValue.string($0) } ?? .null,
                "bankAccount": bankAccount.map { JSONValue.string($0) } ?? .null,
                "accountId": accountId.map { JSONValue.int($0.rawValue) } ?? .null,
                "firstSeen": firstSeen.map { JSONValue.string($0) } ?? .null,
                "lastSeen": .string(lastSeen),
                "predictedNext": .string(predictedNext),
                "amountChanges": .array(amountChanges.map { $0.json }),
                "isAlreadyPlanned": .bool(isAlreadyPlanned),
                "confidence": .int(confidence),
            ])
        }
    }

    /// One detected amount change of `detectAmountChanges`.
    struct AmountChange: Sendable {
        let date: String
        let previousAmount: Double
        let newAmount: Double
        let percentChange: Double
        let increased: Bool

        func screenValue() throws -> PlannedRecurringPattern.AmountChange {
            .init(
                date: date, previousAmount: try ScreenValue.decimal(previousAmount),
                newAmount: try ScreenValue.decimal(newAmount), percentChange: try ScreenValue.decimal(percentChange),
                direction: increased ? .increased : .decreased)
        }

        var json: JSONValue {
            .object([
                "date": .string(date),
                "previousAmount": number(previousAmount),
                "newAmount": number(newAmount),
                "percentChange": number(percentChange),
                "direction": .string(increased ? "increased" : "decreased"),
            ])
        }
    }

    /// The `INTERVAL_PATTERNS` table of `detectInterval`.
    static let intervalPatterns: [(name: String, days: Double, tolerance: Double)] = [
        ("weekly", 7, 2), ("biweekly", 14, 3), ("monthly", 30, 5), ("quarterly", 91, 10),
        ("yearly", 365, 20),
    ]

    /// `GET /recurring-patterns` with the route's intentional graceful degradation: a failed
    /// detection answers the successful empty result, so the screen stays usable.
    static func recurringPatterns(
        _ session: BackendSession, request: InProcessRequest, caches: BackendResponseCaches? = nil
    ) throws -> Answer<RecurringPatternsAnswer> {
        try recurringPatterns(session, caches: caches)
    }

    /// The typed read (ADR-276): the detector needs no request value.
    static func recurringPatterns(_ session: BackendSession, caches: BackendResponseCaches? = nil) throws
        -> Answer<RecurringPatternsAnswer>
    {
        let patterns: [RecurringPattern]
        do { patterns = try detectRecurringPatterns(session, caches: caches) } catch { patterns = [] }
        return Answer(
            value: RecurringPatternsAnswer(patterns: try patterns.map { try $0.screenValue() }),
            data: .object(["patterns": .array(patterns.map(\.json)), "total": .int(patterns.count)]))
    }

    /// `detectRecurringPatterns`: groups the last three years of transactions by resolved
    /// recipient, currency and flow direction, detects the interval cadence, and answers the
    /// patterns. Transfers count only when the user counts them everywhere, and a series that
    /// stopped is no pattern. Swift only: Bun mixes the currencies and keeps both.
    static func detectRecurringPatterns(
        _ session: BackendSession, caches: BackendResponseCaches? = nil
    ) throws -> [RecurringPattern] {
        let detect = { () throws -> [RecurringPattern] in
            let today = session.today()
            let includeTransfers = try InsightsArea.settingIncludeTransfers(session)
            // The compiled Kysely query: one big join, the effective category as the canonical
            // three-level resolution, bounded by `sub_interval(today(), '3 years')`.
            let rows = try session.rows(
                """
                select "t"."id", "t"."date", "t"."amount", "t"."currency", "t"."memo", "t"."account_id",
                       "acct"."name" as "bank_account",
                       coalesce("r"."primary_recipient_id", "t"."recipient_id") as "recipient_id",
                       coalesce("pr"."name", "r"."name") as "recipient_name",
                       coalesce("t"."category_id", "r"."default_category_id", "pr"."default_category_id") as "effective_category_id",
                       "c"."path_name" as "category_name"
                from "transactions" as "t"
                left join "accounts" as "acct" on "t"."account_id" = "acct"."id"
                left join "recipients" as "r" on "t"."recipient_id" = "r"."id"
                left join "recipients" as "pr" on "r"."primary_recipient_id" = "pr"."id"
                left join "categories" as "c" on coalesce("t"."category_id", "r"."default_category_id", "pr"."default_category_id") = "c"."id"
                where "t"."is_active" = ? and "t"."recipient_id" is not null and "t"."date" >= sub_interval(today(), '3 years')
                  \(includeTransfers ? "" : #"and "t"."is_transfer" = 0"#)
                order by coalesce("r"."primary_recipient_id", "t"."recipient_id"), "t"."date"
                """,
                [.integer(1)])
            let candidates: [Candidate] = try rows.map { row in
                Candidate(
                    id: Int(try row.int64("id")),
                    date: try row.optionalText("date"),
                    amountText: try row.text("amount"),
                    currency: try row.optionalText("currency"),
                    accountId: try row.optionalInt64("account_id").map { AccountID(rawValue: Int($0)) },
                    bankAccount: try row.optionalText("bank_account"),
                    recipientId: RecipientID(rawValue: Int(try row.int64("recipient_id"))),
                    recipientName: try row.optionalText("recipient_name"),
                    effectiveCategoryId: try row.optionalInt64("effective_category_id").map { CategoryID(rawValue: Int($0)) },
                    categoryName: try row.optionalText("category_name"))
            }

            // Group by recipient, currency AND flow direction, in first-seen order.
            struct Group: Sendable {
                var recipient: RecipientID
                var recipientName: String
                var income: Bool
                var transactions: [Candidate]
            }
            var groups: [String: Group] = [:]
            var groupOrder: [String] = []
            for candidate in candidates {
                let amount = (try? DecimalMoney.numericColumn(candidate.amountText)) ?? nil ?? 0
                let income = amount >= 0
                let key = "\(candidate.recipientId.rawValue):\(candidate.currency ?? "EUR"):\(income ? "income" : "expense")"
                if groups[key] == nil {
                    groups[key] = Group(
                        recipient: candidate.recipientId,
                        recipientName: candidate.recipientName ?? "Unknown",
                        income: income, transactions: [])
                    groupOrder.append(key)
                }
                groups[key]?.transactions.append(candidate)
            }

            // The planned-recipient probe: which recipients an open planned payment already covers.
            var plannedIds = Set<RecipientID>()
            let existsRows = try session.rows(
                "SELECT EXISTS (SELECT 1 FROM sqlite_schema WHERE type = 'table'"
                    + " AND name = 'planned_transactions') AS \"exists::bool\"")
            let plannedTableExists = existsRows.first.map { (try? $0.int64("exists::bool")) ?? 0 } == 1
            var uniqueIds: [RecipientID] = []
            for key in groupOrder {
                if let id = groups[key]?.recipient, !uniqueIds.contains(id) { uniqueIds.append(id) }
            }
            if plannedTableExists, !uniqueIds.isEmpty {
                let plannedRows = try session.rows(
                    """
                    select distinct coalesce("r"."primary_recipient_id", "pt"."recipient_id") as "recipient_id"
                    from "planned_transactions" as "pt"
                    left join "recipients" as "r" on "pt"."recipient_id" = "r"."id"
                    where COALESCE(r.primary_recipient_id, pt.recipient_id) IN (SELECT value FROM json_each(?))
                      and "pt"."is_active" = ? and "pt"."is_executed" = 0
                    """,
                    [.text(WireValue.array(uniqueIds.map { .int($0.rawValue) }).jsonText), .integer(1)])
                for row in plannedRows {
                    plannedIds.insert(RecipientID(rawValue: Int(try row.int64("recipient_id"))))
                }
            }

            var patterns: [RecurringPattern] = []
            for key in groupOrder {
                guard let group = groups[key] else { continue }
                let txns = group.transactions
                guard txns.count >= 3, let first = txns.first, let latest = txns.last else { continue }

                // The intervals between consecutive transactions, in days, positive only.
                var intervals: [Double] = []
                for pair in zip(txns, txns.dropFirst()) {
                    let distance = (try? CalendarDays.difference(from: pair.0.date ?? "", to: pair.1.date ?? "")) ?? 0
                    if distance > 0 { intervals.append(Double(distance)) }
                }
                guard intervals.count >= 2 else { continue }
                guard let detected = detectInterval(intervals) else { continue }

                // The amounts as decimals: the average then, the latest amount, in half-even.
                let amounts = try txns.map { try PrecisionDecimal($0.amountText).abs }
                let average = DecimalMoney.roundMoney(
                    try DecimalMoney.addAll(amounts).dividedBy(PrecisionDecimal(Double(amounts.count))))
                let latestAmount = DecimalMoney.roundMoney(try PrecisionDecimal(latest.amountText).abs)
                let currency = first.currency ?? "EUR"

                let amountChanges = detectAmountChanges(txns)
                guard let lastSeen = latest.date else { continue }
                // A payment that stayed away twice has stopped.
                if try CalendarDays.difference(from: lastSeen, to: today) > 2 * detected.medianDays + 5 { continue }
                let next = try expectedNext(after: lastSeen, detected, dates: txns.compactMap(\.date))

                let confidence: Int = Int(min(100, NumberText.round(
                    Double(detected.consistency) * 0.5
                        + (min(Double(txns.count), 12) / 12) * 30
                        + (amountChanges.isEmpty ? 20 : 10))))
                patterns.append(
                    RecurringPattern(
                        recipientId: group.recipient, recipientName: group.recipientName, income: group.income,
                        detectedPattern: detected.pattern, intervalDays: detected.medianDays,
                        consistency: detected.consistency, occurrences: txns.count, averageAmount: average,
                        latestAmount: latestAmount, currency: currency, categoryId: latest.effectiveCategoryId,
                        categoryName: latest.categoryName, bankAccount: latest.bankAccount, accountId: latest.accountId,
                        firstSeen: first.date, lastSeen: lastSeen, predictedNext: next, amountChanges: amountChanges,
                        isAlreadyPlanned: plannedIds.contains(group.recipient), confidence: confidence))
            }

            // `patterns.sort((a, b) => b.confidence - a.confidence)`: a stable descending sort.
            return Array(
                patterns
                    .enumerated()
                    .sorted { a, b in
                        a.element.confidence == b.element.confidence
                            ? a.offset < b.offset : a.element.confidence > b.element.confidence
                    }
                    .map { $0.element })
        }
        guard let caches else { return try detect() }
        return try caches.recurringPatterns.resolve(
            key: "patterns", ttlMs: 180_000,
            nowMs: session.currentInstant().ms, stamp: session.connectionStamp(), detect)
    }

    /// The day the series is expected next. A monthly, quarterly or yearly payment keeps its usual
    /// day of the month, so it is that day nearest to one interval after the last payment, and the
    /// day of the last payment once the series moved to another day. Track plans it on this date.
    /// Swift only: Bun adds the number of days, which drifts.
    static func expectedNext(
        after lastSeen: String, _ detected: (pattern: String, medianDays: Int, consistency: Int), dates: [String]
    ) throws -> String {
        let plain = try CalendarDays.adding(detected.medianDays, to: lastSeen)
        let monthsPerPattern = ["monthly": 1, "quarterly": 3, "yearly": 12]
        guard let months = monthsPerPattern[detected.pattern] else { return plain }
        var counts: [Int: Int] = [:]
        for date in dates.suffix(12) { counts[try CalendarDays.parts(date).day, default: 0] += 1 }
        let lastDay = try CalendarDays.parts(lastSeen).day
        // The most frequent day; of several, that of the last payment, else the latest one.
        let usual = counts.max { ($0.value, $0.key == lastDay ? 1 : 0, $0.key) < ($1.value, $1.key == lastDay ? 1 : 0, $1.key) }
        var best = try Recurrence.addMonthsClamped(lastSeen, months)
        var distance = 8  // Within a week of the plain date: a weekend, a holiday, a short month.
        for offset in -1...1 {
            let candidate = try Recurrence.addMonthsClamped(lastSeen, months + offset, day: usual?.key)
            let away = abs(try CalendarDays.difference(from: plain, to: candidate))
            if away < distance { (best, distance) = (candidate, away) }
        }
        return best
    }

    /// `detectInterval`: the most likely recurrence pattern of a series of intervals. The
    /// route reads `pattern`, `medianDays` (`Math.round(medianInterval)`) and `consistency`;
    /// `avgDays` and `customIntervalDays` never reach the answer.
    static func detectInterval(_ intervals: [Double]) -> (pattern: String, medianDays: Int, consistency: Int)? {
        let average = intervals.reduce(0, +) / Double(intervals.count)
        // `median` of `lib/math.ts`: the middle value, or the mean of the two middle ones.
        let sorted = intervals.sorted()
        let mid = sorted.count / 2
        let median: Double = sorted.count % 2 == 1 ? sorted[mid] : (sorted[mid - 1] + sorted[mid]) / 2

        for pattern in intervalPatterns where abs(median - pattern.days) <= pattern.tolerance {
            let matching = intervals.filter { abs($0 - pattern.days) <= pattern.tolerance }
            let consistency = Double(matching.count) / Double(intervals.count)
            if consistency >= 0.6 {
                return (
                    pattern.name,
                    Int(NumberText.round(median)),
                    Int(NumberText.round(consistency * 100))
                )
            }
        }

        // The custom regular interval: a small coefficient of variation.
        let variance = intervals.reduce(0) { $0 + ($1 - average) * ($1 - average) } / Double(intervals.count)
        let standardDeviation = variance.squareRoot()
        let coefficient = standardDeviation / average
        if coefficient < 0.25 && average >= 5 {
            return (
                "custom",
                Int(NumberText.round(median)),
                Int(NumberText.round((1 - coefficient) * 100))
            )
        }
        return nil
    }

    /// `detectAmountChanges`: the last three consecutive pairs, reporting a change above 5 %.
    static func detectAmountChanges(_ transactions: [Candidate]) -> [AmountChange] {
        guard transactions.count >= 2 else { return [] }
        // The sort of the route: by date (both rows fail only on dates the corpus cannot
        // seed, which arrive as unparseable text and sort after everything else), then by id.
        // Three pairs need only the last four rows, so those are kept in order while each date
        // is read once (consolidated-95 #85).
        typealias Dated = (day: Int?, row: Candidate)
        func precedes(_ a: Dated, _ b: Dated) -> Bool {
            switch (a.day, b.day) {
            case (nil, nil): a.row.id < b.row.id
            case (nil, _): false
            case (_, nil): true
            case (let left?, let right?): left == right ? a.row.id < b.row.id : left < right
            }
        }
        var latest: [Dated] = []
        for row in transactions {
            let dated: Dated = (try? CalendarDays.epochDay(row.date ?? ""), row)
            if latest.count == 4, let earliest = latest.first, precedes(dated, earliest) { continue }
            latest.insert(dated, at: latest.lastIndex { !precedes(dated, $0) }.map { $0 + 1 } ?? 0)
            if latest.count > 4 { latest.removeFirst() }
        }
        var changes: [AmountChange] = []
        for (previous, current) in zip(latest.map(\.row), latest.dropFirst().map(\.row)) {
            guard let previousAmount = try? PrecisionDecimal(previous.amountText).abs.toNumber,
                previousAmount.isFinite, previousAmount != 0
            else { continue }
            guard let newAmount = try? PrecisionDecimal(current.amountText).abs.toNumber,
                newAmount.isFinite
            else { continue }
            let percentChange = ((newAmount - previousAmount) / previousAmount) * 100
            if abs(percentChange) > 5 {
                changes.append(
                    AmountChange(
                        date: (current.date ?? "") + "T00:00:00.000Z",
                        previousAmount: previousAmount,
                        newAmount: newAmount,
                        percentChange: NumberText.round(percentChange * 100) / 100,
                        increased: percentChange > 0))
            }
        }
        return changes
    }
}

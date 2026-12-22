import Foundation
import VisionNativeCore

/// The money helpers of `lib/money.ts` and the transaction shapers of
/// `services/aiChat/tools/expenses.ts`, shared by the tool domains.
enum AiToolSupport {
    /// `toDecimal`, with the tools' tolerant read: an unreadable value is zero.
    static func dec(_ text: String?) -> PrecisionDecimal {
        (try? PrecisionDecimal(text ?? "0")) ?? .zero
    }

    /// `toDecimal(number)`.
    static func dec(_ value: Double) -> PrecisionDecimal {
        (try? PrecisionDecimal(value)) ?? .zero
    }

    /// `roundToCents(v).toNumber()`.
    static func cents(_ value: PrecisionDecimal) -> Double {
        value.toDecimalPlaces(2, .halfEven).toNumber
    }

    /// `roundMoney(v)`: banker's rounding to 2 places, as a number.
    static func roundMoney(_ value: PrecisionDecimal) -> Double {
        value.toDecimalPlaces(2, .halfEven).toNumber
    }

    /// `addAll`.
    static func addAll(_ values: [Double]) -> PrecisionDecimal {
        var total = PrecisionDecimal.zero
        for value in values { total = total.plus(dec(value)) }
        return total
    }

    /// A `JSONValue` (the envelope's own type) as the `WireValue` the tools shape: the
    /// object keys in ascending order, the only order a dictionary can carry.
    static func js(_ value: JSONValue) -> WireValue {
        switch value {
        case .null: return .null
        case .bool(let flag): return .bool(flag)
        case .int(let value): return .int(value)
        case .double(let value): return .number(value)
        case .string(let text): return .string(text)
        case .array(let items): return .array(items.map(js))
        case .object(let fields):
            return .object(WireObject(fields.sorted { $0.key < $1.key }.map { ($0.key, js($0.value)) }))
        }
    }

    /// A number as the tool envelopes emit it: the JSON `Number` value.
    static func number(_ value: Double) -> WireValue {
        WireValue.number(value)
    }

    /// The label constants of the expense tools.
    static let uncategorisedLabel = "Uncategorised"
    static let unknownRecipientLabel = "Unknown"

    /// The expense tools' scan bound: `MAX_ROWS`.
    static let maxRows = 50_000

    /// `shapeTxnRow`: the standard transaction-row shape for list/table payloads.
    static func shapeTransaction(_ row: TransactionRow) -> WireValue {
        .object(WireObject([
            ("id", .int(row.id.rawValue)),
            ("date", .string(row.date)),
            ("amount", .number(cents(dec(row.amount)))),
            ("recipient", .string(row.recipientName ?? unknownRecipientLabel)),
            ("category", .string(row.categoryName ?? uncategorisedLabel)),
            ("memo", .string(row.memo ?? "")),
        ]))
    }

    /// `categoryLabel`.
    static func categoryLabel(_ row: TransactionRow) -> String {
        row.categoryName ?? uncategorisedLabel
    }

    /// `bucketKey`: `month` (default) → "YYYY-MM"; `quarter` → "YYYY-Qn".
    static func bucketKey(_ ymd: String, _ groupBy: String) -> String {
        let year = String(ymd.prefix(4))
        let month = Int(ymd.dropFirst(5).prefix(2)) ?? 1
        if groupBy == "quarter" {  // lint:allow string-literal-compare the tool groupBy literal
            return "\(year)-Q\(Int(ceil(Double(month) / 3)))"
        }
        return "\(year)-\(ymd.dropFirst(5).prefix(2))"
    }

    /// `transactionRepository.getAll` over the ported list engine, routed through the
    /// per-turn cache under the expenses' key.
    static func fetchTransactionsInRange(
        _ cache: AiChatTools.ToolCache?, _ session: BackendSession,
        from: String? = nil, to: String? = nil, limit: Int = maxRows,
        categoryId: Int? = nil, recipientId: Int? = nil  // lint:allow raw-id the tool model-emitted args, not a typed row
    ) throws -> [TransactionRow] {
        let key =
            "expenses:txn:\(from ?? ""):\(to ?? ""):\(limit):\(categoryId.map(String.init) ?? "*"):\(recipientId.map(String.init) ?? "*")"
        let page: @Sendable (BackendSession) throws -> [TransactionRow] = { session in
            try transactionPage(
                session, from: from, to: to, limit: limit, categoryId: categoryId,
                recipientId: recipientId, search: nil, uncategorised: false)
        }
        guard let cache else { return try page(session) }
        return try cache.memoize(key, page, session)
    }

    /// `transactionRepository.getAll({search, ...})` of `searchTransactions`.
    static func searchTransactions(
        _ session: BackendSession, search: String, from: String?, to: String?, limit: Int
    ) throws -> [TransactionRow] {
        try transactionPage(
            session, from: from, to: to, limit: limit, offset: 0, categoryId: nil,
            recipientId: nil, search: search, uncategorised: false)
    }

    /// `transactionRepository.getUncategorised({limit, offset})`.
    static func uncategorisedTransactions(_ session: BackendSession, limit: Int) throws -> [TransactionRow] {
        try transactionPage(
            session, from: nil, to: nil, limit: limit, offset: 0, categoryId: nil,
            recipientId: nil, search: nil, uncategorised: true)
    }

    /// The one query behind every transaction fetch: the ported list engine with the tool's
    /// filters, without the running balance.
    static func transactionPage(
        _ session: BackendSession, from: String?, to: String?, limit: Int, offset: Int = 0,
        categoryId: Int?, recipientId: Int?, search: String?, uncategorised: Bool  // lint:allow raw-id the tool model-emitted args, not a typed row
    ) throws -> [TransactionRow] {
        var query = TransactionsArea.ListQuery()
        query.filters.startDate = from
        query.filters.endDate = to
        query.filters.categoryId = categoryId.map { CategoryID(rawValue: $0) }
        query.filters.recipientId = recipientId.map { RecipientID(rawValue: $0) }
        query.filters.search = search
        query.limit = IntegralDouble(value: Double(limit))
        query.offset = IntegralDouble(value: Double(offset))
        query.uncategorised = uncategorised
        if uncategorised { return try TransactionsArea.uncategorisedWithCount(session, query).0 }
        // No tool reads the total or the tags (consolidated-95 #69).
        return try TransactionsArea.page(session, query)
    }

    /// The tool's door to the database: one `database.run` around the engine calls, the
    /// route handlers' own shape (the session never crosses an await).
    static func withSession<T: Sendable>(
        _ context: AiChatTools.Context, _ body: @Sendable (BackendSession) throws -> T
    ) async throws -> T {
        try await context.database.run(body)
    }

    /// `getAiDisplayCurrency` of `_financialMetrics.ts`: the shipped screens' display
    /// currency, EUR when the setting is missing or malformed.
    static func displayCurrency(_ cache: AiChatTools.ToolCache?, _ session: BackendSession) throws -> String {
        guard let cache else { return try readDisplayCurrency(session) }
        return try cache.memoize("settings:app_settings", { try readDisplayCurrency($0) }, session)
    }

    private static func readDisplayCurrency(_ session: BackendSession) throws -> String {
        let settings = try SettingsArea.get(session, key: "app_settings")
        let configured = settings.objectValue?["value"]?.objectValue?["defaultCurrency"]?.stringValue
        let currency = TextWhitespace.trim((configured ?? "").uppercased())
        guard !currency.isEmpty else { return "EUR" }
        return currency.allSatisfy { $0.isUppercase && $0.isLetter } && currency.count == 3 ? currency : "EUR"
    }

    /// `loadCanonicalCashflow` of the expense tools: the application's canonical monthly
    /// cash-flow calculation, bucketed by month or quarter.
    static func canonicalCashflow(
        _ cache: AiChatTools.ToolCache?, _ session: BackendSession, from: String, to: String,
        groupBy: String, accountIds: [Int] = []  // lint:allow raw-id the chat scope's account ids
    ) throws -> (currency: String, rows: [WireValue]) {
        let currency = try displayCurrency(cache, session)
        let key = "monthly-summary:\(currency):\(from):\(to):\(accountIds.map(String.init).joined(separator: ","))"
        let summary: @Sendable (BackendSession) throws -> [WireObject] = { session in
            try monthlySummaryData(session, currency: currency, from: from, to: to, accountIds: accountIds)
        }
        let months: [WireObject]
        if let cache {
            months = try cache.memoize(key, summary, session)
        } else {
            months = try summary(session)
        }

        var buckets: [String: (bucket: String, income: PrecisionDecimal, spend: PrecisionDecimal, net: PrecisionDecimal, count: Int)] = [:]
        for month in months {
            let year = month["year"]?.wireNumber ?? 0
            let monthNumber = month["month"]?.wireNumber ?? 0
            let monthKey = String(format: "%04d-%02d", Int(year), Int(monthNumber))
            let key = groupBy == "quarter" ? bucketKey("\(monthKey)-01", "quarter") : monthKey  // lint:allow string-literal-compare the tool groupBy literal
            var entry = buckets[key] ?? (
                bucket: key, income: .zero, spend: .zero, net: .zero, count: 0)
            entry.income = entry.income.plus(dec(month["total_income"]?.wireNumber ?? 0))
            entry.spend = entry.spend.plus(dec(month["total_spending"]?.wireNumber ?? 0).abs)
            entry.net = entry.net.plus(dec(month["net_amount"]?.wireNumber ?? 0))
            entry.count += Int(month["transaction_count"]?.wireNumber ?? 0)
            buckets[key] = entry
        }
        let rows = buckets.values
            .sorted { $0.bucket < $1.bucket }
            .map { entry in
                WireValue.object(WireObject([
                    ("bucket", .string(entry.bucket)),
                    ("income", .number(cents(entry.income))),
                    ("spend", .number(cents(entry.spend))),
                    ("net", .number(cents(entry.net))),
                    ("count", .int(entry.count)),
                ]))
            }
        return (currency, rows)
    }

    /// `infoRepository.getMonthlyFinancialSummary([], currency, [], false, from, to, accountIds)`
    /// over the ported route engine: the months array of its data payload, limited to the chat
    /// scope's accounts (Astra report 10 #4; the scope was dropped before).
    private static func monthlySummaryData(
        _ session: BackendSession, currency: String, from: String, to: String, accountIds: [Int]  // lint:allow raw-id the chat scope's account ids
    ) throws -> [WireObject] {
        let (data, _) = try AggregationsArea.monthlySummaryData(
            session, target: currency, excludedCategoryIds: [], excludedRecipientIds: [],
            startDate: from, endDate: to, allTime: false, accountIds: accountIds)
        var months: [WireObject] = []
        if case .array(let items)? = data["months"] {
            for item in monthsItems(items) { months.append(item) }
        }
        return months
    }

    /// The months array's objects, as the tally emitted them.
    private static func monthsItems(_ items: [WireValue]) -> [WireObject] {
        items.compactMap { $0.objectValue }
    }
}

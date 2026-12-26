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

    // MARK: - Transactions in the display currency

    /// A transaction with its amount in the display currency at the rate of its own day, as the
    /// statistics convert it (A13-1).
    struct ConvertedTransaction: Sendable {
        let row: TransactionRow
        /// nil when no stored rate converts the amount: the row is in no total.
        let amount: PrecisionDecimal?
    }

    /// Transactions converted to one currency.
    struct ConvertedTransactions: Sendable {
        let currency: String
        let rows: [ConvertedTransaction]

        /// The rows that `included` picks by their stored amount and that have an amount in
        /// `currency`; the others that it picks are noted in `unconverted`.
        func amounts(
            where included: (PrecisionDecimal) -> Bool, _ unconverted: inout AggregationsArea.UnconvertedTally
        ) -> [(row: TransactionRow, amount: PrecisionDecimal)] {
            var amounts: [(row: TransactionRow, amount: PrecisionDecimal)] = []
            for item in rows where included(dec(item.row.amount)) {
                if let amount = item.amount {
                    amounts.append((item.row, amount))
                } else {
                    unconverted.note(item.row.currency)
                }
            }
            return amounts
        }

        /// The outgoing rows, each with the positive amount that was spent.
        func spending(
            _ unconverted: inout AggregationsArea.UnconvertedTally
        ) -> [(row: TransactionRow, amount: PrecisionDecimal)] {
            amounts(where: { $0.lt(.zero) }, &unconverted).map { ($0.row, $0.amount.abs) }
        }
    }

    /// `rows` with their amounts in the display currency.
    static func converted(
        _ cache: AiChatTools.ToolCache?, _ session: BackendSession, _ rows: [TransactionRow]
    ) throws -> ConvertedTransactions {
        let currency = try displayCurrency(cache, session)
        let converter = try AggregationsArea.RateConverter(
            session, target: currency, currencies: Array(Set(rows.map { AccountsArea.storedCurrencyCode($0.currency) })))
        return ConvertedTransactions(
            currency: currency,
            rows: rows.map { row in
                let from = AccountsArea.storedCurrencyCode(row.currency)
                let amount = dec(row.amount)
                if from == currency { return ConvertedTransaction(row: row, amount: amount) }
                return ConvertedTransaction(
                    row: row, amount: converter.convert(amount.toNumber, from: from, on: row.date).map(dec))
            })
    }

    /// The transactions of a range as the totals of the statistics count them: in the display
    /// currency, and without transfers between own accounts, opening balances and balance
    /// corrections, unless the setting counts those too (A13-1, A13-2).
    static func countedTransactions(
        _ cache: AiChatTools.ToolCache?, _ session: BackendSession, from: String, to: String,
        categoryId: Int? = nil  // lint:allow raw-id the tool model-emitted args, not a typed row
    ) throws -> ConvertedTransactions {
        let transfers = try InsightsArea.settingIncludeTransfers(session)
        return try converted(
            cache, session,
            fetchTransactionsInRange(
                cache, session, from: from, to: to, categoryId: categoryId, includeTransfers: transfers))
    }

    /// `meta`, saying what the totals leave out for want of a stored exchange rate.
    static func meta(
        _ fields: [(String, WireValue)], _ unconverted: AggregationsArea.UnconvertedTally,
        note: String = "Amounts without a stored exchange rate are not in any total."
    ) -> WireValue {
        var meta = WireObject(fields)
        if unconverted.count > 0 {
            meta["unconvertedCount"] = .int(unconverted.count)
            meta["unconvertedCurrencies"] = .array(unconverted.currencies.sorted().map(WireValue.string))
            meta["note"] = .string(note)
        }
        return .object(meta)
    }

    /// The `unconverted_count` and `unconverted_currencies` of an aggregation's answer.
    static func unconverted(_ payload: WireObject) -> AggregationsArea.UnconvertedTally {
        AggregationsArea.UnconvertedTally(
            count: Int(payload["unconverted_count"]?.wireNumber ?? 0),
            currencies: Set((payload["unconverted_currencies"]?.arrayValue ?? []).compactMap(\.stringValue)))
    }

    /// `shapeTxnRow`: the standard transaction-row shape for list/table payloads. The amount is
    /// in the display currency, null without a rate; one stored in another currency also shows as
    /// it is stored, as the planned tools show theirs.
    static func shapeTransaction(
        _ item: ConvertedTransaction, in currency: String, withCategory: Bool = true
    ) -> WireValue {
        let row = item.row
        var object = WireObject([
            ("id", .int(row.id.rawValue)),
            ("date", .string(row.date)),
            ("amount", item.amount.map { .number(cents($0)) } ?? .null),
            ("currency", .string(currency)),
        ])
        let stored = AccountsArea.storedCurrencyCode(row.currency)
        if stored != currency {
            object["originalAmount"] = .number(cents(dec(row.amount)))
            object["originalCurrency"] = .string(stored)
        }
        object["recipient"] = .string(row.recipientName ?? unknownRecipientLabel)
        if withCategory { object["category"] = .string(row.categoryName ?? uncategorisedLabel) }
        object["memo"] = .string(row.memo ?? "")
        if row.isTransfer { object["isTransfer"] = .bool(true) }
        return .object(object)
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
        categoryId: Int? = nil, recipientId: Int? = nil,  // lint:allow raw-id the tool model-emitted args, not a typed row
        includeTransfers: Bool = true
    ) throws -> [TransactionRow] {
        let key =
            "expenses:txn:\(from ?? ""):\(to ?? ""):\(limit):\(categoryId.map(String.init) ?? "*"):\(recipientId.map(String.init) ?? "*"):\(includeTransfers)"
        let page: @Sendable (BackendSession) throws -> [TransactionRow] = { session in
            var filters = TransactionWhere()
            filters.startDate = from
            filters.endDate = to
            filters.categoryId = categoryId.map { CategoryID(rawValue: $0) }
            filters.recipientId = recipientId.map { RecipientID(rawValue: $0) }
            filters.includeTransfers = includeTransfers
            return try transactionPage(session, filters, limit: limit)
        }
        guard let cache else { return try page(session) }
        return try cache.memoize(key, page, session)
    }

    /// `transactionRepository.getAll({search, ...})` of `searchTransactions`.
    static func searchTransactions(
        _ session: BackendSession, search: String, from: String?, to: String?, limit: Int
    ) throws -> [TransactionRow] {
        var filters = TransactionWhere()
        filters.startDate = from
        filters.endDate = to
        filters.search = search
        return try transactionPage(session, filters, limit: limit)
    }

    /// `transactionRepository.getUncategorised({limit, offset})`, with the count of all of them.
    static func uncategorisedTransactions(
        _ session: BackendSession, limit: Int
    ) throws -> (rows: [TransactionRow], total: Int) {
        var query = TransactionsArea.ListQuery()
        query.limit = IntegralDouble(value: Double(limit))
        query.uncategorised = true
        return try TransactionsArea.uncategorisedWithCount(session, query)
    }

    /// The one query behind the transaction fetches: the ported list engine with the tool's
    /// filters, without the running balance. No tool reads the total or the tags
    /// (consolidated-95 #69).
    static func transactionPage(
        _ session: BackendSession, _ filters: TransactionWhere, limit: Int
    ) throws -> [TransactionRow] {
        var query = TransactionsArea.ListQuery()
        query.filters = filters
        query.limit = IntegralDouble(value: Double(limit))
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

    /// The language of the app is Dutch.
    static func usesDutch(_ session: BackendSession) throws -> Bool {
        let settings = try SettingsArea.get(session, key: "app_settings")
        return settings.objectValue?["value"]?.objectValue?["language"]?.stringValue == "nl"  // lint:allow string-literal-compare the settings' own language code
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
    ) throws -> (currency: String, rows: [WireValue], unconverted: AggregationsArea.UnconvertedTally) {
        let currency = try displayCurrency(cache, session)
        let key = "monthly-summary:\(currency):\(from):\(to):\(accountIds.map(String.init).joined(separator: ","))"
        let summary: @Sendable (BackendSession) throws -> WireObject = { session in
            try monthlySummaryData(session, currency: currency, from: from, to: to, accountIds: accountIds)
        }
        let data = try cache.map { try $0.memoize(key, summary, session) } ?? summary(session)
        let months = (data["months"]?.arrayValue ?? []).compactMap { $0.objectValue }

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
        return (currency, rows, unconverted(data))
    }

    /// `infoRepository.getMonthlyFinancialSummary([], currency, [], false, from, to, accountIds)`
    /// over the ported route engine: its data payload, limited to the chat scope's accounts
    /// (Astra report 10 #4; the scope was dropped before).
    private static func monthlySummaryData(
        _ session: BackendSession, currency: String, from: String, to: String, accountIds: [Int]  // lint:allow raw-id the chat scope's account ids
    ) throws -> WireObject {
        try AggregationsArea.monthlySummaryData(
            session, target: currency, excludedCategoryIds: [], excludedRecipientIds: [],
            startDate: from, endDate: to, allTime: false, accountIds: accountIds
        ).data
    }
}

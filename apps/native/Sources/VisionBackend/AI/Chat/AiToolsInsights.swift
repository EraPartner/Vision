import Foundation
import VisionNativeCore

/// The cross-domain insight tools of `services/aiChat/tools/insights.ts`: bank balances,
/// spending pace, recipient insights, the watchlist with live prices, categories, the
/// detected recurring patterns and the insights digest.
enum AiToolsInsights {
    static let tools: [AiChatTools.Tool] = [
        bankBalances, spendingPace, recipientInsights, watchlist, categories, recurringDetected,
        insightsDigest,
    ]

    /// `ASSET_CLASSES` of `@vision/types/assetClasses`.
    static let assetClasses = ["stock", "etf", "crypto", "metals", "real_estate", "savings", "bond"]

    private static func maxRows(_ context: AiChatTools.Context) -> Int {
        context.maxRows
    }

    /// A request with only the query items given, for the route engines the tools reuse.
    static func request(_ query: [URLQueryItem] = []) -> InProcessRequest {
        InProcessRequest(
            operationId: "tool", method: .get, pathParameters: [:], queryItems: query,
            headers: [:], body: nil)
    }

    /// The data of a handler result, as the tools read it: the `JSValue` shape.
    static func data(_ result: HandlerResult) -> JSObject? {
        AiToolSupport.js(result.data).objectValue
    }

    // MARK: - getBankBalances

    static let bankBalances = AiChatTools.Tool(
        name: "getBankBalances",
        description:
            "Current balance per bank account and total net position across all accounts. Use for \"how much money do I have\", \"bank balances\", \"total cash\".",
        parameters: .object(JSObject([
            ("type", .string("object")),
            ("properties", .object(JSObject())),
        ]))
    ) { _, context in
        try await AiToolSupport.withSession(context) { session in
            let currency = context.scope?.currency ?? "EUR"
            let answer = try AggregationsArea.bankBalances(
                session, request: request([URLQueryItem(name: "currency", value: currency)]))
            let payload = data(answer) ?? JSObject()
            let loose = payload["accounts"]?.arrayValue ?? []
            let allowed = Set(context.scope?.accountIds ?? [])
            let scoped = loose.compactMap { $0.objectValue }.filter { account in
                allowed.isEmpty
                    || allowed.contains(Int(account["account_id"]?.javaScriptNumber ?? 0))
            }

            let accounts = scoped.map { account -> JSValue in
                var object = JSObject()
                let identifier = account["account_id"]?.javaScriptNumber ?? 0
                if identifier == identifier.rounded() {
                    object["accountId"] = .int(Int(identifier))
                }
                object["account"] = account["bank_account"] ?? .null
                switch account["balance"] {
                case .number?:
                    object["balance"] = account["balance"]
                default:
                    object["balance"] = JSValue.number(
                        AiToolSupport.cents(AiToolSupport.dec(account["balance"]?.javaScriptNumber ?? 0)))
                }
                object["currency"] = .string(currency)
                object["transactionCount"] = account["transaction_count"] ?? .null
                object["firstTransaction"] = ymdOrNull(account["first_transaction"])
                object["lastTransaction"] = ymdOrNull(account["last_transaction"])
                return .object(object)
            }

            var total = DecimalJS.zero
            for account in accounts {
                total = total.plus(
                    AiToolSupport.dec(account.objectValue?["balance"]?.javaScriptNumber ?? 0))
            }

            return .object(JSObject([
                ("ok", .bool(true)),
                ("data", .array(Array(accounts.prefix(maxRows(context))))),
                ("meta", .object(JSObject([
                    ("totalNetPosition", .number(AiToolSupport.cents(total))),
                    ("accountCount", .int(accounts.count)),
                    ("currency", .string(currency)),
                    ("scopedAccountIds", .array((context.scope?.accountIds ?? []).map { JSValue.int($0) })),
                    ("renderAs", .string("table")),
                ]))),
            ]))
        }
    }

    /// `ymdOrNull`.
    private static func ymdOrNull(_ value: JSValue?) -> JSValue {
        switch value {
        case .string(let text)?: return .string(String(text.prefix(10)))
        default: return .null
        }
    }

    // MARK: - getSpendingPace

    static let spendingPace = AiChatTools.Tool(
        name: "getSpendingPace",
        description:
            "Current-month spending vs 6-month average with projected end-of-month total. Use for \"am I spending more than usual\", \"spending pace this month\", \"average monthly or yearly spend\".",
        parameters: .object(JSObject([
            ("type", .string("object")),
            ("properties", .object(JSObject([
                ("period", .object(JSObject([
                    ("type", .string("string")),
                    ("enum", .array([.string("monthly"), .string("yearly")])),
                    ("description", .string("Normalize averages to monthly (default) or yearly.")),
                ]))),
            ]))),
        ]))
    ) { args, context in
        let period = try AiChatTools.parseEnum(
            args["period"], "period", ["monthly", "yearly"], defaultValue: "monthly") ?? "monthly"
        let mult: Double = period == "yearly" ? 12 : 1  // lint:allow string-literal-compare the tool period literal

        return try await AiToolSupport.withSession(context) { session in
            let answer = try AggregationsArea.averageVsCurrent(
                session, request: request([URLQueryItem(name: "currency", value: "EUR")]))
            let payload = data(answer) ?? JSObject()
            let p6 = payload["past_6_months"]?.objectValue ?? JSObject()
            let cm = payload["current_month"]?.objectValue ?? JSObject()
            let cmp = payload["comparison"]?.objectValue ?? JSObject()

            func value(_ object: JSObject, _ key: String) -> Double {
                object[key]?.javaScriptNumber ?? 0
            }
            return .object(JSObject([
                ("ok", .bool(true)),
                ("data", .array([
                    .object(JSObject([
                        ("label", .string("Avg daily spend (6-month)")),
                        ("value", .number(value(p6, "avg_daily_spending"))),
                    ])),
                    .object(JSObject([
                        ("label", .string("Avg \(period) spend (6-month)")),
                        ("value", .number(value(p6, "avg_monthly_spending") * mult)),
                    ])),
                    .object(JSObject([
                        ("label", .string("Current month total")),
                        ("value", .number(value(cm, "total_spending"))),
                    ])),
                    .object(JSObject([
                        ("label", .string("Projected \(period) total")),
                        ("value", .number(value(cmp, "projected_monthly_total") * mult)),
                    ])),
                ])),
                ("meta", .object(JSObject([
                    ("period", .string(period)),
                    ("daysElapsed", cm["days_elapsed"] ?? .null),
                    ("daysInMonth", cm["days_in_month"] ?? .null),
                    ("pace", cmp["pace"] ?? .null),
                    ("variance", cmp["variance"] ?? .null),
                    ("monthsCounted", p6["months_counted"] ?? .null),
                    ("currency", .string("EUR")),
                    ("renderAs", .string("table")),
                ]))),
            ]))
        }
    }

    // MARK: - getRecipientInsights

    static let recipientInsights = AiChatTools.Tool(
        name: "getRecipientInsights",
        description:
            "Recipients by frequency, total spend, average amount, and last payment date. With recipientId: detailed view for one recipient. Without: top recipients ranked by frequency. Use for \"most frequent payee\", \"how much do I pay [name]\", \"when did I last pay [name]\".",
        parameters: .object(JSObject([
            ("type", .string("object")),
            ("properties", .object(JSObject([
                ("recipientId", .object(JSObject([
                    ("type", .string("integer")),
                    ("description", .string("Filter to a single recipient by ID for a per-recipient view.")),
                    ("minimum", .int(1)),
                ]))),
                ("limit", .object(JSObject([
                    ("type", .string("integer")),
                    ("description", .string("Max recipients when listing all (ignored when recipientId set). Default 20, max 100.")),
                    ("minimum", .int(1)),
                    ("maximum", .int(100)),
                ]))),
            ]))),
        ]))
    ) { args, context in
        let limit = try AiChatTools.parsePositiveInt(args["limit"], "limit", min: 1, max: 100, defaultValue: 20) ?? 20
        let recipientId = try AiChatTools.parsePositiveInt(
            args["recipientId"], "recipientId", min: 1, max: 9_007_199_254_740_991)

        return try await AiToolSupport.withSession(context) { session in
            let scanLimit = 50_000
            var filters = TransactionWhere()
            filters.recipientId = recipientId.map { RecipientID(rawValue: $0) }
            var query = TransactionsArea.ListQuery()
            query.filters = filters
            query.limit = JavaScriptInteger(value: Double(scanLimit))
            let (rows, _) = try TransactionsArea.allWithCount(session, query)
            let truncated = rows.count >= scanLimit

            struct Entry {
                var recipient: String
                var recipientId: Int?  // lint:allow raw-id the insight row own id, not a typed entity
                var count = 0
                var totalSpend = DecimalJS.zero
                var totalIncome = DecimalJS.zero
                var lastDate: String?
            }
            var byRecipient: [String: Entry] = [:]
            for row in rows {
                guard let name = row.recipientName, !name.isEmpty else { continue }
                var entry = byRecipient[name]
                    ?? Entry(recipient: name, recipientId: row.recipientId?.rawValue)
                entry.count += 1
                let amount = AiToolSupport.dec(row.amount)
                if amount.lt(.zero) {
                    entry.totalSpend = entry.totalSpend.plus(amount.abs)
                } else {
                    entry.totalIncome = entry.totalIncome.plus(amount)
                }
                if entry.lastDate.map({ row.date > $0 }) ?? true { entry.lastDate = row.date }
                byRecipient[name] = entry
            }

            let resultLimit = recipientId != nil ? byRecipient.count : limit
            let shaped = byRecipient.values
                .map { entry -> JSValue in
                    .object(JSObject([
                        ("recipient", .string(entry.recipient)),
                        ("recipientId", entry.recipientId.map { JSValue.int($0) } ?? .null),
                        ("count", .int(entry.count)),
                        ("totalSpend", .number(AiToolSupport.cents(entry.totalSpend))),
                        ("totalIncome", .number(AiToolSupport.cents(entry.totalIncome))),
                        ("avgSpend", .number(
                            entry.count > 0
                                ? AiToolSupport.cents(
                                    (try? entry.totalSpend.dividedBy(DecimalJS(entry.count))) ?? .zero)
                                : 0)),
                        ("lastDate", entry.lastDate.map(JSValue.string) ?? .null),
                    ]))
                }
                .sorted {
                    ($0.objectValue?["count"]?.javaScriptNumber ?? 0)
                        > ($1.objectValue?["count"]?.javaScriptNumber ?? 0)
                }
                .prefix(resultLimit)

            return .object(JSObject([
                ("ok", .bool(true)),
                ("data", .array(Array(shaped.prefix(maxRows(context))))),
                ("meta", .object(JSObject([
                    ("recipientCount", .int(byRecipient.count)),
                    ("currency", .string("EUR")),
                    ("renderAs", .string("table")),
                    ("truncated", .bool(truncated)),
                ]))),
            ]))
        }
    }

    // MARK: - getWatchlist

    static let watchlist = AiChatTools.Tool(
        name: "getWatchlist",
        description:
            "Investments on the watchlist (tracked but not necessarily owned). Use for \"what am I watching\", \"watchlist\".",
        parameters: .object(JSObject([
            ("type", .string("object")),
            ("properties", .object(JSObject([
                ("assetClass", .object(JSObject([
                    ("type", .string("string")),
                    ("enum", .array(assetClasses.map(JSValue.string))),
                    ("description", .string("Optional filter by asset class.")),
                ]))),
            ]))),
        ]))
    ) { args, context in
        let assetClass = try AiChatTools.parseEnum(args["assetClass"], "assetClass", assetClasses)

        struct Item: Sendable {
            var id: Int
            var name: String
            var symbol: String?
            var assetClass: String
            var currency: String
            var notes: String?
        }
        let rows: [Item]
        let total: Int
        (rows, total) = try await AiToolSupport.withSession(context) { session in
            let answer = try WatchlistArea.list(
                session, assetClass: assetClass,
                page: PageParams(
                    limit: JavaScriptInteger(value: 500), offset: JavaScriptInteger(value: 0)))
            let payload = data(answer) ?? JSObject()
            let count = payload["total"]?.javaScriptNumber ?? 0
            let items = (payload["items"]?.arrayValue ?? []).compactMap { item -> Item? in
                guard let object = item.objectValue else { return nil }
                return Item(
                    id: Int(object["id"]?.javaScriptNumber ?? 0),
                    name: object["name"]?.stringValue ?? "",
                    symbol: object["symbol"]?.stringValue,
                    assetClass: object["asset_class"]?.stringValue ?? "",
                    currency: object["currency"]?.stringValue ?? "EUR",
                    notes: object["notes"]?.stringValue)
            }
            return (items, Int(count))
        }

        // The live quote merge the watchlist UI performs client-side; quote failures
        // degrade to null prices rather than failing the tool.
        var priceBySymbol: [String: Double] = [:]
        let symbols = Array(Set(rows.compactMap(\.symbol)))
        if !symbols.isEmpty, let market = context.market {
            let quotes = await market.getQuotes(symbols, basic: true)
            for quote in (quotes["items"].map { AiToolSupport.js($0) }?.arrayValue ?? []) {
                if let object = quote.objectValue,
                    let symbol = object["symbol"]?.stringValue,
                    let price = object["price"]?.javaScriptNumber
                {
                    priceBySymbol[symbol] = price
                }
            }
        }

        let shaped = rows.map { item -> JSValue in
            let livePrice = item.symbol.flatMap { priceBySymbol[$0] }
            return .object(JSObject([
                ("id", .int(item.id)),
                ("name", .string(item.name)),
                ("symbol", item.symbol.map(JSValue.string) ?? .null),
                ("assetClass", .string(item.assetClass)),
                ("currentPrice", livePrice.map { JSValue.number(AiToolSupport.cents(AiToolSupport.dec($0))) } ?? .null),
                ("currency", .string(currencyOrEur(item.currency))),
                ("notes", item.notes.map(JSValue.string) ?? .null),
            ]))
        }

        return .object(JSObject([
            ("ok", .bool(true)),
            ("data", .array(Array(shaped.prefix(maxRows(context))))),
            ("meta", .object(JSObject([
                ("total", .int(total)),
                ("assetClass", assetClass.map(JSValue.string) ?? .string("all")),
                ("renderAs", .string("table")),
            ]))),
        ]))
    }

    /// `currencyOrEur` of `lib/currencyCode.ts`.
    private static func currencyOrEur(_ code: String?) -> String {
        guard let code, !code.isEmpty else { return "EUR" }
        let upper = code.uppercased()
        return AccountsArea.isCurrencyCode(upper) ? upper : "EUR"
    }

    // MARK: - getCategories

    static let categories = AiChatTools.Tool(
        name: "getCategories",
        description:
            "List all transaction categories with their IDs, general group, and detail name. Call this first when the user mentions a category by name and you need its ID for another tool like getSpendTrendForCategory.",
        parameters: .object(JSObject([
            ("type", .string("object")),
            ("properties", .object(JSObject([
                ("search", .object(JSObject([
                    ("type", .string("string")),
                    ("description", .string("Optional text filter on category name.")),
                ]))),
            ]))),
        ]))
    ) { args, context in
        let search = JavaScriptWhitespace.trim(AiChatTools.argText(args["search"]))

        return try await AiToolSupport.withSession(context) { session in
            let filters = CategoriesArea.ListFilters(
                general: nil, detail: nil, search: search.isEmpty ? nil : search, active: true,
                page: PageParams(limit: JavaScriptInteger(value: 500), offset: JavaScriptInteger(value: 0)))
            let answer = try CategoriesArea.list(session, filters)
            let items = (data(answer)?["items"]?.arrayValue ?? []).compactMap { item -> JSValue? in
                guard let object = item.objectValue else { return nil }
                let id = Int(object["id"]?.javaScriptNumber ?? 0)
                let general = object["general"]?.stringValue
                let detail = object["detail"]?.stringValue
                let name = detail ?? general ?? "Category \(id)"
                return .object(JSObject([
                    ("id", .int(id)),
                    ("general", general.map(JSValue.string) ?? .null),
                    ("detail", detail.map(JSValue.string) ?? .null),
                    ("name", .string(name)),
                ]))
            }

            return .object(JSObject([
                ("ok", .bool(true)),
                ("data", .array(Array(items.prefix(maxRows(context))))),
                ("meta", .object(JSObject([
                    ("count", .int(items.count)),
                    ("renderAs", .string("table")),
                ]))),
            ]))
        }
    }

    // MARK: - getRecurringDetected

    static let recurringDetected = AiChatTools.Tool(
        name: "getRecurringDetected",
        description:
            "Auto-detected recurring payments inferred from transaction history (subscriptions, bills). Different from planned transactions — these are discovered patterns. Use for \"what subscriptions am I missing\", \"what recurring payments haven't I tracked\", \"auto-detect my subscriptions\".",
        parameters: .object(JSObject([
            ("type", .string("object")),
            ("properties", .object(JSObject([
                ("minOccurrences", .object(JSObject([
                    ("type", .string("integer")),
                    ("description", .string("Minimum times a pattern must repeat to be included. Default 3, max 20.")),
                    ("minimum", .int(2)),
                    ("maximum", .int(20)),
                ]))),
            ]))),
        ]))
    ) { args, context in
        let minOccurrences = try AiChatTools.parsePositiveInt(
            args["minOccurrences"], "minOccurrences", min: 2, max: 20, defaultValue: 3) ?? 3

        return try await AiToolSupport.withSession(context) { session in
            let answer = try InfoArea.detectRecurringPatterns(session, request: request())
            let patterns = (data(answer)?["patterns"]?.arrayValue ?? []).compactMap { pattern -> JSValue? in
                guard let object = pattern.objectValue else { return nil }
                guard (object["occurrences"]?.javaScriptNumber ?? 0) >= Double(minOccurrences) else { return nil }
                return .object(JSObject([
                    ("recipient", object["recipientName"] ?? .null),
                    ("pattern", object["detectedPattern"] ?? .null),
                    ("intervalDays", object["intervalDays"] ?? .null),
                    ("consistency", object["consistency"] ?? .null),
                    ("occurrences", object["occurrences"] ?? .null),
                    ("averageAmount", object["averageAmount"] ?? .null),
                    ("latestAmount", object["latestAmount"] ?? .null),
                    ("currency", object["currency"] ?? .null),
                    ("category", object["categoryName"] ?? .null),
                    ("predictedNext", object["predictedNext"] ?? .null),
                    ("lastSeen", object["lastSeen"] ?? .null),
                    ("confidence", object["confidence"] ?? .null),
                    ("isAlreadyPlanned", object["isAlreadyPlanned"] ?? .null),
                ]))
            }

            return .object(JSObject([
                ("ok", .bool(true)),
                ("data", .array(Array(patterns.prefix(maxRows(context))))),
                ("meta", .object(JSObject([
                    ("minOccurrences", .int(minOccurrences)),
                    ("count", .int(patterns.count)),
                    ("currency", .string("EUR")),
                    ("renderAs", .string("table")),
                ]))),
            ]))
        }
    }

    // MARK: - insightsDigest

    static let insightsDigest = AiChatTools.Tool(
        name: "insightsDigest",
        description:
            "Pre-computed insight findings from the detection layer: new subscriptions, subscription price changes, category overspend outliers, and zero-based month-end net cash flow. The cash-flow value is not an account balance or overdraft prediction. Use for \"insights digest\", \"what's new\", \"anything unusual in my spending\", \"give me my financial insights for today\". Narrate and prioritize the returned findings — never invent figures.",
        parameters: .object(JSObject([
            ("type", .string("object")),
            ("properties", .object(JSObject())),
        ]))
    ) { _, context in
        try await AiToolSupport.withSession(context) { session in
            let answer = try InsightsArea.digest(session)
            let digest = data(answer) ?? JSObject()
            let cap = maxRows(context)
            let creep = digest["subscriptionCreep"]?.objectValue ?? JSObject()
            let newSubscriptions = (creep["new"]?.arrayValue ?? []).prefix(cap)
            let priceChanges = (creep["priceChanges"]?.arrayValue ?? []).prefix(cap)
            let outliers = (digest["categoryOutliers"]?.arrayValue ?? []).prefix(cap)
            let cashForecast = digest["cashForecast"]

            return .object(JSObject([
                ("ok", .bool(true)),
                ("data", .object(JSObject([
                    ("subscriptionCreep", .object(JSObject([
                        ("new", .array(Array(newSubscriptions))),
                        ("priceChanges", .array(Array(priceChanges))),
                    ]))),
                    ("categoryOutliers", .array(Array(outliers))),
                    ("cashForecast", cashForecast ?? .null),
                ]))),
                ("meta", .object(JSObject([
                    ("counts", .object(JSObject([
                        ("newSubscriptions", .int(newSubscriptions.count)),
                        ("priceChanges", .int(priceChanges.count)),
                        ("categoryOutliers", .int(outliers.count)),
                    ]))),
                    ("hasCashForecast", .bool(cashForecast != nil && cashForecast != .null)),
                ]))),
            ]))
        }
    }
}

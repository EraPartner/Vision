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

    /// The data of a handler result, as the tools read it: the `WireValue` shape.
    static func data(_ result: some BackendAnswer) throws -> WireObject? {
        AiToolSupport.js(try result.data).objectValue
    }

    /// The `data` of an aggregations answer, which wraps its payload as `{ data, meta }`
    /// (`buildEnvelope`). The TypeScript tools call the service, which returns the payload
    /// itself; reading the outer object found no accounts and a zero pace (Astra report 10 #3).
    static func envelopeData(_ result: some BackendAnswer) throws -> WireObject? {
        try data(result)?["data"]?.objectValue
    }

    // MARK: - getBankBalances

    static let bankBalances = AiChatTools.Tool(
        name: "getBankBalances",
        description:
            "Current balance per bank account and total net position across all accounts. Use for \"how much money do I have\", \"bank balances\", \"total cash\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject())),
        ]))
    ) { _, context in
        try await AiToolSupport.withSession(context) { session in
            let currency = context.scope?.currency ?? "EUR"
            let answer = try AggregationsArea.bankBalances(
                session, request: request([URLQueryItem(name: "currency", value: currency)]))
            let payload = try envelopeData(answer) ?? WireObject()
            let loose = payload["accounts"]?.arrayValue ?? []
            let allowed = Set(context.scope?.accountIds ?? [])
            let scoped = loose.compactMap { $0.objectValue }.filter { account in
                allowed.isEmpty
                    || allowed.contains(Int(account["account_id"]?.wireNumber ?? 0))
            }

            var unconverted = AggregationsArea.UnconvertedTally()
            let accounts = scoped.map { account -> WireValue in
                var object = WireObject()
                let identifier = account["account_id"]?.wireNumber ?? 0
                if identifier == identifier.rounded() {
                    object["accountId"] = .int(Int(identifier))
                }
                object["account"] = account["bank_account"] ?? .null
                // A balance without a stored rate is unknown, not zero (A13-11).
                let leftOut = (account["unconverted_currencies"]?.arrayValue ?? []).compactMap(\.stringValue)
                for code in leftOut { unconverted.note(code) }
                let balance = AiToolSupport.cents(AiToolSupport.dec(account["balance"]?.wireNumber ?? 0))
                object["balance"] = balance == 0 && !leftOut.isEmpty ? .null : .number(balance)
                object["currency"] = .string(currency)
                if !leftOut.isEmpty { object["unconvertedCurrencies"] = .array(leftOut.map(WireValue.string)) }
                object["transactionCount"] = account["transaction_count"] ?? .null
                object["firstTransaction"] = ymdOrNull(account["first_transaction"])
                object["lastTransaction"] = ymdOrNull(account["last_transaction"])
                return .object(object)
            }

            var total = PrecisionDecimal.zero
            for account in accounts {
                guard case .number(let balance)? = account.objectValue?["balance"] else { continue }
                total = total.plus(AiToolSupport.dec(balance))
            }

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(accounts.prefix(maxRows(context))))),
                ("meta", AiToolSupport.meta([
                    ("totalNetPosition", .number(AiToolSupport.cents(total))),
                    ("accountCount", .int(accounts.count)),
                    ("currency", .string(currency)),
                    ("scopedAccountIds", .array((context.scope?.accountIds ?? []).map { WireValue.int($0) })),
                    ("renderAs", .string("table")),
                ], unconverted)),
            ]))
        }
    }

    /// `ymdOrNull`.
    private static func ymdOrNull(_ value: WireValue?) -> WireValue {
        switch value {
        case .string(let text)?: return .string(String(text.prefix(10)))
        case nil, .null?, .bool?, .number?, .array?, .object?: return .null
        }
    }

    // MARK: - getSpendingPace

    static let spendingPace = AiChatTools.Tool(
        name: "getSpendingPace",
        description:
            "Current-month spending vs 6-month average with projected end-of-month total. Use for \"am I spending more than usual\", \"spending pace this month\", \"average monthly or yearly spend\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("period", .object(WireObject([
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
            let payload = try envelopeData(answer) ?? WireObject()
            let p6 = payload["past_6_months"]?.objectValue ?? WireObject()
            let cm = payload["current_month"]?.objectValue ?? WireObject()
            let cmp = payload["comparison"]?.objectValue ?? WireObject()

            func value(_ object: WireObject, _ key: String) -> Double {
                object[key]?.wireNumber ?? 0
            }
            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array([
                    .object(WireObject([
                        ("label", .string("Avg daily spend (6-month)")),
                        ("value", .number(value(p6, "avg_daily_spending"))),
                    ])),
                    .object(WireObject([
                        ("label", .string("Avg \(period) spend (6-month)")),
                        ("value", .number(value(p6, "avg_monthly_spending") * mult)),
                    ])),
                    .object(WireObject([
                        ("label", .string("Current month total")),
                        ("value", .number(value(cm, "total_spending"))),
                    ])),
                    .object(WireObject([
                        ("label", .string("Projected \(period) total")),
                        ("value", .number(value(cmp, "projected_monthly_total") * mult)),
                    ])),
                ])),
                ("meta", AiToolSupport.meta([
                    ("period", .string(period)),
                    ("daysElapsed", cm["days_elapsed"] ?? .null),
                    ("daysInMonth", cm["days_in_month"] ?? .null),
                    ("pace", cmp["pace"] ?? .null),
                    ("variance", cmp["variance"] ?? .null),
                    ("monthsCounted", p6["months_counted"] ?? .null),
                    ("currency", .string("EUR")),
                    ("renderAs", .string("table")),
                ], AiToolSupport.unconverted(payload))),
            ]))
        }
    }

    // MARK: - getRecipientInsights

    static let recipientInsights = AiChatTools.Tool(
        name: "getRecipientInsights",
        description:
            "Recipients by frequency, total spend, average amount, and last payment date. With recipientId: detailed view for one recipient. Without: top recipients ranked by frequency. Use for \"most frequent payee\", \"how much do I pay [name]\", \"when did I last pay [name]\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("recipientId", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Filter to a single recipient by ID for a per-recipient view.")),
                    ("minimum", .int(1)),
                ]))),
                ("limit", .object(WireObject([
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
            // The payee with its aliases and its primary, whichever id of them is given (A13-13).
            var filters = TransactionWhere()
            filters.recipientGroupId = recipientId.map { RecipientID(rawValue: $0) }
            filters.includeTransfers = try InsightsArea.settingIncludeTransfers(session)
            let rows = try AiToolSupport.converted(
                context.cache, session,
                AiToolSupport.transactionPage(session, filters, limit: AiToolSupport.maxRows))
            let truncated = rows.rows.count >= AiToolSupport.maxRows
            var primaries: [RecipientID: RecipientID] = [:]
            for row in try session.rows(
                "SELECT id, primary_recipient_id AS primary_id FROM recipients WHERE primary_recipient_id IS NOT NULL")
            {
                primaries[RecipientID(rawValue: try row.integerId("id"))] =
                    RecipientID(rawValue: try row.integerId("primary_id"))
            }

            struct Entry {
                let recipient: String
                let recipientId: RecipientID
                var count = 0
                var payments = 0
                var totalSpend = PrecisionDecimal.zero
                var totalIncome = PrecisionDecimal.zero
                var lastDate: String?
            }
            var unconverted = AggregationsArea.UnconvertedTally()
            var byRecipient: [RecipientID: Entry] = [:]
            for item in rows.rows {
                let row = item.row
                guard let name = row.recipientName, !name.isEmpty, let own = row.recipientId else { continue }
                let id = primaries[own] ?? own
                var entry = byRecipient[id] ?? Entry(recipient: name, recipientId: id)
                entry.count += 1
                if let amount = item.amount, amount.lt(.zero) {
                    entry.payments += 1
                    entry.totalSpend = entry.totalSpend.plus(amount.abs)
                } else if let amount = item.amount {
                    entry.totalIncome = entry.totalIncome.plus(amount)
                } else {
                    unconverted.note(row.currency)
                }
                if entry.lastDate.map({ row.date > $0 }) ?? true { entry.lastDate = row.date }
                byRecipient[id] = entry
            }

            let resultLimit = recipientId != nil ? byRecipient.count : limit
            let shaped = byRecipient.values
                .map { entry -> WireValue in
                    .object(WireObject([
                        ("recipient", .string(entry.recipient)),
                        ("recipientId", .int(entry.recipientId.rawValue)),
                        ("count", .int(entry.count)),
                        ("totalSpend", .number(AiToolSupport.cents(entry.totalSpend))),
                        ("totalIncome", .number(AiToolSupport.cents(entry.totalIncome))),
                        ("avgSpend", .number(
                            entry.payments > 0
                                ? AiToolSupport.cents(
                                    (try? entry.totalSpend.dividedBy(PrecisionDecimal(entry.payments))) ?? .zero)
                                : 0)),
                        ("lastDate", entry.lastDate.map(WireValue.string) ?? .null),
                    ]))
                }
                .sorted {
                    ($0.objectValue?["count"]?.wireNumber ?? 0)
                        > ($1.objectValue?["count"]?.wireNumber ?? 0)
                }
                .prefix(resultLimit)

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(shaped.prefix(maxRows(context))))),
                ("meta", AiToolSupport.meta([
                    ("recipientCount", .int(byRecipient.count)),
                    ("currency", .string(rows.currency)),
                    ("renderAs", .string("table")),
                    ("truncated", .bool(truncated)),
                ], unconverted)),
            ]))
        }
    }

    // MARK: - getWatchlist

    static let watchlist = AiChatTools.Tool(
        name: "getWatchlist",
        description:
            "Investments on the watchlist (tracked but not necessarily owned). Use for \"what am I watching\", \"watchlist\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("assetClass", .object(WireObject([
                    ("type", .string("string")),
                    ("enum", .array(assetClasses.map(WireValue.string))),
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
                    limit: IntegralDouble(value: 500), offset: IntegralDouble(value: 0)))
            let payload = try data(answer) ?? WireObject()
            let count = payload["total"]?.wireNumber ?? 0
            let items = (payload["items"]?.arrayValue ?? []).compactMap { item -> Item? in
                guard let object = item.objectValue else { return nil }
                return Item(
                    id: Int(object["id"]?.wireNumber ?? 0),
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
        var quoteBySymbol: [String: (price: Double, currency: String?)] = [:]
        let symbols = Array(Set(rows.compactMap(\.symbol)))
        if !symbols.isEmpty, let market = context.market {
            let quotes = await market.getQuotes(symbols, basic: true)
            for quote in (quotes["items"].map { AiToolSupport.js($0) }?.arrayValue ?? []) {
                if let object = quote.objectValue,
                    let symbol = object["symbol"]?.stringValue,
                    let price = object["price"]?.wireNumber
                {
                    quoteBySymbol[symbol] = (price, object["currency"]?.stringValue)
                }
            }
        }

        let shaped = rows.map { item -> WireValue in
            let quote = item.symbol.flatMap { quoteBySymbol[$0] }
            return .object(WireObject([
                ("id", .int(item.id)),
                ("name", .string(item.name)),
                ("symbol", item.symbol.map(WireValue.string) ?? .null),
                ("assetClass", .string(item.assetClass)),
                ("currentPrice", quote.map { WireValue.number(AiToolSupport.cents(AiToolSupport.dec($0.price))) } ?? .null),
                ("currency", .string(quote?.currency ?? currencyOrEur(item.currency))),
                ("notes", item.notes.map(WireValue.string) ?? .null),
            ]))
        }

        return .object(WireObject([
            ("ok", .bool(true)),
            ("data", .array(Array(shaped.prefix(maxRows(context))))),
            ("meta", .object(WireObject([
                ("total", .int(total)),
                ("assetClass", assetClass.map(WireValue.string) ?? .string("all")),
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
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("search", .object(WireObject([
                    ("type", .string("string")),
                    ("description", .string("Optional text filter on category name.")),
                ]))),
            ]))),
        ]))
    ) { args, context in
        let search = TextWhitespace.trim(AiChatTools.argText(args["search"]))

        return try await AiToolSupport.withSession(context) { session in
            let filters = CategoriesArea.ListFilters(
                general: nil, detail: nil, search: search.isEmpty ? nil : search, active: true,
                page: PageParams(limit: IntegralDouble(value: 500), offset: IntegralDouble(value: 0)))
            let answer = try CategoriesArea.list(session, filters)
            let items = (try data(answer)?["items"]?.arrayValue ?? []).compactMap { item -> WireValue? in
                guard let object = item.objectValue else { return nil }
                let id = Int(object["id"]?.wireNumber ?? 0)
                let general = object["general"]?.stringValue
                let detail = object["detail"]?.stringValue
                let name = detail ?? general ?? "Category \(id)"
                return .object(WireObject([
                    ("id", .int(id)),
                    ("general", general.map(WireValue.string) ?? .null),
                    ("detail", detail.map(WireValue.string) ?? .null),
                    ("name", .string(name)),
                ]))
            }

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(items.prefix(maxRows(context))))),
                ("meta", .object(WireObject([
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
            "Auto-detected recurring payments and income inferred from transaction history (subscriptions, bills, salary); direction says which of the two a pattern is. Different from planned transactions — these are discovered patterns. Use for \"what subscriptions am I missing\", \"what recurring payments haven't I tracked\", \"auto-detect my subscriptions\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("minOccurrences", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Minimum times a pattern must repeat to be included. Default 3, max 20.")),
                    ("minimum", .int(3)),
                    ("maximum", .int(20)),
                ]))),
            ]))),
        ]))
    ) { args, context in
        let minOccurrences = try AiChatTools.parsePositiveInt(
            args["minOccurrences"], "minOccurrences", min: 3, max: 20, defaultValue: 3) ?? 3

        return try await AiToolSupport.withSession(context) { session in
            let detected = try InfoArea.detectRecurringPatterns(session)
            let patterns = detected.compactMap { pattern -> WireValue? in
                guard let object = WireValue(pattern.json).objectValue else { return nil }
                guard (object["occurrences"]?.wireNumber ?? 0) >= Double(minOccurrences) else { return nil }
                return .object(WireObject([
                    ("recipient", object["recipientName"] ?? .null),
                    // The amounts have no sign: a salary reads as a bill without this (A13-10).
                    ("direction", object["direction"] ?? .null),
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

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(patterns.prefix(maxRows(context))))),
                ("meta", .object(WireObject([
                    ("minOccurrences", .int(minOccurrences)),
                    ("count", .int(patterns.count)),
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
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject())),
        ]))
    ) { _, context in
        try await AiToolSupport.withSession(context) { session in
            let answer = try InsightsArea.digest(session, isShown: false)
            let digest = try data(answer) ?? WireObject()
            let cap = maxRows(context)
            let creep = digest["subscriptionCreep"]?.objectValue ?? WireObject()
            let newSubscriptions = (creep["new"]?.arrayValue ?? []).prefix(cap)
            let priceChanges = (creep["priceChanges"]?.arrayValue ?? []).prefix(cap)
            let outliers = (digest["categoryOutliers"]?.arrayValue ?? []).prefix(cap)
            let cashForecast = digest["cashForecast"]

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .object(WireObject([
                    ("subscriptionCreep", .object(WireObject([
                        ("new", .array(Array(newSubscriptions))),
                        ("priceChanges", .array(Array(priceChanges))),
                    ]))),
                    ("categoryOutliers", .array(Array(outliers))),
                    ("cashForecast", cashForecast ?? .null),
                ]))),
                ("meta", .object(WireObject([
                    ("counts", .object(WireObject([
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

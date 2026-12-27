import VisionNativeCore
import Foundation

/// The expense-domain tools of `services/aiChat/tools/expenses.ts`: thin aggregators over
/// the ported transaction engine, ground-truth numbers from the database.
enum AiToolsExpenses {
    static let tools: [AiChatTools.Tool] = [
        spendByCategory, monthlySpend, topRecipients, transactionsInRange, monthlyCategoryBreakdown,
        searchTransactions, largestTransactions, spendTrendForCategory, yearOverYearComparison,
        uncategorisedTransactions, netCashflow,
    ]

    private static func maxRows(_ context: AiChatTools.Context) -> Int {
        context.maxRows
    }

    // MARK: - getSpendByCategory

    static let spendByCategory = AiChatTools.Tool(
        name: "getSpendByCategory",
        description:
            "Total outgoing spend grouped by category within a date range. Use for \"biggest category\", \"what did I spend on groceries\", etc.",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("from", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive (YYYY-MM-DD)"))]))),
                ("to", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive (YYYY-MM-DD)"))]))),
                ("topN", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Limit to top N categories. Default 10.")),
                    ("minimum", .int(1)),
                    ("maximum", .int(100)),
                ]))),
            ]))),
            ("required", .array([.string("from"), .string("to")])),
        ]))
    ) { args, context in
        let from = try AiChatTools.requireDate(args["from"], "from")
        let to = try AiChatTools.requireDate(args["to"], "to")
        try AiChatTools.assertDateOrder(from, to)
        let topN = try AiChatTools.parsePositiveInt(args["topN"], "topN", min: 1, max: 100, defaultValue: 10) ?? 10

        return try await AiToolSupport.withSession(context) { session in
            let counted = try AiToolSupport.countedTransactions(context.cache, session, from: from, to: to)
            var unconverted = AggregationsArea.UnconvertedTally()

            var byCategory: [String: (category: String, total: PrecisionDecimal, count: Int)] = [:]
            for (row, amount) in counted.spending(&unconverted) {
                let label = AiToolSupport.categoryLabel(row)
                var entry = byCategory[label] ?? (label, .zero, 0)
                entry.total = entry.total.plus(amount)
                entry.count += 1
                byCategory[label] = entry
            }

            let sorted = byCategory.values
                .map { entry in
                    WireValue.object(WireObject([
                        ("category", .string(entry.category)),
                        ("total", .number(AiToolSupport.cents(entry.total))),
                        ("count", .int(entry.count)),
                    ]))
                }
                .sorted { lhs, rhs in
                    (lhs.objectValue?["total"]?.wireNumber ?? 0)
                        > (rhs.objectValue?["total"]?.wireNumber ?? 0)
                }
                .prefix(topN)

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(sorted.prefix(maxRows(context))))),
                ("meta", AiToolSupport.meta([
                    ("from", .string(from)),
                    ("to", .string(to)),
                    ("rowsScanned", .int(counted.rows.count)),
                    ("categoryCount", .int(byCategory.count)),
                    ("currency", .string(counted.currency)),
                    ("renderAs", .string("bar")),
                    ("xField", .string("category")),
                    ("yField", .string("total")),
                ], unconverted)),
            ]))
        }
    }

    // MARK: - getMonthlySpend

    static let monthlySpend = AiChatTools.Tool(
        name: "getMonthlySpend",
        description:
            "Income, spend and net totals bucketed by month or quarter. Use for trend questions like \"how did my spending change this year\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("from", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive"))]))),
                ("to", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive"))]))),
                ("groupBy", .object(WireObject([
                    ("type", .string("string")),
                    ("enum", .array([.string("month"), .string("quarter")])),
                    ("description", .string("Bucket size. Default month.")),
                ]))),
            ]))),
            ("required", .array([.string("from"), .string("to")])),
        ]))
    ) { args, context in
        let from = try AiChatTools.requireDate(args["from"], "from")
        let to = try AiChatTools.requireDate(args["to"], "to")
        try AiChatTools.assertDateOrder(from, to)
        let groupBy = try AiChatTools.parseEnum(
            args["groupBy"], "groupBy", ["month", "quarter"], defaultValue: "month") ?? "month"

        return try await AiToolSupport.withSession(context) { session in
            let accountIds = context.scope?.accountIds ?? []
            let canonical = try AiToolSupport.canonicalCashflow(
                context.cache, session, from: from, to: to, groupBy: groupBy, accountIds: accountIds)
            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(canonical.rows.prefix(maxRows(context))))),
                ("meta", AiToolSupport.meta([
                    ("from", .string(from)),
                    ("to", .string(to)),
                    ("groupBy", .string(groupBy)),
                    ("currency", .string(canonical.currency)),
                    ("scopedAccountIds", .array(accountIds.map { WireValue.int($0) })),
                    ("renderAs", .string("line")),
                    ("xField", .string("bucket")),
                    ("yFields", .array([.string("income"), .string("spend"), .string("net")])),
                ], canonical.unconverted)),
            ]))
        }
    }

    // MARK: - getTopRecipients

    static let topRecipients = AiChatTools.Tool(
        name: "getTopRecipients",
        description:
            "Recipients ranked by total outgoing spend within a date range. Use for \"who do I pay the most\", \"top merchants\", etc.",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("from", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive (YYYY-MM-DD)"))]))),
                ("to", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive (YYYY-MM-DD)"))]))),
                ("topN", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Limit to top N recipients. Default 10.")),
                    ("minimum", .int(1)),
                    ("maximum", .int(100)),
                ]))),
            ]))),
            ("required", .array([.string("from"), .string("to")])),
        ]))
    ) { args, context in
        let from = try AiChatTools.requireDate(args["from"], "from")
        let to = try AiChatTools.requireDate(args["to"], "to")
        try AiChatTools.assertDateOrder(from, to)
        let topN = try AiChatTools.parsePositiveInt(args["topN"], "topN", min: 1, max: 100, defaultValue: 10) ?? 10

        return try await AiToolSupport.withSession(context) { session in
            let counted = try AiToolSupport.countedTransactions(context.cache, session, from: from, to: to)
            var unconverted = AggregationsArea.UnconvertedTally()

            var byRecipient: [String: (recipient: String, total: PrecisionDecimal, count: Int)] = [:]
            for (row, amount) in counted.spending(&unconverted) {
                let label = row.recipientName ?? AiToolSupport.unknownRecipientLabel
                var entry = byRecipient[label] ?? (label, .zero, 0)
                entry.total = entry.total.plus(amount)
                entry.count += 1
                byRecipient[label] = entry
            }

            let sorted = byRecipient.values
                .map { entry in
                    WireValue.object(WireObject([
                        ("recipient", .string(entry.recipient)),
                        ("total", .number(AiToolSupport.cents(entry.total))),
                        ("count", .int(entry.count)),
                    ]))
                }
                .sorted { lhs, rhs in
                    (lhs.objectValue?["total"]?.wireNumber ?? 0)
                        > (rhs.objectValue?["total"]?.wireNumber ?? 0)
                }
                .prefix(topN)

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(sorted.prefix(maxRows(context))))),
                ("meta", AiToolSupport.meta([
                    ("from", .string(from)),
                    ("to", .string(to)),
                    ("rowsScanned", .int(counted.rows.count)),
                    ("recipientCount", .int(byRecipient.count)),
                    ("currency", .string(counted.currency)),
                    ("renderAs", .string("bar")),
                    ("xField", .string("recipient")),
                    ("yField", .string("total")),
                ], unconverted)),
            ]))
        }
    }

    // MARK: - getTransactionsInRange

    static let transactionsInRange = AiChatTools.Tool(
        name: "getTransactionsInRange",
        description:
            "List raw transactions in a date range, optionally filtered by category or recipient. Use when user asks to see individual transactions, not an aggregate.",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("from", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive (YYYY-MM-DD)"))]))),
                ("to", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive (YYYY-MM-DD)"))]))),
                ("categoryId", .object(WireObject([("type", .string("integer")), ("description", .string("Optional category filter."))]))),
                ("recipientId", .object(WireObject([("type", .string("integer")), ("description", .string("Optional recipient filter."))]))),
                ("limit", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Max rows to return. Default 100, max 500.")),
                    ("minimum", .int(1)),
                    ("maximum", .int(500)),
                ]))),
            ]))),
            ("required", .array([.string("from"), .string("to")])),
        ]))
    ) { args, context in
        let from = try AiChatTools.requireDate(args["from"], "from")
        let to = try AiChatTools.requireDate(args["to"], "to")
        try AiChatTools.assertDateOrder(from, to)
        let limit = try AiChatTools.parsePositiveInt(args["limit"], "limit", min: 1, max: 500, defaultValue: 100) ?? 100
        let categoryId = try AiChatTools.parsePositiveInt(
            args["categoryId"], "categoryId", min: 1, max: 9_007_199_254_740_991)
        let recipientId = try AiChatTools.parsePositiveInt(
            args["recipientId"], "recipientId", min: 1, max: 9_007_199_254_740_991)

        return try await AiToolSupport.withSession(context) { session in
            // One row more than asked for tells whether there are more (A13-12).
            let rows = try AiToolSupport.fetchTransactionsInRange(
                context.cache, session, from: from, to: to, limit: limit + 1,
                categoryId: categoryId, recipientId: recipientId)
            let (shaped, currency) = try shapedList(session, context, rows, limit: limit)
            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(shaped)),
                ("meta", .object(WireObject([
                    ("from", .string(from)),
                    ("to", .string(to)),
                    ("categoryId", categoryId.map { WireValue.int($0) } ?? .null),
                    ("recipientId", recipientId.map { WireValue.int($0) } ?? .null),
                    ("totalFetched", .int(shaped.count)),
                    ("truncated", .bool(rows.count > shaped.count)),
                    ("currency", .string(currency)),
                    ("renderAs", .string("table")),
                ]))),
            ]))
        }
    }

    /// At most `limit` rows of a list, shaped, and the currency of their amounts.
    private static func shapedList(
        _ session: BackendSession, _ context: AiChatTools.Context, _ rows: [TransactionRow], limit: Int,
        withCategory: Bool = true
    ) throws -> (rows: [WireValue], currency: String) {
        let shown = try AiToolSupport.converted(
            context.cache, session, Array(rows.prefix(min(limit, maxRows(context)))))
        return (
            shown.rows.map { AiToolSupport.shapeTransaction($0, in: shown.currency, withCategory: withCategory) },
            shown.currency
        )
    }

    // MARK: - getMonthlyCategoryBreakdown

    static let monthlyCategoryBreakdown = AiChatTools.Tool(
        name: "getMonthlyCategoryBreakdown",
        description:
            "Top spending categories for each month in a date range. Use for \"what did I spend the most on each month\", \"category breakdown per month\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("from", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive (YYYY-MM-DD)"))]))),
                ("to", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive (YYYY-MM-DD)"))]))),
                ("topN", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Top N categories per month. Default 5, max 20.")),
                    ("minimum", .int(1)),
                    ("maximum", .int(20)),
                ]))),
            ]))),
            ("required", .array([.string("from"), .string("to")])),
        ]))
    ) { args, context in
        let from = try AiChatTools.requireDate(args["from"], "from")
        let to = try AiChatTools.requireDate(args["to"], "to")
        try AiChatTools.assertDateOrder(from, to)
        let topN = try AiChatTools.parsePositiveInt(args["topN"], "topN", min: 1, max: 20, defaultValue: 5) ?? 5

        return try await AiToolSupport.withSession(context) { session in
            let counted = try AiToolSupport.countedTransactions(context.cache, session, from: from, to: to)
            var unconverted = AggregationsArea.UnconvertedTally()
            let result = aggregateByMonthCategory(counted.spending(&unconverted), topN: topN)
            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(result.prefix(maxRows(context))))),
                ("meta", AiToolSupport.meta([
                    ("from", .string(from)),
                    ("to", .string(to)),
                    ("topN", .int(topN)),
                    ("currency", .string(counted.currency)),
                    ("renderAs", .string("table")),
                ], unconverted)),
            ]))
        }
    }

    /// `aggregateByMonthCategory`, over the spent amounts.
    static func aggregateByMonthCategory(
        _ spending: [(row: TransactionRow, amount: PrecisionDecimal)], topN: Int
    ) -> [WireValue] {
        var byMonth: [String: [String: (total: PrecisionDecimal, count: Int)]] = [:]
        for (row, amount) in spending {
            let month = AiToolSupport.bucketKey(row.date, "month")
            let category = AiToolSupport.categoryLabel(row)
            var monthMap = byMonth[month] ?? [:]
            var entry = monthMap[category] ?? (.zero, 0)
            entry.total = entry.total.plus(amount)
            entry.count += 1
            monthMap[category] = entry
            byMonth[month] = monthMap
        }

        var result: [WireValue] = []
        for month in byMonth.keys.sorted() {
            let top = (byMonth[month] ?? [:])
                .map { (category: $0.key, entry: $0.value) }
                .map { pair in
                    WireValue.object(WireObject([
                        ("month", .string(month)),
                        ("category", .string(pair.category)),
                        ("total", .number(AiToolSupport.cents(pair.entry.total))),
                        ("count", .int(pair.entry.count)),
                    ]))
                }
                .sorted { lhs, rhs in
                    (lhs.objectValue?["total"]?.wireNumber ?? 0)
                        > (rhs.objectValue?["total"]?.wireNumber ?? 0)
                }
                .prefix(topN)
            result.append(contentsOf: top)
        }
        return result
    }

    // MARK: - searchTransactions

    static let searchTransactions = AiChatTools.Tool(
        name: "searchTransactions",
        description:
            "Search transactions by text matching recipient name, memo, or category. Use when the user mentions a specific name, merchant, or keyword.",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("query", .object(WireObject([
                    ("type", .string("string")),
                    ("description", .string("Search text to match against recipient, memo, or category.")),
                ]))),
                ("from", .object(WireObject([("type", .string("string")), ("description", .string("Optional ISO date filter start (YYYY-MM-DD)."))]))),
                ("to", .object(WireObject([("type", .string("string")), ("description", .string("Optional ISO date filter end (YYYY-MM-DD)."))]))),
                ("limit", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Max results. Default 50, max 200.")),
                    ("minimum", .int(1)),
                    ("maximum", .int(200)),
                ]))),
            ]))),
            ("required", .array([.string("query")])),
        ]))
    ) { args, context in
        let rawQuery = AiChatTools.argText(args["query"])
        guard !TextWhitespace.trim(rawQuery).isEmpty else {
            throw AiChatTools.ToolValidationError(
                message: "query is required and must be non-empty", field: "query")
        }
        let searchQuery = TextWhitespace.trim(rawQuery)
        let limit = try AiChatTools.parsePositiveInt(args["limit"], "limit", min: 1, max: 200, defaultValue: 50) ?? 50
        let from = try AiChatTools.parseDate(args["from"], "from")
        let to = try AiChatTools.parseDate(args["to"], "to")
        try AiChatTools.assertDateOrder(from, to)

        return try await AiToolSupport.withSession(context) { session in
            let rows = try AiToolSupport.searchTransactions(
                session, search: searchQuery, from: from, to: to, limit: limit + 1)
            let (shaped, currency) = try shapedList(session, context, rows, limit: limit)
            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(shaped)),
                ("meta", .object(WireObject([
                    ("query", .string(searchQuery)),
                    ("from", from.map(WireValue.string) ?? .null),
                    ("to", to.map(WireValue.string) ?? .null),
                    ("count", .int(shaped.count)),
                    ("truncated", .bool(rows.count > shaped.count)),
                    ("currency", .string(currency)),
                    ("renderAs", .string("table")),
                ]))),
            ]))
        }
    }

    // MARK: - getLargestTransactions

    static let largestTransactions = AiChatTools.Tool(
        name: "getLargestTransactions",
        description:
            "Largest individual transactions in a date range by absolute amount. Use for \"biggest purchases\", \"largest payments\", \"biggest expenses\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("from", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive (YYYY-MM-DD)"))]))),
                ("to", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive (YYYY-MM-DD)"))]))),
                ("topN", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Number of transactions to return. Default 10, max 100.")),
                    ("minimum", .int(1)),
                    ("maximum", .int(100)),
                ]))),
                ("direction", .object(WireObject([
                    ("type", .string("string")),
                    ("enum", .array([.string("expense"), .string("income"), .string("both")])),
                    ("description", .string("Filter to expenses (negative), income (positive), or both. Default expense.")),
                ]))),
            ]))),
            ("required", .array([.string("from"), .string("to")])),
        ]))
    ) { args, context in
        let from = try AiChatTools.requireDate(args["from"], "from")
        let to = try AiChatTools.requireDate(args["to"], "to")
        try AiChatTools.assertDateOrder(from, to)
        let topN = try AiChatTools.parsePositiveInt(args["topN"], "topN", min: 1, max: 100, defaultValue: 10) ?? 10
        let direction = try AiChatTools.parseEnum(
            args["direction"], "direction", ["expense", "income", "both"], defaultValue: "expense") ?? "expense"

        return try await AiToolSupport.withSession(context) { session in
            let counted = try AiToolSupport.countedTransactions(context.cache, session, from: from, to: to)
            var unconverted = AggregationsArea.UnconvertedTally()

            // Ranked first: only the rows returned are shaped (consolidated-95 #68).
            var ranked = counted.amounts(
                where: { amount in
                    direction == "expense" ? amount.lt(.zero) : direction == "income" ? amount.gt(.zero) : true  // lint:allow string-literal-compare the tool direction literals
                }, &unconverted
            ).map { (row: $0.row, amount: $0.amount, size: $0.amount.abs.toNumber) }
            ranked.sort { $0.size > $1.size }

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(
                    ranked.prefix(topN).prefix(maxRows(context)).map {
                        AiToolSupport.shapeTransaction(.init(row: $0.row, amount: $0.amount), in: counted.currency)
                    })),
                ("meta", AiToolSupport.meta([
                    ("from", .string(from)),
                    ("to", .string(to)),
                    ("direction", .string(direction)),
                    ("currency", .string(counted.currency)),
                    ("renderAs", .string("table")),
                ], unconverted)),
            ]))
        }
    }

    // MARK: - getSpendTrendForCategory

    static let spendTrendForCategory = AiChatTools.Tool(
        name: "getSpendTrendForCategory",
        description:
            "Monthly spending trend for a specific category over the past N months. Use for \"how has my groceries spending changed\", \"trend for a category\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("categoryId", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("ID of the category to analyse. Use getCategories first if you only have the name.")),
                    ("minimum", .int(1)),
                ]))),
                ("months", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Number of past months to cover. Default 12, max 36.")),
                    ("minimum", .int(1)),
                    ("maximum", .int(36)),
                ]))),
            ]))),
            ("required", .array([.string("categoryId")])),
        ]))
    ) { args, context in
        let categoryId = try AiChatTools.requirePositiveInt(
            args["categoryId"], "categoryId", min: 1, max: 9_007_199_254_740_991)
        let months = try AiChatTools.parsePositiveInt(args["months"], "months", min: 1, max: 36, defaultValue: 12) ?? 12

        return try await AiToolSupport.withSession(context) { session in
            let to = session.today()
            let from = try CalendarDays.firstOfMonth(to, monthOffset: -(months - 1))

            let counted = try AiToolSupport.countedTransactions(
                context.cache, session, from: from, to: to, categoryId: categoryId)
            var unconverted = AggregationsArea.UnconvertedTally()

            var byMonth: [String: (bucket: String, total: PrecisionDecimal, count: Int)] = [:]
            for (row, amount) in counted.spending(&unconverted) {
                let key = AiToolSupport.bucketKey(row.date, "month")
                var entry = byMonth[key] ?? (key, .zero, 0)
                entry.total = entry.total.plus(amount)
                entry.count += 1
                byMonth[key] = entry
            }

            let series = byMonth.values
                .sorted { $0.bucket < $1.bucket }
                .map { entry in
                    WireValue.object(WireObject([
                        ("bucket", .string(entry.bucket)),
                        ("total", .number(AiToolSupport.cents(entry.total))),
                        ("count", .int(entry.count)),
                    ]))
                }

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(series.prefix(maxRows(context))))),
                ("meta", AiToolSupport.meta([
                    ("categoryId", .int(categoryId)),
                    ("from", .string(from)),
                    ("to", .string(to)),
                    ("months", .int(months)),
                    ("currency", .string(counted.currency)),
                    ("renderAs", .string("line")),
                    ("xField", .string("bucket")),
                    ("yField", .string("total")),
                ], unconverted)),
            ]))
        }
    }

    // MARK: - getYearOverYearComparison

    static let yearOverYearComparison = AiChatTools.Tool(
        name: "getYearOverYearComparison",
        description:
            "Compare spending by category between two calendar years. Use for \"how did 2025 compare to 2024\", \"year over year spending\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("year", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Primary year (e.g. 2025).")),
                    ("minimum", .int(2000)),
                    ("maximum", .int(2100)),
                ]))),
                ("prevYear", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Comparison year. Defaults to year - 1.")),
                    ("minimum", .int(2000)),
                    ("maximum", .int(2100)),
                ]))),
            ]))),
            ("required", .array([.string("year")])),
        ]))
    ) { args, context in
        let year = try AiChatTools.requirePositiveInt(args["year"], "year", min: 2000, max: 2100)
        let prevYear =
            try args["prevYear"] != nil
            ? AiChatTools.parsePositiveInt(args["prevYear"], "prevYear", min: 2000, max: 2100) ?? year - 1
            : year - 1

        return try await AiToolSupport.withSession(context) { session in
            var unconverted = AggregationsArea.UnconvertedTally()

            func sumByCategory(_ year: Int) throws -> [String: PrecisionDecimal] {
                let counted = try AiToolSupport.countedTransactions(
                    context.cache, session, from: "\(year)-01-01", to: "\(year)-12-31")
                var map: [String: PrecisionDecimal] = [:]
                for (row, amount) in counted.spending(&unconverted) {
                    let label = AiToolSupport.categoryLabel(row)
                    map[label] = (map[label] ?? .zero).plus(amount)
                }
                return map
            }

            let currMap = try sumByCategory(year)
            let prevMap = try sumByCategory(prevYear)

            let comparison = Set(currMap.keys).union(prevMap.keys)
                .map { category -> (category: String, curr: Double, prev: Double) in
                    let curr = AiToolSupport.cents(currMap[category] ?? .zero)
                    let prev = AiToolSupport.cents(prevMap[category] ?? .zero)
                    return (category, curr, prev)
                }
                .map { pair -> WireValue in
                    var object = WireObject()
                    object["category"] = .string(pair.category)
                    object[String(year)] = .number(pair.curr)
                    object[String(prevYear)] = .number(pair.prev)
                    let delta: Double = ((pair.curr - pair.prev) * 100).rounded() / 100
                    object["delta"] = .number(delta)
                    if pair.prev > 0 {
                        let percent: Double = ((delta / pair.prev) * 10_000).rounded() / 100
                        object["pctChange"] = .number(percent)
                    } else {
                        object["pctChange"] = .null
                    }
                    return WireValue.object(object)
                }
                .sorted {
                    ($0.objectValue?[String(year)]?.wireNumber ?? 0)
                        > ($1.objectValue?[String(year)]?.wireNumber ?? 0)
                }

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(comparison.prefix(maxRows(context))))),
                ("meta", AiToolSupport.meta([
                    ("year", .int(year)),
                    ("prevYear", .int(prevYear)),
                    ("currency", .string(try AiToolSupport.displayCurrency(context.cache, session))),
                    ("renderAs", .string("table")),
                ], unconverted)),
            ]))
        }
    }

    // MARK: - getUncategorisedTransactions

    static let uncategorisedTransactions = AiChatTools.Tool(
        name: "getUncategorisedTransactions",
        description:
            "List transactions that have no category assigned. Use for \"what transactions are uncategorised\", \"what needs categorising\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("limit", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Max rows. Default 50, max 200.")),
                    ("minimum", .int(1)),
                    ("maximum", .int(200)),
                ]))),
            ]))),
        ]))
    ) { args, context in
        let limit = try AiChatTools.parsePositiveInt(args["limit"], "limit", min: 1, max: 200, defaultValue: 50) ?? 50

        return try await AiToolSupport.withSession(context) { session in
            let (rows, total) = try AiToolSupport.uncategorisedTransactions(session, limit: limit)
            let (shaped, currency) = try shapedList(session, context, rows, limit: limit, withCategory: false)
            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(shaped)),
                ("meta", .object(WireObject([
                    ("total", .int(total)),
                    ("count", .int(shaped.count)),
                    ("truncated", .bool(total > shaped.count)),
                    ("currency", .string(currency)),
                    ("renderAs", .string("table")),
                ]))),
            ]))
        }
    }

    // MARK: - getNetCashflow

    static let netCashflow = AiChatTools.Tool(
        name: "getNetCashflow",
        description:
            "Net cashflow (income minus expenses) grouped by month or quarter. Use for \"am I net positive this quarter\", \"how much money came in vs went out\", \"cashflow trend\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("from", .object(WireObject([
                    ("type", .string("string")),
                    ("description", .string("Start date ISO 8601 (YYYY-MM-DD).")),
                    ("format", .string("date")),
                ]))),
                ("to", .object(WireObject([
                    ("type", .string("string")),
                    ("description", .string("End date ISO 8601 (YYYY-MM-DD).")),
                    ("format", .string("date")),
                ]))),
                ("groupBy", .object(WireObject([
                    ("type", .string("string")),
                    ("enum", .array([.string("month"), .string("quarter")])),
                    ("description", .string("Period granularity. Default month.")),
                ]))),
            ]))),
            ("required", .array([.string("from"), .string("to")])),
        ]))
    ) { args, context in
        let from = try AiChatTools.requireDate(args["from"], "from")
        let to = try AiChatTools.requireDate(args["to"], "to")
        try AiChatTools.assertDateOrder(from, to)
        let groupBy = try AiChatTools.parseEnum(
            args["groupBy"], "groupBy", ["month", "quarter"], defaultValue: "month") ?? "month"

        return try await AiToolSupport.withSession(context) { session in
            let accountIds = context.scope?.accountIds ?? []
            let canonical = try AiToolSupport.canonicalCashflow(
                context.cache, session, from: from, to: to, groupBy: groupBy, accountIds: accountIds)
            let shaped = canonical.rows.map { row in
                let object = row.objectValue ?? WireObject()
                return WireValue.object(WireObject([
                    ("period", object["bucket"] ?? .null),
                    ("income", object["income"] ?? .null),
                    ("expenses", object["spend"] ?? .null),
                    ("net", object["net"] ?? .null),
                ]))
            }

            var totalIncome = 0.0
            var totalExpenses = 0.0
            for row in shaped {
                totalIncome += row.objectValue?["income"]?.wireNumber ?? 0
                totalExpenses += row.objectValue?["expenses"]?.wireNumber ?? 0
            }

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(shaped.prefix(maxRows(context))))),
                ("meta", AiToolSupport.meta([
                    ("from", .string(from)),
                    ("to", .string(to)),
                    ("groupBy", .string(groupBy)),
                    ("totalIncome", .number(AiToolSupport.cents(AiToolSupport.dec(totalIncome)))),
                    ("totalExpenses", .number(AiToolSupport.cents(AiToolSupport.dec(totalExpenses)))),
                    ("totalNet", .number(AiToolSupport.cents(AiToolSupport.dec(totalIncome - totalExpenses)))),
                    ("currency", .string(canonical.currency)),
                    ("scopedAccountIds", .array(accountIds.map { WireValue.int($0) })),
                    ("renderAs", .string("bar")),
                    ("xField", .string("period")),
                    ("yField", .string("net")),
                ], canonical.unconverted)),
            ]))
        }
    }
}

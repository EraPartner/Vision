import Foundation
import VisionNativeCore

/// The portfolio-domain tools of `services/aiChat/tools/portfolio.ts`: the canonical
/// portfolio-summary calculation adapted into read-only tool results, with the dated tools
/// differencing full-history replays at both boundaries.
enum AiToolsPortfolio {
    static let tools: [AiChatTools.Tool] = [
        holdings, returnsForRange, dividendIncome, assetAllocation, unrealizedGains,
        bestWorstPerformers,
    ]

    /// `UNIT_BASED_ASSET_CLASSES` of `@vision/types/assetClasses`.
    static let unitBasedClasses: Set<String> = ["stock", "etf", "crypto", "metals"]

    /// `ASSET_CLASSES`, the tools' filter enum.
    static let assetClasses = AiToolsInsights.assetClasses

    private static func maxRows(_ context: AiChatTools.Context) -> Int {
        context.maxRows
    }

    /// One investment's canonical summary as the tools read it, from the response's
    /// per-investment json (the fields the identity and the metrics live in).
    struct Investment: Sendable {
        var id: Int
        var name: String
        var symbol: String?
        var assetClass: String
        var originalCurrency: String  // lint:allow raw-currency the holding own currency string, not a display currency
        var totalUnits: Double
        var currentPrice: Double
        var currentValue: Double
        var totalIncome: Double
        var totalFees: Double
        var totalTaxes: Double
        var totalDividends: Double
        var totalSellProceeds: Double
        var realizedGain: Double
        var unrealizedGain: Double
        /// Held, but without a price or an exchange rate: its value is unknown, not zero, and no
        /// total holds it (A13-24).
        var isUnvalued: Bool

        init(_ json: [String: JSONValue]) {
            func number(_ key: String) -> Double {
                switch json[key] {
                case .int(let value)?: return Double(value)
                case .double(let value)?: return value
                default: return 0
                }
            }
            func text(_ key: String) -> String {
                if case .string(let value)? = json[key] { return value }
                return ""
            }
            id = Int(number("id"))
            name = text("name")
            symbol = text("symbol").isEmpty ? nil : text("symbol")
            assetClass = text("asset_class")
            originalCurrency = text("originalCurrency")
            totalUnits = number("totalUnits")
            currentPrice = number("currentPrice")
            currentValue = number("currentValue")
            totalIncome = number("totalIncome")
            totalFees = number("totalFees")
            totalTaxes = number("totalTaxes")
            totalDividends = number("totalDividends")
            totalSellProceeds = number("totalSellProceeds")
            realizedGain = number("realizedGain")
            unrealizedGain = number("unrealizedGain")
            isUnvalued = json["valuationUnavailable"] == .bool(true)
                && (totalUnits > 0 || number("nativeCurrentValue") != 0)
        }
    }

    /// `loadCanonicalPortfolioSummary` of `_financialMetrics.ts`: the request-scoped
    /// canonical summary, its currency and totals.
    static func canonicalSummary(
        _ cache: AiChatTools.ToolCache?, _ session: BackendSession,
        throughDate: String? = nil, activeInvestmentsOnly: Bool = true
    ) throws -> (
        currency: String, summaries: [Investment], totalPortfolioValue: Double,
        totals: [String: JSONValue]
    ) {
        let currency = try AiToolSupport.displayCurrency(cache, session)
        let key =
            "portfolio-summary:\(currency):\(throughDate ?? "current"):\(activeInvestmentsOnly ? "active" : "all")"
        let build: @Sendable (BackendSession) throws -> PortfolioSummaryResponse.Result = { session in
            try PortfolioSummaryResponse.build(
                session, target: currency, activeInvestmentsOnly: activeInvestmentsOnly,
                throughDate: throughDate, figuresOnly: true)
        }
        let result: PortfolioSummaryResponse.Result
        if let cache {
            result = try cache.memoize(key, build, session)
        } else {
            result = try build(session)
        }
        let investments = result.summaries.map { Investment($0.json) }
        return (result.currency, investments, result.totalPortfolioValue, result.totals)
    }

    /// `meta`, naming the holdings whose value is unknown.
    private static func meta(_ fields: [(String, WireValue)], unvalued: [Investment]) -> WireValue {
        var meta = WireObject(fields)
        if !unvalued.isEmpty {
            meta["unavailableCount"] = .int(unvalued.count)
            meta["unavailableHoldings"] = .array(unvalued.map { .string($0.name) })
            meta["note"] = .string("These holdings have no price or exchange rate, so no total or percentage holds them.")
        }
        return .object(meta)
    }

    /// `previousDay`: the day before an inclusive range's start.
    static func previousDay(_ ymd: String) -> String {
        (try? CalendarDays.adding(-1, to: ymd)) ?? ymd
    }

    /// `loadRangeDeltas`: the per-investment metric deltas for an inclusive range, with the
    /// full history replayed at both boundaries.
    static func rangeDeltas(
        _ cache: AiChatTools.ToolCache?, _ session: BackendSession, from: String, to: String
    ) throws -> (currency: String, rows: [(current: Investment, previous: Investment?)]) {
        let through = try canonicalSummary(
            cache, session, throughDate: to, activeInvestmentsOnly: false)
        let before = try canonicalSummary(
            cache, session, throughDate: previousDay(from), activeInvestmentsOnly: false)
        var beforeById: [Int: Investment] = [:]
        for investment in before.summaries { beforeById[investment.id] = investment }
        let rows: [(current: Investment, previous: Investment?)] = through.summaries.map {
            (current: $0, previous: beforeById[$0.id])
        }
        return (through.currency, rows)
    }

    /// `metricDelta`.
    static func metricDelta(
        _ current: Investment?, _ previous: Investment?, _ value: (Investment) -> Double
    ) -> PrecisionDecimal {
        AiToolSupport.dec(current.map(value) ?? 0).minus(AiToolSupport.dec(previous.map(value) ?? 0))
    }

    // MARK: - getPortfolioHoldings

    static let holdings = AiChatTools.Tool(
        name: "getPortfolioHoldings",
        description:
            "Current portfolio holdings with market value per investment. Use for \"what do I own\", \"biggest position\", \"portfolio breakdown\".",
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

        return try await AiToolSupport.withSession(context) { session in
            let summary = try canonicalSummary(context.cache, session)
            let allowed = Set(context.scope?.investmentIds ?? [])
            var shaped: [WireValue] = []
            var unvalued: [Investment] = []
            for item in summary.summaries {
                guard allowed.isEmpty || allowed.contains(item.id) else { continue }
                if let assetClass, item.assetClass != assetClass { continue }
                if item.isUnvalued { unvalued.append(item) }
                guard item.isUnvalued || AiToolSupport.dec(item.currentValue).gt(.zero) else { continue }
                var holding = WireObject([
                    ("id", .int(item.id)),
                    ("name", .string(item.name)),
                    ("symbol", item.symbol.map(WireValue.string) ?? .null),
                    ("assetClass", .string(item.assetClass)),
                    ("currency", .string(summary.currency)),
                    ("originalCurrency", .string(item.originalCurrency)),
                    ("units", .number(item.totalUnits)),
                    ("currentPrice", item.isUnvalued ? .null : .number(item.currentPrice)),
                    ("marketValue", item.isUnvalued ? .null : .number(item.currentValue)),
                ])
                if item.isUnvalued { holding["valuationUnavailable"] = .bool(true) }
                shaped.append(.object(holding))
            }
            func value(_ holding: WireValue) -> Double {
                guard case .number(let value)? = holding.objectValue?["marketValue"] else { return 0 }
                return value
            }
            shaped.sort { value($0) > value($1) }

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(shaped.prefix(maxRows(context))))),
                ("meta", meta([
                    ("assetClass", assetClass.map(WireValue.string) ?? .string("all")),
                    ("totalPositions", .int(shaped.count)),
                    ("scopedInvestmentIds", .array((context.scope?.investmentIds ?? []).map { .int($0) })),
                    ("currency", .string(summary.currency)),
                    ("renderAs", .string("pie")),
                    ("labelField", .string("name")),
                    ("valueField", .string("marketValue")),
                ], unvalued: unvalued)),
            ]))
        }
    }

    // MARK: - getReturnsForRange

    static let returnsForRange = AiChatTools.Tool(
        name: "getReturnsForRange",
        description:
            "Per-investment income minus recorded fees and taxes in a date range. This is income, not investment return or price performance.",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("from", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive (YYYY-MM-DD)"))]))),
                ("to", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive (YYYY-MM-DD)"))]))),
                ("assetClass", .object(WireObject([
                    ("type", .string("string")),
                    ("enum", .array(assetClasses.map(WireValue.string))),
                    ("description", .string("Optional filter by asset class.")),
                ]))),
            ]))),
            ("required", .array([.string("from"), .string("to")])),
        ]))
    ) { args, context in
        let from = try AiChatTools.requireDate(args["from"], "from")
        let to = try AiChatTools.requireDate(args["to"], "to")
        try AiChatTools.assertDateOrder(from, to)
        let assetClass = try AiChatTools.parseEnum(args["assetClass"], "assetClass", assetClasses)

        return try await AiToolSupport.withSession(context) { session in
            let range = try rangeDeltas(context.cache, session, from: from, to: to)
            let allowed = Set(context.scope?.investmentIds ?? [])
            var rows: [WireValue] = []
            for (current, previous) in range.rows {
                guard allowed.isEmpty || allowed.contains(current.id) else { continue }
                if let assetClass, current.assetClass != assetClass { continue }
                let income = metricDelta(current, previous, \.totalIncome)
                let fees = metricDelta(current, previous, \.totalFees)
                let taxes = metricDelta(current, previous, \.totalTaxes)
                let costs = fees.plus(taxes)
                let incomeNumber = AiToolSupport.cents(income)
                let costsNumber = AiToolSupport.cents(costs)
                guard incomeNumber != 0 || costsNumber != 0 else { continue }
                rows.append(.object(WireObject([
                    ("id", .int(current.id)),
                    ("name", .string(current.name)),
                    ("symbol", current.symbol.map(WireValue.string) ?? .null),
                    ("assetClass", .string(current.assetClass)),
                    ("currency", .string(range.currency)),
                    ("income", .number(incomeNumber)),
                    ("costs", .number(costsNumber)),
                    ("netIncome", .number(AiToolSupport.cents(income.minus(costs)))),
                ])))
            }
            rows.sort {
                ($0.objectValue?["netIncome"]?.wireNumber ?? 0)
                    > ($1.objectValue?["netIncome"]?.wireNumber ?? 0)
            }

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(rows.prefix(maxRows(context))))),
                ("meta", .object(WireObject([
                    ("from", .string(from)),
                    ("to", .string(to)),
                    ("assetClass", assetClass.map(WireValue.string) ?? .string("all")),
                    ("positionsWithFlows", .int(rows.count)),
                    ("scopedInvestmentIds", .array((context.scope?.investmentIds ?? []).map { .int($0) })),
                    ("metric", .string("netIncome")),
                    ("currency", .string(range.currency)),
                    ("renderAs", .string("bar")),
                    ("xField", .string("name")),
                    ("yField", .string("netIncome")),
                ]))),
            ]))
        }
    }

    // MARK: - getDividendIncome

    static let dividendIncome = AiChatTools.Tool(
        name: "getDividendIncome",
        description:
            "Ordinary dividend income received in a date range, grouped by investment. Paired in-kind income is excluded and does not imply a tax classification. Use for \"how much did I earn in dividends\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("from", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive (YYYY-MM-DD)"))]))),
                ("to", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive (YYYY-MM-DD)"))]))),
            ]))),
            ("required", .array([.string("from"), .string("to")])),
        ]))
    ) { args, context in
        let from = try AiChatTools.requireDate(args["from"], "from")
        let to = try AiChatTools.requireDate(args["to"], "to")
        try AiChatTools.assertDateOrder(from, to)

        return try await AiToolSupport.withSession(context) { session in
            let range = try rangeDeltas(context.cache, session, from: from, to: to)
            var rows: [WireValue] = []
            var grandTotal = PrecisionDecimal.zero
            for (current, previous) in range.rows {
                let total = AiToolSupport.cents(metricDelta(current, previous, \.totalDividends))
                guard total != 0 else { continue }
                grandTotal = grandTotal.plus(AiToolSupport.dec(total))
                rows.append(.object(WireObject([
                    ("id", .int(current.id)),
                    ("name", .string(current.name)),
                    ("symbol", current.symbol.map(WireValue.string) ?? .null),
                    ("assetClass", .string(current.assetClass)),
                    ("currency", .string(range.currency)),
                    ("total", .number(total)),
                ])))
            }
            rows.sort {
                ($0.objectValue?["total"]?.wireNumber ?? 0)
                    > ($1.objectValue?["total"]?.wireNumber ?? 0)
            }

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(rows.prefix(maxRows(context))))),
                ("meta", .object(WireObject([
                    ("from", .string(from)),
                    ("to", .string(to)),
                    ("grandTotal", .number(AiToolSupport.cents(grandTotal))),
                    ("payingPositions", .int(rows.count)),
                    ("currency", .string(range.currency)),
                    ("renderAs", .string("bar")),
                    ("xField", .string("name")),
                    ("yField", .string("total")),
                ]))),
            ]))
        }
    }

    // MARK: - getAssetAllocation

    static let assetAllocation = AiChatTools.Tool(
        name: "getAssetAllocation",
        description:
            "Current portfolio allocation grouped by asset class (stock, etf, crypto, …). Use for \"my asset mix\", \"how diversified am I\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject())),
        ]))
    ) { _, context in
        try await AiToolSupport.withSession(context) { session in
            let summary = try canonicalSummary(context.cache, session)
            var byClass: [String: (assetClass: String, marketValue: PrecisionDecimal, positions: Int)] = [:]
            for item in summary.summaries {
                let marketValue = AiToolSupport.dec(item.currentValue)
                guard marketValue.gt(.zero) else { continue }
                let cls = item.assetClass.isEmpty ? "unknown" : item.assetClass
                var entry = byClass[cls] ?? (cls, .zero, 0)
                entry.marketValue = entry.marketValue.plus(marketValue)
                entry.positions += 1
                byClass[cls] = entry
            }

            let total = summary.totalPortfolioValue
            let rows = byClass.values
                .map { entry -> WireValue in
                    let value = AiToolSupport.cents(entry.marketValue)
                    return .object(WireObject([
                        ("assetClass", .string(entry.assetClass)),
                        ("marketValue", .number(value)),
                        ("positions", .int(entry.positions)),
                        ("percent", total > 0 ? .number(((value / total) * 10_000).rounded() / 100) : .number(0)),
                    ]))
                }
                .sorted {
                    ($0.objectValue?["marketValue"]?.wireNumber ?? 0)
                        > ($1.objectValue?["marketValue"]?.wireNumber ?? 0)
                }

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(rows.prefix(maxRows(context))))),
                ("meta", meta([
                    ("grandTotal", .number(total)),
                    ("classCount", .int(rows.count)),
                    ("currency", .string(summary.currency)),
                    ("renderAs", .string("pie")),
                    ("labelField", .string("assetClass")),
                    ("valueField", .string("marketValue")),
                ], unvalued: summary.summaries.filter(\.isUnvalued))),
            ]))
        }
    }

    // MARK: - getUnrealizedGains

    static let unrealizedGains = AiChatTools.Tool(
        name: "getUnrealizedGains",
        description:
            "Unrealized gain or loss per investment: cost basis from buy transactions vs current market value. Use for \"paper gains\", \"unrealized profit\", \"which positions are up or down\".",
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

        return try await AiToolSupport.withSession(context) { session in
            let summary = try canonicalSummary(context.cache, session)
            var rows: [WireValue] = []
            let unvalued = summary.summaries.filter {
                $0.isUnvalued && (assetClass == nil || $0.assetClass == assetClass)
            }
            for item in summary.summaries {
                if let assetClass, item.assetClass != assetClass { continue }
                guard AiToolSupport.dec(item.currentValue).gt(.zero) else { continue }
                let marketValue = AiToolSupport.dec(item.currentValue)
                let unrealized = AiToolSupport.dec(item.unrealizedGain)
                let costBasis = marketValue.minus(unrealized)
                let gainPercent: WireValue
                if costBasis.gt(.zero) {
                    let ratio = (try? unrealized.dividedBy(costBasis)) ?? PrecisionDecimal.zero
                    gainPercent = .number((ratio.times(PrecisionDecimal(10_000)).toNumber).rounded() / 100)
                } else {
                    gainPercent = .null
                }
                rows.append(.object(WireObject([
                    ("id", .int(item.id)),
                    ("name", .string(item.name)),
                    ("symbol", item.symbol.map(WireValue.string) ?? .null),
                    ("assetClass", .string(item.assetClass)),
                    ("currency", .string(summary.currency)),
                    ("originalCurrency", .string(item.originalCurrency)),
                    ("units", .number(item.totalUnits)),
                    ("costBasis", .number(AiToolSupport.cents(costBasis))),
                    ("marketValue", .number(item.currentValue)),
                    ("unrealizedGain", .number(item.unrealizedGain)),
                    ("gainPercent", gainPercent),
                ])))
            }
            rows.sort {
                ($0.objectValue?["unrealizedGain"]?.wireNumber ?? 0)
                    > ($1.objectValue?["unrealizedGain"]?.wireNumber ?? 0)
            }

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(rows.prefix(maxRows(context))))),
                ("meta", meta([
                    ("assetClass", assetClass.map(WireValue.string) ?? .string("all")),
                    ("positionsCount", .int(rows.count)),
                    ("currency", .string(summary.currency)),
                    ("renderAs", .string("bar")),
                    ("xField", .string("name")),
                    ("yField", .string("unrealizedGain")),
                ], unvalued: unvalued)),
            ]))
        }
    }

    // MARK: - getBestWorstPerformers

    static let bestWorstPerformers = AiChatTools.Tool(
        name: "getBestWorstPerformers",
        description:
            "Highest and lowest net investment income in a date range. This ranks income minus recorded fees and taxes, not price performance or total return.",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("from", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive (YYYY-MM-DD)"))]))),
                ("to", .object(WireObject([("type", .string("string")), ("description", .string("ISO date, inclusive (YYYY-MM-DD)"))]))),
                ("topN", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Number of best and worst to return each. Default 5, max 20.")),
                    ("minimum", .int(1)),
                    ("maximum", .int(20)),
                ]))),
                ("assetClass", .object(WireObject([
                    ("type", .string("string")),
                    ("enum", .array(assetClasses.map(WireValue.string))),
                    ("description", .string("Optional filter by asset class.")),
                ]))),
            ]))),
            ("required", .array([.string("from"), .string("to")])),
        ]))
    ) { args, context in
        let from = try AiChatTools.requireDate(args["from"], "from")
        let to = try AiChatTools.requireDate(args["to"], "to")
        try AiChatTools.assertDateOrder(from, to)
        let topN = try AiChatTools.parsePositiveInt(args["topN"], "topN", min: 1, max: 20, defaultValue: 5) ?? 5
        let assetClass = try AiChatTools.parseEnum(args["assetClass"], "assetClass", assetClasses)

        return try await AiToolSupport.withSession(context) { session in
            let range = try rangeDeltas(context.cache, session, from: from, to: to)
            struct Row {
                var id: Int
                var name: String
                var symbol: String?
                var assetClass: String
                var netIncome: Double
            }
            var all: [Row] = []
            for (current, previous) in range.rows {
                if let assetClass, current.assetClass != assetClass { continue }
                let income = metricDelta(current, previous, \.totalIncome)
                let costs = metricDelta(current, previous, \.totalFees)
                    .plus(metricDelta(current, previous, \.totalTaxes))
                let netIncome = AiToolSupport.cents(income.minus(costs))
                guard netIncome != 0 else { continue }
                all.append(
                    Row(id: current.id, name: current.name, symbol: current.symbol, assetClass: current.assetClass, netIncome: netIncome))
            }
            all.sort { $0.netIncome > $1.netIncome }

            let best = all.prefix(topN)
            let bestIds = Set(best.map(\.id))
            let worst = all.suffix(topN).reversed().filter { !bestIds.contains($0.id) }

            func row(_ row: Row, rank: String) -> WireValue {
                .object(WireObject([
                    ("id", .int(row.id)),
                    ("name", .string(row.name)),
                    ("symbol", row.symbol.map(WireValue.string) ?? .null),
                    ("assetClass", .string(row.assetClass)),
                    ("currency", .string(range.currency)),
                    ("netIncome", .number(row.netIncome)),
                    ("rank", .string(rank)),
                ]))
            }
            let data = best.map { row($0, rank: "best") } + worst.map { row($0, rank: "worst") }

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(data.prefix(maxRows(context))))),
                ("meta", .object(WireObject([
                    ("from", .string(from)),
                    ("to", .string(to)),
                    ("topN", .int(topN)),
                    ("assetClass", assetClass.map(WireValue.string) ?? .string("all")),
                    ("metric", .string("netIncome")),
                    ("currency", .string(range.currency)),
                    ("renderAs", .string("table")),
                ]))),
            ]))
        }
    }
}

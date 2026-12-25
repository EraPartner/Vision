import Foundation
import VisionNativeCore

/// `computeSankeyFlow` (`services/calculations/aggregation/sankey.ts`) over
/// `getSankeyAggregates` (`infoRepositorySankey.ts`): the year's money-flow graph — income
/// (and a funding gap) into the spending hub, each spending category out of it, and the
/// remainder to savings. Every amount converts at the rate of its own day, as in the monthly
/// summary and the category pivot (A10-10); the wire graph reconciles in integer cents so every
/// internal node is exactly flow-conserving.
enum SankeyArea {
    static let incomeNode = "__income__"
    static let spendingNode = "__spending__"
    static let fundingGapNode = "__funding_gap__"
    static let savingsNode = "__savings__"
    static let uncategorisedNode = "__uncategorised__"
    static let otherNode = "__other__"
    static let topN = 12

    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.GetSankey.self) { request in
            try await database.run { session in
                try AggregationsArea.envelope(session, data: .object(try SankeyArea.sankey(session, request: request)), source: "live")
            }
        }
    }

    /// The route: `sankeyQuery` (currency, the year filter, canonical exclusions) and the graph.
    static func sankey(_ session: BackendSession, request: InProcessRequest) throws -> WireObject {
        var issues: [String] = []
        let target = AggregationsArea.targetCurrency(request)
        let excludedCategoryIds = AggregationsArea.idList(request, "excluded_category_ids", &issues)
        let excludedRecipientIds = AggregationsArea.idList(request, "excluded_recipient_ids", &issues)
        let yearText = AggregationsArea.singleString(request, "year", &issues)
        try AggregationsArea.queryIssues(issues)
        // Years up to 2000 and unparseable values mean "no year filter".
        let yearFilter = IntegralDouble.parse(yearText ?? "").flatMap { Int(exactly: $0) }.flatMap { $0 > 2000 ? $0 : nil }
        return try sankey(
            session, target: target, excludedCategoryIds: excludedCategoryIds,
            excludedRecipientIds: excludedRecipientIds, yearFilter: yearFilter)
    }

    /// The sankey graph over typed options (ADR-276): the native service passes the values
    /// directly; the parity envelope keeps the query parse above. A `yearFilter` at or below
    /// 2000 means the current year.
    static func sankey(
        _ session: BackendSession, target: String, excludedCategoryIds: [Int], excludedRecipientIds: [Int],  // lint:allow raw-currency the normalized target currency of the route
        yearFilter: Int?
    ) throws -> WireObject {
        let year = yearFilter ?? (Int(session.today().prefix(4)) ?? 1970)

        let includeTransfers = try InsightsArea.settingIncludeTransfers(session)
        let excl = AggregationsArea.ExclusionClauses.build(
            excludedCategoryIds: excludedCategoryIds, excludedRecipientIds: excludedRecipientIds)
        let rows = try session.rows(
            """
            SELECT
              c.id AS category_id,
              CASE WHEN c.legacy_compatible
                   THEN c.general || ': ' || c.detail
                   ELSE c.path_name END AS category_name,
              t.date, t.currency,
              (dec_sign(t.amount) > 0) AS is_income,
              dec_sum(dec_abs(t.amount)) AS amount,
              count(*) AS cnt
            FROM transactions t
            LEFT JOIN recipients r ON t.recipient_id = r.id
            LEFT JOIN recipients pr ON r.primary_recipient_id = pr.id
            LEFT JOIN categories c ON COALESCE(t.category_id, r.default_category_id, pr.default_category_id) = c.id
            WHERE t.is_active = true
              \(includeTransfers ? "" : "AND t.is_transfer = false")
              AND t.date BETWEEN ts_date(?) AND ts_date(?)
              \(excl.whereClause)
            GROUP BY c.id, t.date, t.currency, (dec_sign(t.amount) > 0)
            """,
            [.text("\(year)-01-01"), .text("\(year)-12-31")])

        var tally = AggregationsArea.UnconvertedTally()
        var data = WireObject()
        data["year"] = .number(Double(year))
        guard !rows.isEmpty else {
            data["nodes"] = .array([])
            data["links"] = .array([])
            tally.fields(&data)
            return data
        }

        let converter = try AggregationsArea.RateConverter(
            session, target: target, currencies: try rows.map { try $0.text("currency") })

        var totalIncome = PrecisionDecimal.zero
        var spendingByCategory: [String: (id: String, label: String, value: PrecisionDecimal)] = [:]
        var categoryOrder: [String] = []
        for row in rows {
            let amount = (try? PrecisionDecimal.from(try row.text("amount")).toNumber) ?? 0
            let day = String(try row.text("date").prefix(10))
            guard let converted = converter.convert(abs(amount), from: try row.text("currency"), on: day) else {
                tally.note(try row.text("currency"), Int(Double((try? row.int64("cnt")) ?? 0)))
                continue
            }
            let eur = try PrecisionDecimal(converted)
            if (try? row.optionalInt64("is_income")) == 1 {
                totalIncome = totalIncome.plus(eur)
            } else {
                let categoryId = (try? row.optionalInt64("category_id")).flatMap { Int($0) }
                let id = categoryId == nil ? SankeyArea.uncategorisedNode : "cat:\(categoryId!)"
                let label = categoryId == nil ? SankeyArea.uncategorisedNode : (try? row.optionalText("category_name")) ?? String(categoryId!)  // lint:allow force-unwrap the non-nil branch of the same conditional
                if spendingByCategory[id] == nil { categoryOrder.append(id) }
                let current = spendingByCategory[id]
                spendingByCategory[id] = (id, label, (current?.value ?? .zero).plus(eur))
            }
        }
        tally.fields(&data)

        if totalIncome.isZero && spendingByCategory.isEmpty {
            data["nodes"] = .array([])
            data["links"] = .array([])
            return data
        }

        var sortedCategories = categoryOrder.compactMap { spendingByCategory[$0] }
            .map { (id: $0.id, label: $0.label, value: $0.value.toNumber) }
            .sorted { $0.value > $1.value }
        if sortedCategories.count > SankeyArea.topN {
            let otherTotal = sortedCategories.dropFirst(SankeyArea.topN).reduce(0) { $0 + $1.value }
            sortedCategories = Array(sortedCategories.prefix(SankeyArea.topN))
            if otherTotal > 0 {
                sortedCategories.append((SankeyArea.otherNode, SankeyArea.otherNode, otherTotal))
            }
        }

        // The wire graph reconciles in integer cents.
        func toCents(_ value: Double) throws -> Int { Int((DecimalMoney.roundMoney(try PrecisionDecimal(value)) * 100).rounded()) }
        func fromCents(_ cents: Int) throws -> Double { (try PrecisionDecimal(cents).dividedBy(PrecisionDecimal(100))).toNumber }
        let categoriesInCents = try sortedCategories.map { (id: $0.id, label: $0.label, cents: try toCents($0.value)) }
            .filter { $0.cents > 0 }
        let incomeCents = try toCents(totalIncome.toNumber)
        let spendingCents = categoriesInCents.reduce(0) { $0 + $1.cents }
        let savingsCents = Swift.max(0, incomeCents - spendingCents)
        let fundingGapCents = Swift.max(0, spendingCents - incomeCents)
        let incomeAppliedCents = Swift.min(incomeCents, spendingCents)

        var nodes: [WireValue] = [
            try node(SankeyArea.incomeNode, fromCents(incomeCents)),
        ]
        if fundingGapCents > 0 { nodes.append(try node(SankeyArea.fundingGapNode, fromCents(fundingGapCents))) }
        nodes.append(try node(SankeyArea.spendingNode, fromCents(spendingCents)))
        for category in categoriesInCents { nodes.append(try node(category.id, fromCents(category.cents), label: category.label)) }
        if savingsCents > 0 { nodes.append(try node(SankeyArea.savingsNode, fromCents(savingsCents))) }

        var links: [WireValue] = []
        if incomeAppliedCents > 0 {
            links.append(try link(SankeyArea.incomeNode, SankeyArea.spendingNode, fromCents(incomeAppliedCents)))
        }
        if fundingGapCents > 0 {
            links.append(try link(SankeyArea.fundingGapNode, SankeyArea.spendingNode, fromCents(fundingGapCents)))
        }
        for category in categoriesInCents {
            links.append(try link(SankeyArea.spendingNode, category.id, fromCents(category.cents)))
        }
        if savingsCents > 0 {
            links.append(try link(SankeyArea.incomeNode, SankeyArea.savingsNode, fromCents(savingsCents)))
        }

        data["nodes"] = .array(nodes)
        data["links"] = .array(links)
        return data
    }

    private static func node(_ id: String, _ value: Double, label: String? = nil) -> WireValue {
        .object(WireObject([
            ("id", .string(id)),
            ("label", .string(label ?? id)),
            ("value", ForecastJSON.number(value)),
        ]))
    }

    private static func link(_ source: String, _ target: String, _ value: Double) -> WireValue {
        .object(WireObject([
            ("source", .string(source)),
            ("target", .string(target)),
            ("value", ForecastJSON.number(value)),
        ]))
    }
}

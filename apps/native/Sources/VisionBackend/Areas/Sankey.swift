import Foundation
import VisionNativeCore

/// `computeSankeyFlow` (`services/calculations/aggregation/sankey.ts`) over
/// `getSankeyAggregates` (`infoRepositorySankey.ts`): the year's money-flow graph — income
/// (and a funding gap) into the spending hub, each spending category out of it, and the
/// remainder to savings. This endpoint converts with the latest stored rates only (one rate
/// per currency), so the SQL groups per (category, currency, sign); the wire graph reconciles
/// in integer cents so every internal node is exactly flow-conserving.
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
              t.currency,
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
            GROUP BY c.id, t.currency, (dec_sign(t.amount) > 0)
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

        // The latest-rate conversion: `amount` is `Math.abs(parseFloat(...))` of the grouped sum.
        var latest: [String: Double] = [:]
        for (currency, rate) in try AccountsArea.latestRatesToEur(session) { latest[currency] = rate.toNumber }
        func convert(_ amount: Double, _ currency: String) -> Double? {
            let from = AccountsArea.storedCurrencyCode(currency)
            let to = AccountsArea.storedCurrencyCode(target)
            if from == to { return amount }
            guard let fromRate = latest[from], fromRate != 0, let toRate = latest[to], toRate != 0 else { return nil }
            return (amount * fromRate) / toRate
        }

        var totalIncome = 0.0
        var spendingByCategory: [String: (id: String, label: String, value: Double)] = [:]
        var categoryOrder: [String] = []
        for row in rows {
            let amount = (try? PrecisionDecimal.from(try row.text("amount")).toNumber) ?? 0
            let converted = convert(abs(amount), try row.text("currency"))
            guard let eur = converted else {
                tally.note(try row.text("currency"), Int(Double((try? row.int64("cnt")) ?? 0)))
                continue
            }
            if (try? row.optionalInt64("is_income")) == 1 {
                totalIncome += eur
            } else {
                let categoryId = (try? row.optionalInt64("category_id")).flatMap { Int($0) }
                let id = categoryId == nil ? SankeyArea.uncategorisedNode : "cat:\(categoryId!)"
                let label = categoryId == nil ? SankeyArea.uncategorisedNode : (try? row.optionalText("category_name")) ?? String(categoryId!)  // lint:allow force-unwrap the non-nil branch of the same conditional
                if spendingByCategory[id] == nil { categoryOrder.append(id) }
                let current = spendingByCategory[id]
                spendingByCategory[id] = (id, label, (current?.value ?? 0) + eur)
            }
        }
        tally.fields(&data)

        if totalIncome == 0 && spendingByCategory.isEmpty {
            data["nodes"] = .array([])
            data["links"] = .array([])
            return data
        }

        var sortedCategories = categoryOrder.compactMap { spendingByCategory[$0] }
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
        let incomeCents = try toCents(totalIncome)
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

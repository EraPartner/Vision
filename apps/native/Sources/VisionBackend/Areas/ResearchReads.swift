import Foundation
import VisionNativeCore

/// `routes/research.ts`'s read routes (ADR-079): the provider-agnostic research surface over the
/// aggregator, one endpoint per capability-map data type, each answering the unified envelope
/// with its provenance `meta` (`provider`, `source`). The stable empty shapes keep the payload
/// consistent when a data type is unavailable.
enum ResearchReadsArea {
    /// `EMPTY_BY_TYPE`.
    static let emptySearch = JSONValue.object(["items": .array([])])
    static let emptyChart = JSONValue.object(["points": .array([])])
    static let emptyNews = JSONValue.object(["articles": .array([])])

    static func register(_ backend: inout InProcessBackend, stack: ResearchStack) {
        backend.serve(OpenAPIOperations.ResearchSearch.self) { request in
            let q = try Self.single(request, "q")
            guard !q.isEmpty else {
                return HandlerResult(
                    data: Self.emptySearch,
                    meta: ["provider": .null, "source": .string(ResearchStack.Source.live.rawValue)])
            }
            return Self.respond(
                try await stack.fetch(.search, symbol: q), empty: Self.emptySearch)
        }
        backend.serve(OpenAPIOperations.ResearchChart.self) { request in
            let symbol = try Self.required(request, "symbol", "symbol parameter required")
            let assetClass = try Self.single(request, "asset_class")
            let range = try Self.single(request, "range")
            let provider = try Self.single(request, "provider")
            return Self.respond(
                try await stack.fetch(
                    .chart, symbol: symbol, assetClass: Self.orNil(assetClass),
                    range: range.isEmpty ? "1mo" : range, provider: Self.orNil(provider)),
                empty: Self.emptyChart)
        }
        backend.serve(OpenAPIOperations.ResearchAnalyst.self) { request in
            let symbol = try Self.required(request, "symbol", "symbol parameter required")
            let assetClass = try Self.single(request, "asset_class")
            return Self.respond(
                try await stack.fetch(
                    .analyst, symbol: symbol, assetClass: Self.orNil(assetClass)),
                empty: nil)
        }
        backend.serve(OpenAPIOperations.ResearchNews.self) { request in
            let symbol = try Self.required(request, "symbol", "symbol parameter required")
            return Self.respond(
                try await stack.fetch(.news, symbol: symbol), empty: Self.emptyNews)
        }
        backend.serve(OpenAPIOperations.ResearchScorecard.self) { request in
            let symbol = try Self.required(request, "symbol", "symbol parameter required")
            let assetClass = try Self.single(request, "asset_class")
            let result = try await stack.fetchFundamentals(
                symbol: symbol, assetClass: Self.orNil(assetClass))
            if result.source == .unavailable {
                return HandlerResult(
                    data: .null,
                    meta: ["provider": .null, "source": .string(ResearchStack.Source.unavailable.rawValue)])
            }
            let fundamentals = result.data ?? .null
            let scorecard = FundamentalsScorecard.scorecard(fundamentals.objectValue)
            return HandlerResult(
                data: .object([
                    "symbol": .string(symbol),
                    "fundamentals": fundamentals.envelopeValue,
                    "scorecard": WireValue.object(scorecard).envelopeValue,
                ]),
                meta: [
                    "provider": result.provider.map(JSONValue.string) ?? .null,
                    "source": .string(result.source.rawValue),
                ])
        }
    }

    /// `respond`: the envelope with the provenance meta; an unavailable fetch answers the
    /// type's stable empty shape (the analyst's is the `undefined` that becomes `null`).
    static func respond(_ result: ResearchStack.FetchResult, empty: JSONValue?) -> HandlerResult {
        let data =
            result.source == .unavailable
            ? (empty ?? .null)
            : (result.data.map { $0.envelopeValue } ?? .null)
        return HandlerResult(
            data: data,
            meta: [
                "provider": result.provider.map(JSONValue.string) ?? .null,
                "source": .string(result.source.rawValue),
            ])
    }

    // MARK: - Query parsing

    /// `single`: absent answers "", a repeated key answers its first value, everything trimmed.
    static func single(_ request: InProcessRequest, _ name: String) throws -> String {
        let values = request.queryItems.filter { $0.name == name }
        guard let first = values.first else { return "" }
        return TextWhitespace.trim(first.value ?? "")
    }

    /// `optionalParam`'s non-empty form: `|| undefined` over the trimmed value.
    static func orNil(_ value: String) -> String? {
        value.isEmpty ? nil : value
    }

    /// `requiredParamSchema`: the trimmed value must be non-empty, with the param's own message.
    static func required(_ request: InProcessRequest, _ name: String, _ message: String) throws
        -> String
    {
        let value = try single(request, name)
        guard !value.isEmpty else { throw BackendHTTPError.validation(message) }
        return value
    }
}

/// `services/research/fundamentalsScorecard.ts` (Research Pillar D — ADR-081): the pure
/// heuristic rules engine over one merged fundamentals snapshot — per-metric flags with a
/// stable `code` and `reasonKey`, an overall 0–100 health score and its letter grade. Missing
/// fields are skipped, never penalized.
enum FundamentalsScorecard {
    /// `PENALTY` per severity.
    static let penalty: [String: Double] = ["ok": 0, "caution": 4, "warn": 9, "risk": 16]
    /// The worst-first order the flags are sorted by.
    static let severityOrder: [String: Int] = ["risk": 0, "warn": 1, "caution": 2, "ok": 3]

    /// `[severity, reason, benchmark, slug]`.
    typealias Verdict = (severity: String, reason: String, benchmark: String, slug: String)

    struct Rule: Sendable {
        let key: String
        let category: String
        let better: String
        let evaluate: @Sendable (Double) -> Verdict
    }

    static func verdict(
        _ severity: String, _ reason: String, _ benchmark: String, _ slug: String
    ) -> Verdict {
        (severity, reason, benchmark, slug)
    }

    static let rules: [Rule] = [
        Rule(key: "currentRatio", category: "liquidity", better: "higher") { v in
            if v < 1 {
                return Self.verdict(
                    "risk", "Current liabilities exceed current assets — short-term liquidity risk",
                    "≥ 1.5", "deficit")
            }
            if v < 1.5 {
                return Self.verdict("caution", "Thin short-term liquidity cushion", "≥ 1.5", "thin")
            }
            return Self.verdict("ok", "Adequate short-term liquidity", "≥ 1.5", "ok")
        },
        Rule(key: "quickRatio", category: "liquidity", better: "higher") { v in
            if v < 1 {
                return Self.verdict(
                    "warn", "Liquid assets alone do not cover current liabilities", "≥ 1", "uncovered")
            }
            return Self.verdict("ok", "Liquid assets cover current liabilities", "≥ 1", "ok")
        },
        Rule(key: "debtToEquity", category: "leverage", better: "lower") { v in
            if v < 0 {
                return Self.verdict("risk", "Negative shareholder equity", "< 1", "negativeEquity")
            }
            if v > 2 {
                return Self.verdict(
                    "risk", "High leverage — debt is more than double equity", "< 1", "high")
            }
            if v > 1 {
                return Self.verdict("warn", "Elevated leverage", "< 1", "elevated")
            }
            return Self.verdict("ok", "Leverage within a conservative range", "< 1", "ok")
        },
        Rule(key: "interestCoverage", category: "leverage", better: "higher") { v in
            if v < 1.5 {
                return Self.verdict(
                    "risk", "Operating income barely covers interest expense", "> 3", "thin")
            }
            if v < 3 {
                return Self.verdict("warn", "Modest interest coverage", "> 3", "modest")
            }
            return Self.verdict("ok", "Comfortable interest coverage", "> 3", "ok")
        },
        Rule(key: "profitMargin", category: "profitability", better: "higher") { v in
            if v < 0 {
                return Self.verdict("risk", "Company is unprofitable on a net basis", "> 5%", "unprofitable")
            }
            if v < 0.05 {
                return Self.verdict("caution", "Slim net margin", "> 5%", "slim")
            }
            return Self.verdict("ok", "Healthy net margin", "> 5%", "ok")
        },
        Rule(key: "operatingMargin", category: "profitability", better: "higher") { v in
            if v < 0 {
                return Self.verdict("warn", "Core operations are loss-making", "> 0%", "lossmaking")
            }
            return Self.verdict("ok", "Operations are profitable", "> 0%", "ok")
        },
        Rule(key: "grossMargin", category: "profitability", better: "higher") { v in
            if v < 0.2 {
                return Self.verdict(
                    "caution", "Thin gross margin leaves little room for opex", "> 20%", "thin")
            }
            return Self.verdict("ok", "Solid gross margin", "> 20%", "ok")
        },
        Rule(key: "returnOnEquity", category: "profitability", better: "higher") { v in
            if v < 0 {
                return Self.verdict("warn", "Negative return on equity", "> 8%", "negative")
            }
            if v < 0.05 {
                return Self.verdict("caution", "Low return on equity", "> 8%", "low")
            }
            return Self.verdict("ok", "Strong return on equity", "> 8%", "ok")
        },
        Rule(key: "freeCashFlow", category: "cashflow", better: "higher") { v in
            if v < 0 {
                return Self.verdict("warn", "Negative free cash flow — burning cash", "> 0", "negative")
            }
            return Self.verdict("ok", "Generates positive free cash flow", "> 0", "ok")
        },
        Rule(key: "fcfYield", category: "cashflow", better: "higher") { v in
            if v < 0 {
                return Self.verdict("warn", "Negative free-cash-flow yield", "> 2%", "negative")
            }
            if v < 0.02 {
                return Self.verdict(
                    "caution", "Low free-cash-flow yield relative to price", "> 2%", "low")
            }
            return Self.verdict("ok", "Attractive free-cash-flow yield", "> 2%", "ok")
        },
        Rule(key: "revenueGrowth", category: "growth", better: "higher") { v in
            if v < 0 {
                return Self.verdict("warn", "Revenue is shrinking year-over-year", "> 0%", "shrinking")
            }
            if v < 0.03 {
                return Self.verdict("caution", "Sluggish revenue growth", "> 0%", "sluggish")
            }
            return Self.verdict("ok", "Revenue is growing", "> 0%", "ok")
        },
        Rule(key: "earningsGrowth", category: "growth", better: "higher") { v in
            if v < 0 {
                return Self.verdict("caution", "Earnings are declining year-over-year", "> 0%", "declining")
            }
            return Self.verdict("ok", "Earnings are growing", "> 0%", "ok")
        },
        Rule(key: "pe", category: "valuation", better: "lower") { v in
            if v < 0 {
                return Self.verdict(
                    "warn", "No trailing earnings to value against (negative P/E)", "< 40", "noEarnings")
            }
            if v > 80 {
                return Self.verdict("warn", "Very high earnings multiple", "< 40", "veryHigh")
            }
            if v > 40 {
                return Self.verdict("caution", "Rich earnings multiple", "< 40", "rich")
            }
            return Self.verdict("ok", "Earnings multiple in a reasonable range", "< 40", "ok")
        },
        Rule(key: "pegRatio", category: "valuation", better: "lower") { v in
            if v <= 0 {
                return Self.verdict("caution", "PEG not meaningful (non-positive)", "< 2", "notMeaningful")
            }
            if v > 3 {
                return Self.verdict("warn", "Price looks expensive relative to growth", "< 2", "expensive")
            }
            if v > 2 {
                return Self.verdict("caution", "Price somewhat rich relative to growth", "< 2", "rich")
            }
            return Self.verdict("ok", "Price reasonable relative to growth", "< 2", "ok")
        },
        Rule(key: "priceToBook", category: "valuation", better: "lower") { v in
            if v > 10 {
                return Self.verdict(
                    "caution", "Trading at a steep premium to book value", "< 10", "premium")
            }
            return Self.verdict("ok", "Price-to-book within a normal range", "< 10", "ok")
        },
        Rule(key: "payoutRatio", category: "dividend", better: "lower") { v in
            if v > 1 {
                return Self.verdict(
                    "warn", "Dividend exceeds earnings — payout may be unsustainable", "< 80%", "unsustainable")
            }
            if v > 0.8 {
                return Self.verdict(
                    "caution", "High payout ratio leaves little earnings retained", "< 80%", "high")
            }
            return Self.verdict("ok", "Dividend comfortably covered by earnings", "< 80%", "ok")
        },
        Rule(key: "dividendYield", category: "dividend", better: "higher") { v in
            if v > 0.08 {
                return Self.verdict(
                    "caution", "Unusually high yield can signal a yield trap", "—", "yieldTrap")
            }
            return Self.verdict("ok", "Dividend yield in a normal range", "—", "ok")
        },
    ]

    /// `gradeFor`.
    static func grade(_ score: Double?) -> String {
        guard let score else { return "unknown" }
        if score >= 85 { return "strong" }
        if score >= 70 { return "healthy" }
        if score >= 55 { return "mixed" }
        if score >= 40 { return "weak" }
        return "poor"
    }

    /// `fundamentalsScorecard(fundamentals)`: the wire `Scorecard`.
    static func scorecard(_ fundamentals: WireObject?) -> WireObject {
        func empty() -> WireObject {
            WireObject([
                ("score", .null), ("grade", .string("unknown")), ("evaluated", .number(0)),
                (
                    "counts",
                    .object(
                        WireObject([
                            ("ok", .number(0)), ("caution", .number(0)), ("warn", .number(0)),
                            ("risk", .number(0)),
                        ]))
                ),
                ("flags", .array([])),
            ])
        }
        guard let object = fundamentals else { return empty() }
        var flags: [WireObject] = []
        var counts: [String: Double] = ["ok": 0, "caution": 0, "warn": 0, "risk": 0]
        var penaltySum = 0.0
        for rule in rules {
            guard let raw = object[rule.key], raw != .null else { continue }
            let value = raw.wireNumber
            guard value.isFinite else { continue }
            let verdict = rule.evaluate(value)
            flags.append(
                WireObject([
                    ("metric", .string(rule.key)),
                    ("category", .string(rule.category)),
                    ("better", .string(rule.better)),
                    ("value", .number(value)),
                    ("severity", .string(verdict.severity)),
                    ("code", .string("\(rule.key).\(verdict.severity)")),
                    ("reasonKey", .string("\(rule.key).\(verdict.slug)")),
                    ("reason", .string(verdict.reason)),
                    ("benchmark", .string(verdict.benchmark)),
                ]))
            counts[verdict.severity, default: 0] += 1
            penaltySum += penalty[verdict.severity] ?? 0
        }
        guard !flags.isEmpty else { return empty() }
        let score = TaxMath.min(100, TaxMath.max(0, NumberText.round(100 - penaltySum)))
        let sorted = flags.enumerated().sorted {
            let left = severityOrder[$0.element["severity"]?.stringValue ?? ""] ?? 3
            let right = severityOrder[$1.element["severity"]?.stringValue ?? ""] ?? 3
            return left != right ? left < right : $0.offset < $1.offset
        }.map { $0.element }
        return WireObject([
            ("score", .number(score)),
            ("grade", .string(grade(score))),
            ("evaluated", .number(Double(flags.count))),
            (
                "counts",
                .object(
                    WireObject([
                        ("ok", .number(counts["ok"] ?? 0)),
                        ("caution", .number(counts["caution"] ?? 0)),
                        ("warn", .number(counts["warn"] ?? 0)),
                        ("risk", .number(counts["risk"] ?? 0)),
                    ]))
            ),
            ("flags", .array(sorted.map { .object($0) })),
        ])
    }
}

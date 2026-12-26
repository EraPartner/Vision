import Foundation
import VisionNativeCore

/// `routes/research.ts`'s portfolio forecast (ADR-081): the route's own input assembly over the
/// pure `PortfolioProjection` core — the snake_case-only body schema with its cross-field rules,
/// the portfolio summary and the value snapshots the drift and volatility come from, and the
/// forward view through the aggregator's quote/analyst/fundamentals fetches. On-demand and
/// never persisted (the ADR-079 storage boundary); deterministic per seed.
enum ResearchForecastArea {
    static func register(_ backend: inout InProcessBackend, stack: ResearchStack) {
        backend.serve(OpenAPIOperations.ResearchPortfolioForecast.self) { request in
            let input = try Self.input(RequestBody.parseWire(request.body))
            let body = try await Self.run(input, stack: stack)
            return HandlerResult(data: WireValue.object(body).envelopeValue)
        }
    }

    /// The parsed route body, as `PortfolioForecastInput`.
    struct Input: Sendable {
        var horizonMonths: WireValue? = nil
        var monthlyContribution: WireValue? = nil
        var monthlyContributionSchedule: [Double]? = nil
        var paths: WireValue? = nil
        var forwardBlend: WireValue? = nil
        var method: String? = nil
        var targetValue: WireValue? = nil
        var goalMonth: WireValue? = nil
        var currency: String? = nil
        var seed: String? = nil
    }

    /// `portfolioForecastSchema`: the lenient number knobs (`Number()` at the service), the
    /// strict schedule, and the two cross-field rules whose messages name their fields.
    static func input(_ body: WireValue?) throws -> Input {
        let fields: WireObject
        if case .object(let object)? = body {
            fields = object
        } else {
            fields = WireObject()
        }
        // The effective horizon decides both cross-field rules.
        let requestedHorizon = fields["horizon_months"]?.wireNumber
        let horizon =
            (requestedHorizon ?? .nan).isFinite
            ? TaxMath.min(600, TaxMath.max(1, NumberText.round(requestedHorizon ?? 120)))
            : 120
        var schedule: [Double]? = nil
        if let raw = fields["monthly_contribution_schedule"], raw != .null {
            var parsed: [Double] = []
            var valid = true
            if case .array(let items) = raw, items.count <= 600 {
                for item in items {
                    guard case .number(let amount) = item, amount.isFinite, amount >= 0 else {
                        valid = false
                        break
                    }
                    parsed.append(amount)
                }
            } else {
                valid = false
            }
            guard valid, Double(parsed.count) <= horizon else {
                throw BackendHTTPError.validation(
                    "monthly_contribution_schedule must contain at most horizon_months non-negative amounts"
                )
            }
            schedule = parsed
        }
        let targetValue = fields["target_value"]?.wireNumber
        if let goalMonth = fields["goal_month"] {
            guard case .number(let month) = goalMonth, month == month.rounded(.down),
                month >= 1, month <= horizon,
                let target = targetValue, target.isFinite, target > 0
            else {
                throw BackendHTTPError.validation(
                    "goal_month must be within horizon_months and accompanied by a positive target_value"
                )
            }
        }
        let method = try ResearchMappingsArea.single(fields["method"])
        let currency = try ResearchMappingsArea.single(fields["currency"])
        let seed = try ResearchMappingsArea.single(fields["seed"])
        return Input(
            horizonMonths: fields["horizon_months"],
            monthlyContribution: fields["monthly_contribution"],
            monthlyContributionSchedule: schedule,
            paths: fields["paths"],
            forwardBlend: fields["forward_blend"],
            method: ["parametric", "block_bootstrap"].contains(method) ? method : nil,
            targetValue: fields["target_value"],
            goalMonth: fields["goal_month"],
            currency: currency.isEmpty ? nil : currency,
            seed: seed.isEmpty ? nil : seed)
    }

    /// The projection core's numeric view of one knob: `Number(value)`.
    static func number(_ value: WireValue?) -> Double? {
        guard let value else { return nil }
        return value.wireNumber
    }

    /// `runPortfolioForecast` with its default dependencies: the portfolio summary, the value
    /// snapshots, the aggregator's forward view and today, in the app timezone.
    static func run(_ input: Input, stack: ResearchStack) async throws -> WireObject {
        let currency = UnicodeCase.uppercased(input.currency ?? "EUR")
        let projectionInput = PortfolioProjection.Input(
            horizonMonths: number(input.horizonMonths),
            monthlyContribution: number(input.monthlyContribution),
            monthlyContributionSchedule: input.monthlyContributionSchedule,
            paths: number(input.paths),
            forwardBlend: number(input.forwardBlend),
            method: input.method,
            targetValue: number(input.targetValue),
            goalMonth: number(input.goalMonth),
            currency: input.currency,
            seed: input.seed)

        let summary = try await stack.database.run { session -> PortfolioProjection.Summary in
            let built = try PortfolioSummaryResponse.build(session, target: currency, figuresOnly: true)
            func total(_ key: String) -> Double {
                guard let value = built.totals[key] else { return .nan }
                switch value {
                case .int(let number): return Double(number)
                case .double(let number): return number
                default: return .nan
                }
            }
            let holdings = built.summaries.map { summary -> PortfolioProjection.Holding in
                PortfolioProjection.Holding(
                    id: summary.json["id"].map { Self.projectionNumber($0) } ?? .number(Double(summary.id)),
                    symbol: summary.json["symbol"]?.stringValue,
                    assetClass: summary.assetClass,
                    currentValue: summary.currentValue,
                    ticker: Self.yahooTicker(summary.json))
            }
            return PortfolioProjection.Summary(
                totalPortfolioValue: total("totalPortfolioValue"),
                totalInvested: total("totalInvested"), holdings: holdings)
        }
        let snapshots = try await stack.database.run { session -> [PortfolioProjection.Snapshot] in
            try session.rows(
                """
                SELECT * FROM portfolio_performance_snapshots
                WHERE currency = ? AND snapshot_date >= ? AND snapshot_date <= ?
                ORDER BY snapshot_date ASC
                """,
                [.text(currency), .text("2000-01-01"), .text(session.today())])
                .map { row in
                    PortfolioProjection.Snapshot(
                        value: PortfolioSummaryResponse.decimal(try? row.optionalText("value")).toNumber,
                        invested: PortfolioSummaryResponse.decimal(try? row.optionalText("invested"))
                            .toNumber)
                }
        }
        let today = try await stack.database.run { session in session.today() }
        // The forward view is fetched up front for every eligible holding, as the projection's
        // per-holding enrichment needs it; the pure core stays synchronous over the answers.
        // Only what the projection reads is fetched: nothing when it will answer unavailable
        // (no value or too little history), and only the largest holdings it keeps (Astra
        // audit-102 #74).
        var providerData: [String: PortfolioProjection.ProviderData] = [:]
        let blend = number(input.forwardBlend) ?? 0
        let (history, _) = PortfolioProjection.flowAdjustedLogReturns(
            snapshots.map(\.value), invested: snapshots.map(\.invested))
        let projects = summary.totalPortfolioValue > 0 && history.count >= 2
        if (blend.isFinite ? blend : 0) > 0, projects {
            let ranked = summary.holdings.enumerated().filter { $0.element.currentValue > 0 }
                .sorted {
                    $0.element.currentValue != $1.element.currentValue
                        ? $0.element.currentValue > $1.element.currentValue : $0.offset < $1.offset
                }
                .prefix(PortfolioProjection.maximumForwardHoldings).map(\.element)
            for holding in ranked {
                guard let symbol = holding.researchSymbol, !symbol.isEmpty,
                    PortfolioProjection.forwardEligible.contains(
                        UnicodeCase.lowercased(holding.assetClass ?? ""))
                else { continue }
                guard providerData[symbol] == nil else { continue }
                func data(_ result: ResearchStack.FetchResult?) -> WireObject? {
                    guard let result, result.source != .unavailable else { return nil }
                    return result.data?.objectValue
                }
                let quote = try? await stack.fetch(.quote, symbol: symbol, assetClass: "stock")
                let analyst = try? await stack.fetch(.analyst, symbol: symbol, assetClass: "stock")
                let fundamentals = try? await stack.fetch(
                    .fundamentals, symbol: symbol, assetClass: "stock")
                providerData[symbol] = PortfolioProjection.ProviderData(
                    quote: data(quote), analyst: data(analyst), fundamentals: data(fundamentals))
            }
        }
        return try PortfolioProjection.run(
            projectionInput,
            summary: summary,
            snapshots: snapshots,
            today: today,
            providers: { symbol in providerData[symbol] ?? PortfolioProjection.ProviderData() })
    }

    /// The ticker of a holding priced by Yahoo, as the price refresh asks for it: LVMH can be `MC` at
    /// the broker and `MC.PA` at Yahoo, where `MC` is another company.
    private static func yahooTicker(_ holding: [String: JSONValue]) -> String? {
        let isYahoo = holding["price_provider"]?.stringValue == "yahoo"  // lint:allow string-literal-compare the recorded provider name, from the investment column
        guard isYahoo else { return nil }
        let ticker = PriceProviders.yahooSymbol(
            .init(symbol: holding["symbol"]?.stringValue, providerID: holding["price_provider_id"]?.stringValue))
        return ticker.isEmpty ? nil : ticker
    }

    /// The summary's `id` as the projection keys holdings by.
    static func projectionNumber(_ value: JSONValue) -> WireValue {
        switch value {
        case .int(let number): return .number(Double(number))
        case .double(let number): return .number(number)
        case .string(let text): return .string(text)
        default: return .null
        }
    }
}

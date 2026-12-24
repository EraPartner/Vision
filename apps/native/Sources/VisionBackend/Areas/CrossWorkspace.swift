import Foundation
import VisionNativeCore

/// `services/portfolio/allocationAnalytics.ts` — the parts the rebalance path uses:
/// `CLASSIC_PORTFOLIOS`, `REBALANCE_TARGET_ALIASES`, `foldTargetSleeves`, `normalizeWeights`.
enum AllocationAnalytics {
    /// `nanToZero` of `lib/math.ts`: a number that is not NaN, else 0.
    static func nanToZero(_ value: Double) -> Double {
        value.isNaN ? 0 : value
    }

    /// `CLASSIC_PORTFOLIOS`, in declaration order.
    static let classicPortfolios: [(name: String, weights: [(String, Double)])] = [
        ("sixty_forty", [("stocks", 0.6), ("bonds", 0.4)]),
        ("all_weather", [("stocks", 0.3), ("bonds", 0.55), ("gold", 0.075), ("commodities", 0.075)]),
        ("three_fund", [("stocks", 0.48), ("intl_stocks", 0.12), ("bonds", 0.4)]),
        ("awesome", [("real_estate", 0.2), ("stocks", 0.2), ("gold", 0.2), ("bonds", 0.2), ("savings", 0.2)]),
    ]

    /// `Object.hasOwn(MODEL_PORTFOLIOS, model)`: own keys only, so "toString" never matches.
    static func modelWeights(_ model: String) -> [(String, Double)]? {
        classicPortfolios.first { $0.name == model }?.weights
    }

    /// `REBALANCE_TARGET_ALIASES`.
    static let rebalanceTargetAliases: [String: String] = ["commodities": "gold", "intl_stocks": "stocks"]

    /// `foldTargetSleeves`: alias the target sleeves onto the representable vocabulary,
    /// summing weights that fold onto the same sleeve, in first-seen order.
    static func foldTargetSleeves(_ weights: [(String, Double)]) -> [(String, Double)] {
        var folded = WireObject()
        for (sleeve, weight) in weights {
            let key = rebalanceTargetAliases[sleeve] ?? sleeve
            let current = folded[key]?.wireNumber ?? 0
            folded[key] = .number(nanToZero(current) + nanToZero(weight))
        }
        return folded.entries.map { ($0.0, $0.1.wireNumber) }
    }

    /// `normalizeWeights`: values sum to 1, a no-op when the sum is not positive.
    static func normalizeWeights(_ weights: [(String, Double)]) -> [(String, Double)] {
        let sum = weights.reduce(0) { $0 + nanToZero($1.1) }
        if sum <= 0 { return weights }
        return weights.map { ($0.0, nanToZero($0.1) / sum) }
    }
}

/// `services/crossWorkspaceAnalytics.ts`: the pure cash math of the rebalance.
enum CrossWorkspaceAnalytics {
    /// `resolveDeployableCash`: negative cash floors at 0, a cap clamps to [0, available],
    /// and the answer rounds half-even to cents.
    static func resolveDeployableCash(availableCash: Double, cap: Double?) throws -> Double {
        let avail = try PrecisionDecimal.from(SQLArguments.wireText(availableCash))
        let base = avail.lt(.zero) ? PrecisionDecimal.zero : avail
        guard let cap else { return DecimalMoney.roundToCents(base).toNumber }
        var capped = try PrecisionDecimal.from(SQLArguments.wireText(cap))
        if capped.lt(.zero) { capped = .zero }
        if capped.gt(base) { capped = base }
        return DecimalMoney.roundToCents(capped).toNumber
    }

    /// `rebalanceDeployment`: deploy the cash into underweight sleeves in proportion to
    /// shortfall, largest-remainder rounded so the parts sum to the deployable amount
    /// exactly.
    static func rebalanceDeployment(
        actualValues: [(String, Double)], targetWeights: [(String, Double)], availableCash: Double
    ) throws -> [(String, Double)] {
        let cash = try PrecisionDecimal.from(SQLArguments.wireText(availableCash))
        if cash.lte(.zero) { return [] }
        var actualTotal = PrecisionDecimal.zero
        for (_, value) in actualValues {
            actualTotal = actualTotal.plus(try PrecisionDecimal.from(SQLArguments.wireText(value)))
        }
        let totalAfter = actualTotal.plus(cash)

        var shortfalls: [(String, PrecisionDecimal)] = []
        var shortfallSum = PrecisionDecimal.zero
        for (sleeve, weight) in targetWeights {
            let desired = totalAfter.times(try PrecisionDecimal.from(SQLArguments.wireText(weight)))
            let actual = try PrecisionDecimal.from(
                SQLArguments.wireText(actualValues.first { $0.0 == sleeve }?.1 ?? 0))
            let short = desired.minus(actual)
            if short.gt(.zero) {
                shortfalls.append((sleeve, short))
                shortfallSum = shortfallSum.plus(short)
            }
        }
        if shortfallSum.lte(.zero) { return [] }

        let deployable = cash.gt(shortfallSum) ? shortfallSum : cash

        var out: [(String, Double)] = []
        var allocated = PrecisionDecimal.zero
        for (sleeve, short) in shortfalls {
            let amount = DecimalMoney.roundToCents(try deployable.times(short).dividedBy(shortfallSum))
            out.append((sleeve, amount.toNumber))
            allocated = allocated.plus(amount)
        }
        // The rounding difference goes to the largest shortfall. One too large to take from it
        // carries on to the next, so no purchase turns negative (Astra report 12 #17). Swift only:
        // the TypeScript takes it all from the first.
        var residual = DecimalMoney.roundToCents(deployable.minus(allocated))
        let bySize = shortfalls.indices.sorted {
            shortfalls[$0].1.gt(shortfalls[$1].1) || (!shortfalls[$1].1.gt(shortfalls[$0].1) && $0 < $1)
        }
        for index in bySize where !residual.isZero {
            let current = try PrecisionDecimal.from(SQLArguments.wireText(out[index].1))
            let updated = PrecisionDecimal.max(.zero, DecimalMoney.roundToCents(current.plus(residual)))
            residual = residual.minus(updated.minus(current))
            out[index].1 = updated.toNumber
        }
        return out
    }
}

/// `services/commitmentAwareCash.ts`: the pure projection.
enum CommitmentAwareCashCore {
    /// `a.localeCompare(b)` as the day-key sort predicate.
    static func precedes(_ a: String, _ b: String) -> Bool {
        a.compare(b, locale: Locale(identifier: "en")) == .orderedAscending
    }

    /// The fields of `projectCommitmentAwareCash`'s answer.
    struct Projection: Sendable {
        var currentCash: Double
        var reserveFloor: Double
        var minimumProjectedBalance: Double
        var minimumDate: String
        var candidateCashCap: Double
        var occurrenceCount: Int
    }

    static func project(
        currentCash: Double, reserveFloor: Double, today: String, horizonEnd: String,
        occurrences: [(date: String, amount: Double)]
    ) throws -> Projection {
        let starting = try PrecisionDecimal.from(SQLArguments.wireText(currentCash))
        let floor = try PrecisionDecimal.from(SQLArguments.wireText(reserveFloor))
        if starting.toNumber.isNaN || floor.toNumber.isNaN || floor.lt(.zero) {
            throw CashEstimateUnavailable(
                message: "Current cash and reserve floor must be finite; reserve floor cannot be negative")
        }

        var byDay: [String: PrecisionDecimal] = [:]
        var dayOrder: [String] = []
        for occurrence in occurrences {
            if occurrence.date > horizonEnd { continue }
            let day = occurrence.date < today ? today : occurrence.date
            let amount = try PrecisionDecimal.from(SQLArguments.wireText(occurrence.amount))
            if amount.toNumber.isNaN {
                throw CashEstimateUnavailable(message: "Planned amount must be finite")
            }
            if byDay[day] == nil { dayOrder.append(day) }
            byDay[day] = (byDay[day] ?? PrecisionDecimal.zero).plus(amount)
        }

        var balance = starting
        var minimum = starting
        var minimumDate = today
        for day in dayOrder.sorted(by: precedes) {
            balance = balance.plus(byDay[day] ?? PrecisionDecimal.zero)
            if balance.lt(minimum) {
                minimum = balance
                minimumDate = day
            }
        }

        let room = minimum.minus(floor)
        return Projection(
            currentCash: DecimalMoney.roundToCents(starting).toNumber,
            reserveFloor: DecimalMoney.roundToCents(floor).toNumber,
            minimumProjectedBalance: DecimalMoney.roundToCents(minimum).toNumber,
            minimumDate: minimumDate,
            candidateCashCap: DecimalMoney.roundToCents(room.gt(.zero) ? room : PrecisionDecimal.zero).toNumber,
            occurrenceCount: occurrences.count)
    }
}

/// `routes/crossWorkspace.ts` (ADR-098): `POST /api/cross-workspace/rebalance` and
/// `POST /api/cross-workspace/commitment-aware-cash`, over the pure cores above, the
/// target resolution of `services/portfolio/rebalanceTargets.ts` and the data assembly of
/// `services/crossWorkspaceDataService.ts` and `services/commitmentAwareCashService.ts`.
///
/// Bun caches over the area's tables (ADR-270 decision 4): the currency rate cache
/// (`services/currency/currencyConversionService.ts`) re-validates on `PRAGMA
/// data_version` and both routes read the latest stored rows through it; nothing Swift
/// writes here can leave it stale.
/// The 500 the cash estimate throws (`Error`/`RangeError` in TypeScript, masked by the
/// error handler in production).
struct CashEstimateUnavailable: Error { let message: String }

enum CrossWorkspaceArea {
    /// `HORIZON_DAYS`.
    static let horizonDays = 90
    /// `conversionCurrencies.delete("EUR")`.
    private static let euroCode = "EUR"

    static func register(_ backend: inout InProcessBackend, database: BackendDatabase) {
        backend.serve(OpenAPIOperations.ComputeCommitmentAwareCash.self) { request in
            let input = try commitmentAwareCashBody(RequestBody.parseWire(request.body) ?? WireValue.object(WireObject()))
            return try await database.run { session in
                try CrossWorkspaceArea.commitmentAwareCash(session, input)
            }
        }
        backend.serve(OpenAPIOperations.ComputeRebalance.self) { request in
            let body = try rebalanceBody(RequestBody.parseWire(request.body) ?? WireValue.object(WireObject()))
            return try await database.run { session in
                try HandlerResult(try CrossWorkspaceArea.rebalance(session, body))
            }
        }
    }

    // MARK: - POST /api/cross-workspace/commitment-aware-cash

    /// `commitmentAwareCashBodySchema`: `{ reserveFloor?, currency? }`, unknown keys stripped.
    /// Both fields' issues carry the custom message of the schema's `error` parameter.
    static func commitmentAwareCashBody(_ value: WireValue?) throws -> (reserveFloor: Double, currency: String?) {
        let payload = ValidationSchema
            .object(
            [
                (
                    "reserveFloor",
                    ValidationSchema.transform(
                        ValidationSchema.checked(
                            ValidationSchema.errored(
                                ValidationSchema.number,
                                "must be a non-negative finite number"
                            ),
                            [
                                .refine("must be a non-negative finite number") { number in
                                    guard let number else { return true }
                                    let value = number.wireNumber
                                    return !value.isNaN && value >= 0
                                },
                            ]
                        ).nullish
                    ) { number, _ in .number(number?.wireNumber ?? 0) }
                ),
                (
                    "currency",
                    ValidationSchema.checked(
                        ValidationSchema.errored(ValidationSchema.string, "must be a three-letter code"),
                        [
                            // `/^[A-Z]{3}$/i`: exactly three ASCII letters. A regex `$` would
                            // also accept a trailing newline, which JavaScript's does not.
                            .format("must be a three-letter code") { text in
                                text.unicodeScalars.count == 3
                                    && text.unicodeScalars.allSatisfy { ("A"..."Z").contains($0) || ("a"..."z").contains($0) }
                            },
                        ]
                    ).optional
                ),
            ], .strip)
            .run(ValidationPayload(value: value))
        guard payload.issues.isEmpty, case .object(let object)? = payload.value else {
            throw BackendHTTPError.validation(payload.issues.map(\.formatted).joined(separator: "; "))
        }
        let reserveFloor = object["reserveFloor"]?.wireNumber ?? 0
        let currency = object["currency"]?.stringValue
        return (reserveFloor, currency)
    }

    /// `computeCommitmentAwareCash`.
    static func commitmentAwareCash(
        _ session: BackendSession, _ input: (reserveFloor: Double, currency: String?)
    ) throws -> Answer<RebalanceCashProjection> {
        let today = session.today()
        let horizonEnd = try CalendarDays.adding(horizonDays, to: today)
        let target = (input.currency ?? "EUR").uppercased()

        let stored = try latestStoredRates(session)
        var rates: [String: Double] = [:]
        for row in stored { rates[row.code] = row.rate }
        rates["EUR"] = 1

        let assembled = try assembleRebalanceInputs(session, currency: target, rates: rates)

        var occurrences: [(date: String, amount: Double, currency: String)] = []
        for row in try PlannedArea.commitments(session, horizonEnd: horizonEnd) {
            // A spending cap must not depend on future income arriving as planned:
            // `if (Number(row.amount) >= 0) continue` keeps only the outflows.
            let amount = NumberText.fromString(row.amount)
            if amount >= 0 { continue }
            let remaining = row.maxOccurrences.map { max(0, $0 - row.executionCount) }
            if remaining == 0 { continue }
            let lastDate = row.recurrenceEndDate
            let dates = try Recurrence.expandOccurrences(
                row: (row.plannedDate, row.isRecurring, row.recurrencePattern),
                recurrenceDay: row.recurrenceDay, horizonYmd: horizonEnd,
                maxOccurrences: min(remaining ?? 500, 500))
            var nextDate: String?
            // A row without max_occurrences has Infinity remaining, so it is over 500.
            if row.isRecurring, remaining.map({ $0 > 500 }) ?? true, dates.count == 500, let lastExpanded = dates.last {
                nextDate = try Recurrence.nextOccurrenceYmd(
                    lastExpanded, row.recurrencePattern,
                    anchorDay: Recurrence.anchorDay(row.plannedDate, stored: row.recurrenceDay))
            }
            if let nextDate, nextDate <= horizonEnd, lastDate == nil || nextDate <= lastDate ?? nextDate {
                throw CashEstimateUnavailable(
                    message: "Cash estimate unavailable: recurring item exceeds expansion limit")
            }
            let sourceCurrency = AccountsArea.storedCurrencyCode(row.currency).uppercased()
            for date in dates {
                if let lastDate, date > lastDate { break }
                occurrences.append((date, amount, sourceCurrency))
            }
        }

        var conversionCurrencies = [target]
        conversionCurrencies.append(contentsOf: assembled.cashCurrencies)
        conversionCurrencies.append(contentsOf: occurrences.map { $0.currency })
        if !conversionCurrencies.contains(where: { $0 != target }) {
            conversionCurrencies.removeAll()
        }
        conversionCurrencies.removeAll { $0 == Self.euroCode }
        if !conversionCurrencies.isEmpty {
            let cutoff = try CalendarDays.adding(-7, to: today)
            for code in Set(conversionCurrencies).sorted() {
                guard let rate = rates[code], rate.isFinite, rate > 0 else {
                    throw CashEstimateUnavailable(
                        message: "Cash estimate unavailable: no exchange rate for \(code)")
                }
                let row = stored.first { $0.code == code }
                let rateDate = row?.rateDate ?? nil
                if row == nil || rateDate == nil || (rateDate ?? "") < cutoff {
                    throw CashEstimateUnavailable(
                        message: "Cash estimate unavailable: exchange rate for \(code) is stale")
                }
            }
        }
        let convertedOccurrences = try occurrences.map { occurrence -> (date: String, amount: Double) in
            guard let amount = convertWithRates(occurrence.amount, occurrence.currency, target, rates) else {
                throw CashEstimateUnavailable(
                    message: "Cash estimate unavailable: no exchange rate for \(occurrence.currency)")
            }
            return (occurrence.date, amount)
        }

        let projection = try CommitmentAwareCashCore.project(
            currentCash: assembled.availableCash, reserveFloor: input.reserveFloor, today: today,
            horizonEnd: horizonEnd, occurrences: convertedOccurrences)
        return Answer(
            RebalanceCashProjection(
                currency: try ScreenValue.currency(target), today: today, horizonEnd: horizonEnd,
                horizonDays: horizonDays, currentCash: try ScreenValue.decimal(projection.currentCash),
                reserveFloor: try ScreenValue.decimal(projection.reserveFloor),
                minimumProjectedBalance: try ScreenValue.decimal(projection.minimumProjectedBalance),
                minimumDate: projection.minimumDate,
                candidateCashCap: try ScreenValue.decimal(projection.candidateCashCap),
                occurrenceCount: projection.occurrenceCount,
                assumptions: .init(
                    plannedOnly: true, excludesStatisticalForecast: true, excludesFutureIncome: true,
                    excludesUnplannedExpenses: true, currencyConversionAtRecentRates: true)))
    }

    // MARK: - POST /api/cross-workspace/rebalance

    /// `rebalanceBodySchema`: a loose object; `currency` upper-cases, anything not a
    /// string is EUR, and a non-numeric cash cap is ignored.
    static func rebalanceBody(_ value: WireValue?) throws -> (currency: String, availableCash: Double?, body: WireObject) {
        guard case .object(let object)? = value else {
            throw BackendHTTPError.validation("Invalid input: expected object, received \(value?.validationTypeName ?? "undefined")")
        }
        let currency: String
        if case .string(let text)? = object["currency"] {
            currency = text.uppercased()
        } else {
            currency = "EUR"
        }
        var cap: Double?
        if let raw = object["availableCash"] {
            let number = raw.wireNumber
            if raw != .null, number.isFinite { cap = number }
        }
        return (currency, cap, object)
    }

    /// `resolveRebalanceTargetWeights`: an explicit object target wins over `model`; a
    /// truthy non-object `targetWeights` falls through to `model`.
    /// JavaScript truthiness of a value.
    static func truthy(_ value: WireValue?) -> Bool {
        guard let value else { return false }
        switch value {
        case .null, .object: return true
        case .bool(let flag): return flag
        case .number(let number): return number != 0 && !number.isNaN
        case .string(let text): return !text.isEmpty
        case .array: return true
        }
    }

    static func resolveTargetWeights(_ body: WireObject) throws -> [(String, Double)] {
        // `typeof [] === "object"`: an array target is the explicit target and fails its
        // record schema in Bun, instead of falling through to `model` (Astra audit-102 #49).
        if case .array? = body["targetWeights"] {
            throw BackendHTTPError.validation("Invalid input: expected record, received array")
        }
        if let rawTarget = body["targetWeights"], truthy(rawTarget), case .object(let object) = rawTarget {
            var messages: [String] = []
            var weights = WireObject()
            for (sleeve, weight) in object.entries {
                let number = weight.wireNumber
                if !number.isFinite || number < 0 {
                    messages.append("targetWeights.\(sleeve) must be a non-negative number")
                    break
                }
                weights[sleeve] = .number(number)
            }
            if messages.isEmpty {
                let positive = weights.entries.contains { $0.1.wireNumber > 0 }
                if !positive { messages.append("targetWeights must include at least one positive weight") }
            }
            if !messages.isEmpty { throw BackendHTTPError.validation(messages.joined(separator: "; ")) }
            return AllocationAnalytics.normalizeWeights(
                AllocationAnalytics.foldTargetSleeves(
                    weights.entries.map { ($0.0, $0.1.wireNumber) }))
        }
        if let model = body["model"], truthy(model) {
            let name = stringifyCell(model)
            if let weights = AllocationAnalytics.modelWeights(name) {
                return AllocationAnalytics.normalizeWeights(
                    AllocationAnalytics.foldTargetSleeves(weights))
            }
            throw BackendHTTPError.validation(
                "Unknown model '\(name)' (expected one of: \(AllocationAnalytics.classicPortfolios.map(\.name).joined(separator: ", ")))")
        }
        throw BackendHTTPError.validation("Provide either `model` or `targetWeights`")
    }

    /// `stringifyCell` of `services/cellText.ts`.
    static func stringifyCell(_ value: WireValue) -> String {
        switch value {
        case .string(let text): return text
        case .array(let items): return items.map(stringifyCell).joined(separator: ",")
        case .object: return "[object Object]"
        default: return value.wireString
        }
    }

    /// The rebalance route: `resolveRebalanceTargetWeights` over the parsed body, then
    /// `assembleRebalanceInputs`, `resolveDeployableCash` and `rebalanceDeployment`.
    static func rebalance(
        _ session: BackendSession, _ body: (currency: String, availableCash: Double?, body: WireObject)
    ) throws -> Rebalance {
        let targetWeights = try resolveTargetWeights(body.body)
        let target = body.currency

        let assembled = try assembleRebalanceInputs(session, currency: target, rates: nil)
        let cash = try CrossWorkspaceAnalytics.resolveDeployableCash(
            availableCash: assembled.availableCash, cap: body.availableCash)
        let deployment = try CrossWorkspaceAnalytics.rebalanceDeployment(
            actualValues: assembled.actualValues, targetWeights: targetWeights, availableCash: cash)

        return Rebalance(
            currency: target, targetWeights: targetWeights, actualValues: assembled.actualValues, availableCash: cash,
            cashAccounts: assembled.cashAccounts, unconvertedCurrencies: assembled.unconvertedCurrencies,
            deployment: deployment)
    }

    struct Rebalance: WireOnlyAnswerable {
        let currency: String
        let targetWeights: [(String, Double)]
        let actualValues: [(String, Double)]
        let availableCash: Double
        let cashAccounts: [CashAccount]
        let unconvertedCurrencies: [String]
        let deployment: [(String, Double)]

        func screenValue() throws -> RebalanceResult {
            func figures(_ values: [(String, Double)]) throws -> [String: Decimal] {
                try values.reduce(into: [:]) { $0[$1.0] = try ScreenValue.decimal($1.1) }
            }
            return RebalanceResult(
                currency: try ScreenValue.currency(currency), targetWeights: try figures(targetWeights),
                actualValues: try figures(actualValues), availableCash: try ScreenValue.decimal(availableCash),
                cashAccounts: try cashAccounts.map { account in
                    .init(
                        id: AccountID(account.id), name: account.name,
                        accountCurrency: try ScreenValue.currency(account.accountCurrency),
                        balance: try ScreenValue.decimal(account.balance),
                        balanceCurrency: try ScreenValue.currency(account.balanceCurrency))
                },
                deployment: try figures(deployment),
                unconvertedCurrencies: try unconvertedCurrencies.map { try ScreenValue.currency($0) })
        }

        func wireForm() -> JSONValue {
            func number(_ value: Double) -> JSONValue { WireValue.number(value).envelopeValue }
            func figures(_ values: [(String, Double)]) -> JSONValue {
                .object(values.reduce(into: [:]) { $0[$1.0] = number($1.1) })
            }
            func texts(_ values: [String]) -> JSONValue { .array(values.map(JSONValue.string)) }
            return .object([
                "currency": .string(currency), "targetWeights": figures(targetWeights),
                "actualValues": figures(actualValues), "availableCash": number(availableCash),
                "cashAccounts": .array(
                    cashAccounts.map { account in
                        .object([
                            "id": .int(account.id), "name": .string(account.name),
                            "accountCurrency": .string(account.accountCurrency), "balance": number(account.balance),
                            "balanceCurrency": .string(account.balanceCurrency),
                            "unconvertedCurrencies": texts(account.unconvertedCurrencies),
                        ])
                    }),
                "unconvertedCurrencies": texts(unconvertedCurrencies), "deployment": figures(deployment),
                "links": .array([]),
            ])
        }
    }

    // MARK: - Shared data assembly

    /// One row of `listLatestStoredRates`.
    struct StoredRate: Sendable {
        let code: String
        /// `Number(rate_to_eur)`.
        let rate: Double
        /// `toWireDate(rate_date)`, or nil when NULL.
        let rateDate: String?
    }

    /// `listLatestStoredRates` of `services/currency/currencyConversionService.ts`.
    static func latestStoredRates(_ session: BackendSession) throws -> [StoredRate] {
        try session.rows(
            """
            SELECT currency_code, rate_to_eur, rate_date FROM exchange_rates
             WHERE is_latest = 1 ORDER BY currency_code ASC
            """).map { row in
            StoredRate(
                code: try row.text("currency_code"),
                rate: (try? PrecisionDecimal.from(row.optionalText("rate_to_eur")).toNumber) ?? Double.nan,
                rateDate: try row.optionalText("rate_date").map { String($0.prefix(10)) })
        }
    }

    /// `convertWithRates`: `(amount * rateFrom) / rateTo` in JavaScript doubles, nil when
    /// either side has no rate.
    static func convertWithRates(_ amount: Double, _ from: String?, _ to: String, _ rates: [String: Double])
        -> Double?
    {
        guard let from else { return amount }
        if from.uppercased() == to.uppercased() { return amount }
        guard let rateFrom = rates[from.uppercased()], let rateTo = rates[to.uppercased()],
            rateFrom != 0, rateTo != 0
        else { return nil }
        return amount * rateFrom / rateTo
    }

    /// One cash account of `assembleRebalanceInputs`.
    struct CashAccount: Sendable {
        let id: Int
        let name: String
        let accountCurrency: String  // lint:allow raw-currency the account's own declared code, emitted as is
        let balance: Double
        let balanceCurrency: String  // lint:allow raw-currency the converted total's target code
        let unconvertedCurrencies: [String]
    }

    /// What `assembleRebalanceInputs` returns.
    struct RebalanceInputs: Sendable {
        var actualValues: [(String, Double)] = []
        var availableCash: Double = 0
        var cashAccounts: [CashAccount] = []
        var cashCurrencies: [String] = []
        var unconvertedCurrencies: [String] = []
    }

    /// `SLEEVE_ROLLUP`.
    static let sleeveRollup: [String: String] = ["stock": "stocks", "etf": "stocks", "bond": "bonds", "metals": "gold"]

    /// `assembleRebalanceInputs`: the sleeve values of the portfolio summary and the
    /// deployable balance of every spendable, active account, converted per currency
    /// partition.
    static func assembleRebalanceInputs(
        _ session: BackendSession, currency: String, rates: [String: Double]?
    ) throws -> RebalanceInputs {
        let target = currency.isEmpty ? "EUR" : currency.uppercased()

        let summary = try PortfolioSummaryResponse.build(session, target: target, figuresOnly: true)
        var actual: WireObject = WireObject()
        for item in summary.summaries {
            let assetClass = item.assetClass.isEmpty ? "other" : item.assetClass
            let key = sleeveRollup[assetClass] ?? assetClass
            let current = (actual[key]?.wireNumber ?? 0) + item.currentValue
            actual[key] = .number(
                DecimalMoney.roundToCents(try PrecisionDecimal.from(SQLArguments.wireText(current))).toNumber)
        }

        let rows = try session.rows(
            """
            SELECT a.id, a.name, a.currency, bp.balance_parts
              FROM accounts a
              \(AccountBalanceSQL.balancePartsJoin(asOfDate: "?1"))
             WHERE a.spendable AND a.is_active
             ORDER BY a.name
            """,
            [.text(session.today())])

        var out = RebalanceInputs(actualValues: actual.entries.map { ($0.0, $0.1.wireNumber) })
        var availableCash = PrecisionDecimal.zero
        let rateTable = rates ?? latestDoubleRates(session, target)
        for row in rows {
            let accountCurrency = AccountsArea.storedCurrencyCode(try row.optionalText("currency"))
            let parts = try AccountsArea.balanceParts(try row.optionalText("balance_parts"))
            var accountTotal = PrecisionDecimal.zero
            var accountUnconverted: [String] = []
            for part in parts {
                let partCurrency = AccountsArea.storedCurrencyCode(part.currency)
                if !out.cashCurrencies.contains(partCurrency) { out.cashCurrencies.append(partCurrency) }
                let native = part.balance.toNumber
                guard let converted = convertWithRates(native, partCurrency, target, rateTable) else {
                    accountUnconverted.append(partCurrency)
                    if !out.unconvertedCurrencies.contains(partCurrency) {
                        out.unconvertedCurrencies.append(partCurrency)
                    }
                    continue
                }
                accountTotal = accountTotal.plus(try PrecisionDecimal.from(SQLArguments.wireText(converted)))
            }
            availableCash = availableCash.plus(accountTotal)
            out.cashAccounts.append(
                CashAccount(
                    id: try row.integerId("id"), name: try row.text("name"), accountCurrency: accountCurrency,
                    balance: DecimalMoney.roundToCents(accountTotal).toNumber, balanceCurrency: target,
                    unconvertedCurrencies: accountUnconverted))
        }
        out.availableCash = DecimalMoney.roundToCents(availableCash).toNumber
        out.unconvertedCurrencies.sort()
        return out
    }

    /// `loadFromDatabase`'s RateTable as doubles: EUR at 1 and every latest stored rate.
    static func latestDoubleRates(_ session: BackendSession, _ target: String) -> [String: Double] {
        var rates = ["EUR": 1.0]
        if let rows = try? latestStoredRates(session) {
            for row in rows { rates[row.code] = row.rate }
        }
        return rates
    }
}

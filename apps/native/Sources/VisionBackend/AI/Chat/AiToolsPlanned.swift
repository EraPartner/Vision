import Foundation
import VisionNativeCore

/// The planned-transaction tools of `services/aiChat/tools/planned.ts` and the tax tools of
/// `services/aiChat/tools/tax.ts`: the planned repository's reads with the recurrence
/// normalization, and the pragmatic tax approximations with their disclaimers.
enum AiToolsPlanned {
    static let tools: [AiChatTools.Tool] = [
        upcomingPlanned, subscriptionTotal, loanSchedule, projectedBalance,
    ]

    static let taxTools: [AiChatTools.Tool] = [
        AiToolsTax.taxableIncomeSummary, AiToolsTax.capitalGainsForYear, AiToolsTax.deductibles,
    ]

    private static func maxRows(_ context: AiChatTools.Context) -> Int {
        context.maxRows
    }

    // MARK: - The plans as the Planned page counts them

    /// The unpaid plans with their display fields. Dates, limits and amounts come from
    /// `PlannedArea`, as they do for the Planned page's totals.
    private struct Plans {
        let commitments: [PlannedArea.Commitment]
        let details: [Int: PlannedRow]
        private let rates: [String: PrecisionDecimal]
        /// The plans whose currency has no stored rate: their amounts are in no total.
        private(set) var unconverted = AggregationsArea.UnconvertedTally()

        init(_ session: BackendSession, horizonEnd: String) throws {
            commitments = try PlannedArea.commitments(session, horizonEnd: horizonEnd)
            var filters = PlannedArea.Filters()
            filters.isExecuted = false
            let (rows, _) = try PlannedArea.getAll(session, filters, limit: -1, offset: 0)
            details = Dictionary(rows.map { ($0.id.rawValue, $0) }, uniquingKeysWith: { first, _ in first })
            rates = try AccountsArea.latestRatesToEur(session)
        }

        func euros(_ plan: PlannedArea.Commitment, _ amount: String) throws -> PrecisionDecimal? {
            try PlannedArea.convert(PlannedArea.plannedAmount(plan, amount), to: "EUR", rates: rates)?.amount
        }

        mutating func note(_ plan: PlannedArea.Commitment) { unconverted.note(plan.currency) }

        /// One date's row: the amount in euros, null without a rate. An amount in another
        /// currency also shows as it is stored.
        func row(_ due: Due) -> WireObject {
            let shown = details[due.plan.id]
            var row = WireObject()
            row["date"] = .string(due.occurrence.date)
            row["amount"] = due.euros.map { WireValue.number(AiToolSupport.cents($0)) } ?? .null
            let currency = AccountsArea.storedCurrencyCode(due.plan.currency)
            if currency != "EUR" {  // lint:allow string-literal-compare the tools' reporting currency
                row["originalAmount"] = .number(AiToolSupport.cents(AiToolSupport.dec(due.occurrence.amount)))
                row["originalCurrency"] = .string(currency)
            }
            row["recipient"] = shown?.recipientName.map(WireValue.string) ?? .null
            row["category"] = shown?.categoryName.map(WireValue.string) ?? .null
            row["memo"] = .string(shown?.memo ?? "")
            row["isRecurring"] = .bool(due.plan.isRecurring)
            return row
        }

        /// `meta`, saying which plans the totals leave out.
        func meta(_ fields: [(String, WireValue)]) -> WireValue {
            AiToolSupport.meta(
                fields, unconverted, note: "Planned payments without a stored exchange rate are not in any total.")
        }

        /// Every planned date inside the window, date ascending.
        mutating func due(from: String, to: String) throws -> [Due] {
            var due: [Due] = []
            for plan in commitments {
                let occurrences = try PlannedArea.occurrencesBetween(plan, from, to)
                if occurrences.isEmpty { continue }
                let converted = try occurrences.map { try euros(plan, $0.amount) }
                if converted.contains(where: { $0 == nil }) { note(plan) }
                for (occurrence, euros) in zip(occurrences, converted) {
                    due.append(Due(plan: plan, occurrence: occurrence, euros: euros))
                }
            }
            return due.sorted { ($0.occurrence.date, $0.plan.id) < ($1.occurrence.date, $1.plan.id) }
        }
    }

    private struct Due {
        let plan: PlannedArea.Commitment
        let occurrence: PlannedArea.Occurrence
        let euros: PrecisionDecimal?
    }

    // MARK: - getUpcomingPlanned

    static let upcomingPlanned = AiChatTools.Tool(
        name: "getUpcomingPlanned",
        description:
            "List planned / recurring transactions due within the next N days. Use for \"what bills are coming up\", \"upcoming payments\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("horizonDays", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Days ahead to include. Default 30, max 365.")),
                    ("minimum", .int(1)),
                    ("maximum", .int(365)),
                ]))),
            ]))),
        ]))
    ) { args, context in
        let horizonDays = try AiChatTools.parsePositiveInt(
            args["horizonDays"], "horizonDays", min: 1, max: 365, defaultValue: 30) ?? 30

        return try await AiToolSupport.withSession(context) { session in
            let fromDate = session.today()
            let toDate = (try? CalendarDays.adding(horizonDays, to: fromDate)) ?? fromDate

            var plans = try Plans(session, horizonEnd: toDate)
            let rows: [WireValue] = try plans.due(from: fromDate, to: toDate).map { due in
                var row = plans.row(due)
                row["id"] = .int(due.plan.id)
                row["recurrencePattern"] = due.plan.recurrencePattern.map(WireValue.string) ?? .null
                row["isLoan"] = .bool(plans.details[due.plan.id]?.isLoan ?? false)
                return .object(row)
            }

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(rows.prefix(maxRows(context))))),
                ("meta", plans.meta([
                    ("horizonDays", .int(horizonDays)),
                    ("fromDate", .string(fromDate)),
                    ("toDate", .string(toDate)),
                    ("count", .int(rows.count)),
                    ("currency", .string("EUR")),
                    ("renderAs", .string("table")),
                ])),
            ]))
        }
    }

    // MARK: - getSubscriptionTotal

    static let subscriptionTotal = AiChatTools.Tool(
        name: "getSubscriptionTotal",
        description:
            "Total recurring outflow (subscriptions) normalized to monthly or yearly. Use for \"what are my subscriptions costing me\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("period", .object(WireObject([
                    ("type", .string("string")),
                    ("enum", .array([.string("monthly"), .string("yearly")])),
                    ("description", .string("Period to normalize to. Default monthly.")),
                ]))),
            ]))),
        ]))
    ) { args, context in
        let period = try AiChatTools.parseEnum(
            args["period"], "period", ["monthly", "yearly"], defaultValue: "monthly") ?? "monthly"

        return try await AiToolSupport.withSession(context) { session in
            let today = session.today()
            var plans = try Plans(session, horizonEnd: "9999-12-31")
            var rows: [WireValue] = []
            var total = PrecisionDecimal.zero
            for plan in plans.commitments {
                // The Planned page's monthly figure: plans that still repeat, at the same factor.
                guard plan.isRecurring, AiToolSupport.dec(plan.amount).lt(.zero),
                    let factor = try Recurrence.monthlyOccurrenceFactor(plan.recurrencePattern),
                    PlannedArea.stillRepeats(plan, today: today)
                else { continue }
                let euros = try plans.euros(plan, plan.amount)?.abs
                if euros == nil { plans.note(plan) }
                var normalized = euros?.times(factor)
                if period == "yearly" { normalized = normalized?.times(PrecisionDecimal(12)) }  // lint:allow string-literal-compare the tool period literal
                if let normalized { total = total.plus(normalized) }
                let shown = plans.details[plan.id]
                var row = WireObject()
                row["id"] = .int(plan.id)
                row["recipient"] = shown?.recipientName.map(WireValue.string) ?? .null
                row["category"] = shown?.categoryName.map(WireValue.string) ?? .null
                row["memo"] = .string(shown?.memo ?? "")
                row["rawAmount"] = .number(AiToolSupport.cents(AiToolSupport.dec(plan.amount).abs))
                row["rawCurrency"] = .string(AccountsArea.storedCurrencyCode(plan.currency))
                row["recurrencePattern"] = plan.recurrencePattern.map(WireValue.string) ?? .null
                row["normalizedAmount"] = normalized.map { WireValue.number(AiToolSupport.cents($0)) } ?? .null
                rows.append(.object(row))
            }
            rows.sort {
                ($0.objectValue?["normalizedAmount"]?.wireNumber ?? 0)
                    > ($1.objectValue?["normalizedAmount"]?.wireNumber ?? 0)
            }

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(rows.prefix(maxRows(context))))),
                ("meta", plans.meta([
                    ("period", .string(period)),
                    ("total", .number(AiToolSupport.cents(total))),
                    ("count", .int(rows.count)),
                    ("currency", .string("EUR")),
                    ("renderAs", .string("bar")),
                    ("xField", .string("recipient")),
                    ("yField", .string("normalizedAmount")),
                ])),
            ]))
        }
    }

    // MARK: - getLoanSchedule

    static let loanSchedule = AiChatTools.Tool(
        name: "getLoanSchedule",
        description:
            "Amortization schedule (installment by installment) for a loan planned transaction. Use when user asks about a specific loan payoff or remaining balance.",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("plannedId", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("ID of the planned transaction (must be a loan).")),
                    ("minimum", .int(1)),
                ]))),
            ]))),
            ("required", .array([.string("plannedId")])),
        ]))
    ) { args, context in
        let plannedId = try AiChatTools.requirePositiveInt(
            args["plannedId"], "plannedId", min: 1, max: 9_007_199_254_740_991)

        return try await AiToolSupport.withSession(context) { session in
            guard
                let row = try PlannedArea.getById(session, id: PlannedTransactionID(rawValue: plannedId))
            else {
                return .object(WireObject([
                    ("ok", .bool(false)),
                    ("error", .string("Planned transaction \(plannedId) not found")),
                    ("data", .array([])),
                    ("meta", .object(WireObject())),
                ]))
            }
            guard row.isLoan else {
                return .object(WireObject([
                    ("ok", .bool(false)),
                    ("error", .string("Planned transaction \(plannedId) is not a loan")),
                    ("data", .array([])),
                    ("meta", .object(WireObject())),
                ]))
            }

            let shaped = row.loanSchedule.map { installment in
                WireValue.object(WireObject([
                    ("installment", .int(installment.installmentNumber)),
                    ("dueDate", .string(installment.dueDate)),
                    ("payment", .number(AiToolSupport.cents(AiToolSupport.dec(installment.paymentAmount)))),
                    ("principal", .number(AiToolSupport.cents(AiToolSupport.dec(installment.principalAmount)))),
                    ("interest", .number(AiToolSupport.cents(AiToolSupport.dec(installment.interestAmount)))),
                    ("remainingPrincipal", .number(AiToolSupport.cents(AiToolSupport.dec(installment.remainingPrincipal)))),
                ]))
            }

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(shaped.prefix(maxRows(context))))),
                ("meta", .object(WireObject([
                    ("plannedId", .int(plannedId)),
                    ("loanType", row.loanType.map(WireValue.string) ?? .null),
                    ("principal", row.loanPrincipal.map { .number(AiToolSupport.cents(AiToolSupport.dec($0))) } ?? .null),
                    ("annualInterestRate", row.loanAnnualInterestRate.map { .number(AiToolSupport.dec($0).toNumber) } ?? .null),
                    ("termMonths", row.loanTermMonths.map { .int($0) } ?? .null),
                    ("installmentCount", .int(shaped.count)),
                    ("currency", .string(AccountsArea.storedCurrencyCode(row.currency))),
                    ("renderAs", .string("table")),
                ]))),
            ]))
        }
    }

    // MARK: - getProjectedBalance

    static let projectedBalance = AiChatTools.Tool(
        name: "getProjectedBalance",
        description:
            "Projected bank balance N days from now, accounting for upcoming planned transactions (bills, subscriptions, loans). Use for \"how much will I have next month\", \"projected balance\", \"cash flow forecast\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("horizonDays", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Days ahead to project. Default 30, max 365.")),
                    ("minimum", .int(1)),
                    ("maximum", .int(365)),
                ]))),
            ]))),
        ]))
    ) { args, context in
        let horizonDays = try AiChatTools.parsePositiveInt(
            args["horizonDays"], "horizonDays", min: 1, max: 365, defaultValue: 30) ?? 30

        return try await AiToolSupport.withSession(context) { session in
            let fromDate = session.today()
            let endString = (try? CalendarDays.adding(horizonDays, to: fromDate)) ?? fromDate

            let bank = try AggregationsArea.bankBalances(
                session, request: AiToolsInsights.request([URLQueryItem(name: "currency", value: "EUR")]))
            let payload = AiToolsInsights.envelopeData(bank) ?? WireObject()
            let currentBalance: Double
            switch payload["total_net_position"] {
            case .number(let value):
                currentBalance = value
            default:
                currentBalance = AiToolSupport.cents(AiToolSupport.dec(payload["total_net_position"]?.wireNumber ?? 0))
            }

            var plans = try Plans(session, horizonEnd: endString)
            var plannedNet = PrecisionDecimal.zero
            var plannedRows: [WireValue] = []
            for due in try plans.due(from: fromDate, to: endString) {
                if let euros = due.euros { plannedNet = plannedNet.plus(euros) }
                plannedRows.append(.object(plans.row(due)))
            }

            let projected = AiToolSupport.cents(AiToolSupport.dec(currentBalance).plus(plannedNet))
            // The accounts and the plans that the projection leaves out (A13-11).
            var unconverted = AiToolSupport.unconverted(payload)
            unconverted.count += plans.unconverted.count
            unconverted.currencies.formUnion(plans.unconverted.currencies)

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(plannedRows)),
                ("meta", AiToolSupport.meta([
                    ("currentBalance", .number(currentBalance)),
                    ("plannedNetChange", .number(AiToolSupport.cents(plannedNet))),
                    ("projectedBalance", .number(projected)),
                    ("horizonDays", .int(horizonDays)),
                    ("fromDate", .string(fromDate)),
                    ("toDate", .string(endString)),
                    ("currency", .string("EUR")),
                    ("renderAs", .string("table")),
                ], unconverted)),
            ]))
        }
    }
}

/// The tax tools of `services/aiChat/tools/tax.ts`: Vision has no dedicated tax schema, so
/// every result composes pragmatic approximations and carries the disclaimer in meta.
enum AiToolsTax {
    static let tools: [AiChatTools.Tool] = [taxableIncomeSummary, capitalGainsForYear, deductibles]

    /// `DEDUCTION_TYPES` of the deduction classifier.
    static let deductionTypes = [
        "professional_costs", "property_income_costs", "innovation_deduction",
        "pension_savings", "other_deductions",
    ]

    static let disclaimerApprox =
        "Approximation only. Vision does not apply Belgian tax rules, withholdings, or exemptions. Figures are derived from ledger data — verify with your accountant."

    private static func maxRows(_ context: AiChatTools.Context) -> Int {
        context.maxRows
    }

    // MARK: - getTaxableIncomeSummary

    static let taxableIncomeSummary = AiChatTools.Tool(
        name: "getTaxableIncomeSummary",
        description:
            "Approximate gross inflows for a given year, split into positive bank transactions, dividends, interest, and rent. Positive bank transactions can include refunds and other non-taxable inflows. Does NOT compute tax owed.",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("year", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Calendar year (1970-3000).")),
                    ("minimum", .int(1970)),
                    ("maximum", .int(3000)),
                ]))),
            ]))),
            ("required", .array([.string("year")])),
        ]))
    ) { args, context in
        let year = try AiChatTools.requirePositiveInt(args["year"], "year", min: 1970, max: 3000)
        let from = "\(year)-01-01"
        let to = "\(year)-12-31"

        return try await AiToolSupport.withSession(context) { session in
            let currency = try AiToolSupport.displayCurrency(context.cache, session)
            let monthly = try AiToolSupport.canonicalCashflow(
                context.cache, session, from: from, to: to, groupBy: "month")
            var transactionIncome = PrecisionDecimal.zero
            for row in monthly.rows {
                transactionIncome = transactionIncome.plus(
                    AiToolSupport.dec(row.objectValue?["income"]?.wireNumber ?? 0))
            }

            let throughYear = try AiToolsPortfolio.canonicalSummary(
                context.cache, session, throughDate: to, activeInvestmentsOnly: false)
            let beforeYear = try AiToolsPortfolio.canonicalSummary(
                context.cache, session, throughDate: "\(year - 1)-12-31", activeInvestmentsOnly: false)
            func total(_ totals: [String: JSONValue], _ key: String) -> PrecisionDecimal {
                switch totals[key] {
                case .int(let value)?: return AiToolSupport.dec(Double(value))
                case .double(let value)?: return AiToolSupport.dec(value)
                default: return .zero
                }
            }
            let dividends = total(throughYear.totals, "totalDividends")
                .minus(total(beforeYear.totals, "totalDividends"))
            let portfolioIncome = total(throughYear.totals, "totalIncome")
                .minus(total(beforeYear.totals, "totalIncome"))
            let interestAndRent = portfolioIncome.minus(dividends)

            let rows: [WireValue] = [
                .object(WireObject([
                    ("source", .string("Positive bank transactions (includes refunds)")),
                    ("amount", .number(AiToolSupport.cents(transactionIncome))),
                ])),
                .object(WireObject([
                    ("source", .string("Dividends")),
                    ("amount", .number(AiToolSupport.cents(dividends))),
                ])),
                .object(WireObject([
                    ("source", .string("Interest and rent income")),
                    ("amount", .number(AiToolSupport.cents(interestAndRent))),
                ])),
            ]
            let grossTotal = AiToolSupport.addAll(rows.map { $0.objectValue?["amount"]?.wireNumber ?? 0 })
            let inKindDelta = total(throughYear.totals, "totalInKindIncome")
                .minus(total(beforeYear.totals, "totalInKindIncome"))

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(rows.prefix(maxRows(context))))),
                ("meta", AiToolSupport.meta([
                    ("year", .int(year)),
                    ("from", .string(from)),
                    ("to", .string(to)),
                    ("grossTotal", .number(AiToolSupport.roundMoney(grossTotal))),
                    ("totalInKindIncome", .number(AiToolSupport.roundMoney(inKindDelta))),
                    ("inKindIncomeTaxClassification", .string("unassigned")),
                    ("currency", .string(currency)),
                    ("disclaimer", .string(disclaimerApprox)),
                    ("renderAs", .string("bar")),
                    ("xField", .string("source")),
                    ("yField", .string("amount")),
                ], monthly.unconverted)),
            ]))
        }
    }

    // MARK: - getCapitalGainsForYear

    static let capitalGainsForYear = AiChatTools.Tool(
        name: "getCapitalGainsForYear",
        description:
            "Gross sale proceeds per investment for a calendar year, with canonical realized gain for unit-based assets. Non-unit assets are returned with realizedGain null because Vision has no canonical realized-gain calculation for them.",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("year", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Calendar year (1970-3000).")),
                    ("minimum", .int(1970)),
                    ("maximum", .int(3000)),
                ]))),
            ]))),
            ("required", .array([.string("year")])),
        ]))
    ) { args, context in
        let year = try AiChatTools.requirePositiveInt(args["year"], "year", min: 1970, max: 3000)
        let from = "\(year)-01-01"
        let to = "\(year)-12-31"

        return try await AiToolSupport.withSession(context) { session in
            let throughYear = try AiToolsPortfolio.canonicalSummary(
                context.cache, session, throughDate: to, activeInvestmentsOnly: false)
            let beforeYear = try AiToolsPortfolio.canonicalSummary(
                context.cache, session, throughDate: "\(year - 1)-12-31", activeInvestmentsOnly: false)
            let beforeById = Dictionary(uniqueKeysWithValues: beforeYear.summaries.map { ($0.id, $0) })

            var rows: [WireValue] = []
            var unsupported: Set<String> = []
            var totalProceeds = PrecisionDecimal.zero
            var totalRealizedGain = PrecisionDecimal.zero
            for current in throughYear.summaries {
                let previous = beforeById[current.id]
                let proceeds = AiToolSupport.dec(current.totalSellProceeds)
                    .minus(AiToolSupport.dec(previous?.totalSellProceeds ?? 0))
                let realizedSupported = AiToolsPortfolio.unitBasedClasses.contains(current.assetClass)
                let realizedGain: PrecisionDecimal? = realizedSupported
                    ? AiToolSupport.dec(current.realizedGain).minus(AiToolSupport.dec(previous?.realizedGain ?? 0))
                    : nil
                if proceeds.isZero, realizedGain?.isZero ?? true { continue }
                if !realizedSupported {
                    unsupported.insert(current.assetClass.isEmpty ? "unknown" : current.assetClass)
                }
                rows.append(.object(WireObject([
                    ("investmentId", .int(current.id)),
                    ("name", .string(current.name)),
                    ("symbol", current.symbol.map(WireValue.string) ?? .null),
                    ("assetClass", .string(current.assetClass)),
                    ("currency", .string(throughYear.currency)),
                    ("proceeds", .number(AiToolSupport.cents(proceeds))),
                    ("realizedGain", realizedGain.map { .number(AiToolSupport.cents($0)) } ?? .null),
                    ("realizedGainSupported", .bool(realizedSupported)),
                ])))
                totalProceeds = totalProceeds.plus(proceeds)
                if let realizedGain { totalRealizedGain = totalRealizedGain.plus(realizedGain) }
            }
            rows.sort { lhs, rhs in
                let left = lhs.objectValue?["realizedGain"]?.wireNumber ?? -.infinity
                let right = rhs.objectValue?["realizedGain"]?.wireNumber ?? -.infinity
                return left > right
            }

            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(rows.prefix(maxRows(context))))),
                ("meta", .object(WireObject([
                    ("year", .int(year)),
                    ("from", .string(from)),
                    ("to", .string(to)),
                    ("totalProceeds", .number(AiToolSupport.cents(totalProceeds))),
                    ("totalRealizedGain", .number(AiToolSupport.cents(totalRealizedGain))),
                    ("positionsSold", .int(rows.count)),
                    ("unsupportedAssetClasses", .array(unsupported.sorted().map(WireValue.string))),
                    ("currency", .string(throughYear.currency)),
                    ("disclaimer", .string("\(disclaimerApprox) For unit-based assets, realized gain uses Vision's configured cost-basis method; proceeds remain a separate gross-sale metric. Vision does not yet calculate realized gain for non-unit assets, which are returned with realizedGain null.")),
                    ("renderAs", .string("bar")),
                    ("xField", .string("name")),
                    ("yField", .string("realizedGain")),
                ]))),
            ]))
        }
    }

    // MARK: - getDeductibles

    static let deductibles = AiChatTools.Tool(
        name: "getDeductibles",
        description:
            "Potentially tax-deductible outflows grouped by category in a given year, each classified into a specific Belgian deduction type (\(deductionTypes.joined(separator: ", "))) via an explicit category-name classifier. Unrecognized categories are excluded. Use for \"what can I deduct\".",
        parameters: .object(WireObject([
            ("type", .string("object")),
            ("properties", .object(WireObject([
                ("year", .object(WireObject([
                    ("type", .string("integer")),
                    ("description", .string("Calendar year (1970-3000).")),
                    ("minimum", .int(1970)),
                    ("maximum", .int(3000)),
                ]))),
            ]))),
            ("required", .array([.string("year")])),
        ]))
    ) { args, context in
        let year = try AiChatTools.requirePositiveInt(args["year"], "year", min: 1970, max: 3000)

        return try await AiToolSupport.withSession(context) { session in
            let payload = AiToolSupport.js(try DeductionCandidates.compute(session, year: year)).objectValue ?? WireObject()
            let groups = (payload["byDeductionType"]?.arrayValue ?? []).compactMap { $0.objectValue }

            var data: [WireValue] = []
            for group in groups {
                let deductionType = group["deductionType"]?.stringValue ?? ""
                for category in (group["categories"]?.arrayValue ?? []).compactMap({ $0.objectValue }) {
                    data.append(.object(WireObject([
                        ("category", category["category"] ?? .null),
                        ("deductionType", .string(deductionType)),
                        ("total", category["total"] ?? .null),
                        ("count", category["count"] ?? .null),
                    ])))
                }
            }
            data.sort {
                ($0.objectValue?["total"]?.wireNumber ?? 0)
                    > ($1.objectValue?["total"]?.wireNumber ?? 0)
            }

            let byDeductionType: [WireValue] = groups.map { group in
                .object(WireObject([
                    ("deductionType", group["deductionType"] ?? .null),
                    ("total", group["total"] ?? .null),
                    ("categoryCount", group["categoryCount"] ?? .null),
                ]))
            }
            let grandTotal = AiToolSupport.addAll(
                byDeductionType.map { $0.objectValue?["total"]?.wireNumber ?? 0 })

            var meta = WireObject([
                ("year", .int(year)),
                ("from", payload["from"] ?? .null),
                ("to", payload["to"] ?? .null),
                ("grandTotal", .number(AiToolSupport.roundMoney(grandTotal))),
                ("categoryCount", .int(data.count)),
                ("deductionTypes", .array(deductionTypes.map(WireValue.string))),
                ("byDeductionType", .array(byDeductionType)),
                ("currency", .string("EUR")),
                ("disclaimer", .string("\(disclaimerApprox) Categories are mapped to Belgian deduction types by an explicit name-based classifier (not substring guessing); unrecognized categories are excluded, so genuine deductibles with unusual names may be missed. Every classification is still an approximation the user must confirm — this is not tax advice.")),
                ("renderAs", .string("bar")),
                ("xField", .string("category")),
                ("yField", .string("total")),
            ])
            // Outflows without a stored exchange rate are in no total.
            if let currencies = payload["unconvertedCurrencies"] { meta["unconvertedCurrencies"] = currencies }
            return .object(WireObject([
                ("ok", .bool(true)),
                ("data", .array(Array(data.prefix(maxRows(context))))),
                ("meta", .object(meta)),
            ]))
        }
    }
}

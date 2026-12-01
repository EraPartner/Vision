import Foundation

/// `dashboardService.ts`'s pure half and `dashboardSuggestions.ts`: the tax dashboard figures
/// the route answers, derived from the overview, the monthly summary, the category pivot and
/// the restated portfolio transactions. Number accumulation follows the TypeScript: the chart
/// series adds raw doubles, the recorded portfolio taxes go through the decimal type.
enum BelgianTaxDashboard {
    /// `MaybeConvertFn`: the amount in the dashboard currency, `nil` when no rate is known.
    typealias MaybeConvert = (Double, String?) -> Double?

    /// `UnconvertedFigures`.
    final class Missing {
        var currencies: Set<String> = []
        var figures: Set<String> = []
    }

    /// `TAX_DASHBOARD_RULES`.
    static let rules: [JSValue] = [
        .object(
            JSObject([
                ("titleKey", .string("tax.rules.federalBracketsTitle")),
                (
                    "itemKeys", .array((1...4).map { .string("tax.rules.federalBrackets.\($0)") })
                ),
            ])),
        .object(
            JSObject([
                ("titleKey", .string("tax.rules.socialSecurityTitle")),
                (
                    "itemKeys",
                    .array(
                        ["employee", "special", "employer", "selfEmployed"].map {
                            .string("tax.rules.ss.\($0)")
                        })
                ),
            ])),
        .object(
            JSObject([
                ("titleKey", .string("tax.rules.investmentTitle")),
                (
                    "itemKeys",
                    .array(["savings", "dividends", "foreign"].map {
                        .string("tax.rules.investment.\($0)")
                    })
                ),
            ])),
        .object(
            JSObject([
                ("titleKey", .string("tax.rules.otherTaxesTitle")),
                (
                    "itemKeys",
                    .array(["vat", "tob", "property"].map { .string("tax.rules.other.\($0)") })
                ),
            ])),
    ]

    /// `yearOf(date)`: the 4-digit year prefix of an ISO date, nil when `Number` is not finite.
    private static func yearOf(_ date: String?) -> Double? {
        guard let date else { return nil }
        let year = JavaScriptNumber.fromString(String(date.prefix(4)))
        return year.isFinite ? year : nil
    }

    /// `Object.hasOwn(snapshots, year)`: a household snapshot for `year`, keyed as the overview
    /// writes it.
    private static func hasSnapshot(_ snapshots: JSObject, _ year: Double) -> Bool {
        snapshots.has(JavaScriptNumber.text(year))
    }

    /// `object(value)`: a plain object or the empty object.
    private static func object(_ value: JSValue?) -> JSObject { value?.objectValue ?? JSObject() }

    /// A stable sort, as JavaScript's `sort` is.
    private static func stableSorted<Item>(
        _ items: [Item], by precedes: (Item, Item) -> Bool
    ) -> [Item] {
        items.enumerated().sorted { a, b in
            if precedes(a.element, b.element) { return true }
            if precedes(b.element, a.element) { return false }
            return a.offset < b.offset
        }.map(\.element)
    }

    /// `leaveOutUnconverted(convert, missing, figures…)`: a converter that leaves an amount
    /// without a rate out and records its currency and the figures it feeds.
    private static func leaveOutUnconverted(
        _ convert: @escaping MaybeConvert, _ missing: Missing, _ figures: [String]
    ) -> (Double, String?) -> Double {
        { amount, currency in
            if let value = convert(amount, currency) { return value }
            if amount != 0 {
                missing.currencies.insert((currency ?? "EUR").uppercased())
                missing.figures.formUnion(figures)
            }
            return 0
        }
    }

    /// `recordedTaxesForYear(inv, txYear, convert)`: explicit `tax` transactions plus the
    /// per-transaction `taxes` field, summed through the decimal type.
    private static func recordedTaxesForYear(
        _ investment: JSObject, _ year: Double, _ convert: (Double, String?) -> Double
    ) throws -> Double {
        var terms: [Double] = []
        for transaction in investment.objects("transactions") {
            guard yearOf(transaction.text("date")) == year else { continue }
            if transaction["type"] == .string("tax") {
                terms.append(convert(TaxMath.orZero(transaction["amount"]?.javaScriptNumber), transaction.text("currency")))
            }
            terms.append(convert(TaxMath.orZero(transaction["taxes"]?.javaScriptNumber), transaction.text("currency")))
        }
        return try terms.reduce(DecimalJS.zero) { try $0.plus(DecimalJS($1)) }.toNumber
    }

    /// `buildTaxDashboard(overview, months, pivot, investments, convert, currency,
    /// monthlyUnconverted)`.
    static func build(
        overview: JSObject,
        months: [JSObject],
        pivot: JSObject,
        investments: [JSObject],
        convert: @escaping MaybeConvert,
        currency: String,
        monthlyUnconverted: (count: Double, currencies: [String])
    ) throws -> JSValue {
        let missing = Missing()
        let profile = try HouseholdMigration.project(
            object(overview["household"]), jointFiling: BelgianTaxSettings.filesJointly)
        let selected = Set(
            (profile["taxIncomeCategoryIds"]?.arrayValue ?? []).map(\.javaScriptNumber))
        let liveProfile = try HouseholdMigration.project(
            object(overview["liveHousehold"]), jointFiling: BelgianTaxSettings.filesJointly)
        let liveSelected = Set(
            (liveProfile["taxIncomeCategoryIds"]?.arrayValue ?? []).map(\.javaScriptNumber))
        let hasIncomeSources = !selected.isEmpty

        var incomeByMonth: [String: Double] = [:]
        var ownersByMonth: [String: JSObject] = [:]
        var ownersOrder: [String] = []
        var transactionYears = Set<Double>()
        for (period, cells) in object(pivot["categoryPivot"]).entries {
            for cell in cells.arrayValue?.map({ $0.objectValue ?? JSObject() }) ?? [] {
                let pathIds = (cell["categoryPathIds"]?.arrayValue ?? []).map(\.javaScriptNumber)
                var path = pathIds
                if path.isEmpty, let categoryId = cell["categoryId"], categoryId != .null {
                    path = [categoryId.javaScriptNumber]
                }
                if let income = cell["income"]?.javaScriptNumber, income > 0,
                    path.contains(where: liveSelected.contains)
                {
                    transactionYears.insert(JavaScriptNumber.fromString(String(period.prefix(4))))
                }
                guard path.contains(where: selected.contains) else { continue }
                let income = cell["income"]?.javaScriptNumber ?? 0
                incomeByMonth[period] = (incomeByMonth[period] ?? 0) + income
                var owners = ownersByMonth[period] ?? JSObject()
                if !ownersByMonth.has(period) { ownersOrder.append(period) }
                for key in ["partner", "joint"] {
                    if let ownerIncome = cell["incomeByOwner"]?.objectValue?[key]?.javaScriptNumber,
                        ownerIncome != 0
                    {
                        owners[key] = .number((owners[key]?.javaScriptNumber ?? 0) + ownerIncome)
                    }
                }
                ownersByMonth[period] = owners
            }
        }
        func ownersFor(_ periods: [String]) -> JSObject {
            var result = JSObject()
            for period in periods {
                for key in ["partner", "joint"] {
                    let value = ownersByMonth[period]?[key]?.javaScriptNumber ?? 0
                    result[key] = .number((result[key]?.javaScriptNumber ?? 0) + value)
                }
            }
            return result
        }
        func householdForYear(_ year: Double) -> JSObject {
            if year == (overview["liveYear"]?.javaScriptNumber ?? 0) {
                return object(overview["liveHousehold"])
            }
            return object(overview["householdSnapshots"]?.objectValue?[JavaScriptNumber.text(year)])
                .isEmpty
                ? {
                    var live = object(overview["liveHousehold"])
                    live["taxYear"] = .number(year)
                    return live
                }()
                : object(overview["householdSnapshots"]?.objectValue?[JavaScriptNumber.text(year)])
        }
        func metadataFor(_ year: Double) -> JSObject {
            object(object(overview["snapshotMetas"])[JavaScriptNumber.text(year)])
        }
        func pitForGross(_ gross: Double, _ year: Double, _ owners: JSObject?) throws -> Double {
            guard gross > 0 else { return 0 }
            let frozen = object(metadataFor(year)["frozenCalculation"])
            if let frozenGross = frozen["grossIncome"]?.javaScriptNumber, frozenGross > 0 {
                return (frozen["totalPIT"]?.javaScriptNumber ?? 0) * (gross / frozenGross)
            }
            let household = householdForYear(year)
            let attributed = try RecordedIncomeAttribution.household(
                household, total: gross, byOwner: owners)
            var next = attributed ?? household
            if attributed == nil {
                next = try HouseholdMigration.apply(
                    patch: JSObject([("grossAnnualIncome", .number(gross))]), to: household,
                    jointFiling: BelgianTaxSettings.filesJointly)
            }
            next["taxYear"] = .number(year)
            let model = TaxHousehold(next)
            let calculation = try BelgianTaxCalculation.json(HouseholdTax.compute(model), model)
            return calculation.objectValue?["totalPIT"]?.javaScriptNumber ?? 0
        }

        let monthly = stableSorted(
            months.map { month -> (period: String, income: Double) in
                (
                    "\(JavaScriptNumber.text(month["year"]?.javaScriptNumber ?? 0))-"
                        + String(format: "%02d", Int(month["month"]?.javaScriptNumber ?? 0)),
                    month["total_income"]?.javaScriptNumber ?? 0
                )
            }
        ) { $0.period < $1.period }
        var yearIncome: [Double: Double] = [:]
        for month in monthly {
            let year = JavaScriptNumber.fromString(String(month.period.prefix(4)))
            let income = hasIncomeSources ? (incomeByMonth[month.period] ?? 0) : month.income
            yearIncome[year] = (yearIncome[year] ?? 0) + income
        }
        let yearlyIncome = try yearIncome.sorted { $0.key < $1.key }
            .filter { $0.value > 0 }
            .map { year, income -> JSValue in
                let estimatedTax = try pitForGross(
                    income, year,
                    hasIncomeSources
                        ? ownersFor(ownersOrder.filter { $0.hasPrefix("\(JavaScriptNumber.text(year))-") })
                        : nil)
                return .object(
                    JSObject([
                        ("year", .string(JavaScriptNumber.text(year))),
                        ("income", TaxJSON.number(income)),
                        ("estimatedTax", TaxJSON.number(estimatedTax)),
                        ("netAfterTax", TaxJSON.number(max(income - estimatedTax, 0))),
                        ("isApproximated", .bool(BelgianTaxTable.isApproximated(year: year))),
                    ]))
            }
        let filtered = monthly
            .filter { hasIncomeSources ? incomeByMonth[$0.period] != nil : $0.income > 0 }
            .filter { month in
                let isHistorical = overview["isHistorical"]?.flag ?? false
                let yearText = JavaScriptNumber.text(overview["year"]?.javaScriptNumber ?? 0)
                return !isHistorical || month.period.hasPrefix("\(yearText)-")
            }
        let series = (overview["isHistorical"]?.flag ?? false ? filtered : Array(filtered.suffix(12)))
            .map { month -> (period: String, income: Double) in
                (
                    month.period,
                    hasIncomeSources ? (incomeByMonth[month.period] ?? 0) : month.income
                )
            }
            .filter { $0.income > 0 }
        let gross = series.reduce(0) { $0 + $1.income }
        let referenceYear =
            (overview["isHistorical"]?.flag ?? false)
            ? overview["year"]?.javaScriptNumber ?? 0
            : (series.last.map { JavaScriptNumber.fromString(String($0.period.prefix(4))) } ?? 0)
        let annualPIT =
            gross > 0
            ? try pitForGross(
                gross, referenceYear,
                hasIncomeSources ? ownersFor(series.map { $0.period }) : nil)
            : 0
        let monthlyIncomeTax: [JSValue] = series.map { month in
            .object(
                JSObject([
                    ("period", .string(month.period)),
                    ("income", TaxJSON.number(month.income)),
                    ("estimatedTax", TaxJSON.number(annualPIT * (month.income / gross))),
                ]))
        }

        let yearOfOverview = overview["year"]?.javaScriptNumber ?? 0
        let convertPortfolioTaxes = leaveOutUnconverted(
            convert, missing,
            ["portfolioTaxesForYear", "totalTaxIncludingPortfolio", "totalTaxIncludingPropertyEstimate"])
        var portfolioTaxesForYear = 0.0
        for investment in investments {
            portfolioTaxesForYear += try recordedTaxesForYear(
                investment, yearOfOverview, convertPortfolioTaxes)
            for transaction in investment.objects("transactions") {
                if (transaction["taxes"]?.javaScriptNumber ?? 0) > 0
                    || (transaction["fees"]?.javaScriptNumber ?? 0) > 0
                    || transaction["type"] == .string("tax")
                    || transaction["type"] == .string("fee")
                {
                    let year = JavaScriptNumber.fromString(
                        String((transaction.text("date") ?? "").prefix(4)))
                    if year.isFinite { transactionYears.insert(year) }
                }
            }
        }
        let viewedIncome = incomeByMonth
            .filter { $0.key.hasPrefix("\(JavaScriptNumber.text(yearOfOverview))-") }
            .reduce(0) { $0 + $1.value }
        let recordedIncomeByPartner: JSValue?
        if hasIncomeSources,
            RecordedIncomeAttribution.hasPartnerB(object(overview["household"]))
        {
            let attributed = RecordedIncomeAttribution.attribute(
                viewedIncome,
                ownersFor(ownersOrder.filter { $0.hasPrefix("\(JavaScriptNumber.text(yearOfOverview))-") }),
                hasPartnerB: true)
            recordedIncomeByPartner = .object(
                JSObject([("A", TaxJSON.number(attributed.a)), ("B", TaxJSON.number(attributed.b))]))
        } else {
            recordedIncomeByPartner = nil
        }

        var years = Set<Double>()
        years.insert(overview["liveYear"]?.javaScriptNumber ?? 0)
        years.formUnion(
            object(overview["householdSnapshots"]).keys.compactMap {
                let year = JavaScriptNumber.fromString($0)
                return year.isFinite ? year : nil
            })
        years.formUnion(
            object(overview["snapshotMetas"]).keys.compactMap {
                let year = JavaScriptNumber.fromString($0)
                return year.isFinite ? year : nil
            })
        years.formUnion(transactionYears)
        let liveYear = overview["liveYear"]?.javaScriptNumber ?? 0
        let yearCalculations: [JSValue] = try years
            .sorted { $0 > $1 }
            .map { year -> JSValue in
                let meta = metadataFor(year)
                let household = householdForYear(year)
                let model = TaxHousehold(household)
                let frozen = meta["frozenCalculation"]
                let calculation =
                    frozen ?? try BelgianTaxCalculation.json(HouseholdTax.compute(model), model)
                return .object(
                    JSObject([
                        ("year", TaxJSON.number(year)),
                        ("calculation", calculation),
                        ("isFiled", .bool(meta["filing"]?.flag ?? false)),
                        ("hasFrozenCalculation", .bool(meta["frozenCalculation"]?.flag ?? false)),
                        ("isCurrent", .bool(year == liveYear)),
                        ("hasSnapshot", .bool(hasSnapshot(object(overview["householdSnapshots"]), year))),
                        ("hasTransactions", .bool(transactionYears.contains(year))),
                    ]))
            }

        let calculation = object(overview["calculation"])
        let totalTaxIncludingPortfolio =
            (calculation["totalPIT"]?.javaScriptNumber ?? 0) + portfolioTaxesForYear
        let propertyTaxEstimate = calculation["propertyTaxEstimate"]
        let totalTaxIncludingPropertyEstimate =
            propertyTaxEstimate == nil || propertyTaxEstimate == .null
            ? nil
            : TaxJSON.number(totalTaxIncludingPortfolio + (propertyTaxEstimate?.javaScriptNumber ?? 0))
        // The overview's `result` is the frozen filing's JSON or the engine's own JSON; the
        // breakdown reads it as stored, so a frozen filing keeps its recorded figures.
        guard let resultPartners = overview["result"]?.objectValue?.objects("partners")
        else { throw BelgianTaxError.malformed("result") }
        func partnerNumber(_ partner: JSObject, _ path: [String]) -> Double {
            var value: JSValue? = .object(partner)
            for key in path { value = value?.objectValue?[key] }
            return value?.javaScriptNumber ?? 0
        }
        func row(
            _ key: String, _ tone: String, _ pick: (JSObject) -> Double
        ) -> JSValue {
            var partnerAmounts = JSObject()
            for partner in resultPartners {
                partnerAmounts[partner.text("partnerId") ?? "undefined"] = TaxJSON.number(pick(partner))
            }
            return .object(
                JSObject([
                    ("key", .string(key)), ("tone", .string(tone)),
                    ("partnerAmounts", .object(partnerAmounts)),
                    ("household", TaxJSON.number(resultPartners.reduce(0) { $0 + pick($1) })),
                ]))
        }
        func pensionPart(_ partner: JSObject) -> Double {
            min(partnerNumber(partner, ["pensionReduction"]), partnerNumber(partner, ["reductionsApplied"]))
        }
        let yearMeta = metadataFor(yearOfOverview)
        let householdBreakdownRows: [JSValue] =
            (yearMeta["frozenCalculation"] != nil && yearMeta["frozenHouseholdResult"] == nil)
            || resultPartners.count < 2
            ? []
            : [
                row("taxableIncome", "base") { partnerNumber($0, ["taxableIncome"]) },
                row("taxFreeSum", "base") { partnerNumber($0, ["exemption", "applied"]) },
                row("pitAfterExemption", "base") { partnerNumber($0, ["pitAfterExemption"]) },
            ]
            + (resultPartners.contains { partnerNumber($0, ["pensionReduction"]) > 0 }
                ? [row("pensionReduction", "reduction", pensionPart)] : [])
            + [
                row("reductions", "reduction") {
                    partnerNumber($0, ["reductionsApplied"]) - pensionPart($0)
                },
                row("regionalAndCommunal", "adjustment") {
                    partnerNumber($0, ["totalPIT"])
                        - (partnerNumber($0, ["pitAfterExemption"])
                            - partnerNumber($0, ["reductionsApplied"]))
                },
                row("finalTax", "total") { partnerNumber($0, ["totalPIT"]) },
            ]
        let hasStatsData = monthly.contains { $0.income > 0 }
        let liveCalculation = try BelgianTaxCalculation.json(
            HouseholdTax.compute(TaxHousehold(object(overview["liveHousehold"]))),
            TaxHousehold(object(overview["liveHousehold"])))
        let marginalRate = liveCalculation.objectValue?["marginalRate"]?.javaScriptNumber ?? 0

        let incomeSource: (count: Double, currencies: [String])
        if hasIncomeSources {
            incomeSource = (
                pivot["unconverted_count"]?.javaScriptNumber ?? 0,
                (pivot["unconverted_currencies"]?.arrayValue ?? []).compactMap(\.stringValue)
            )
        } else {
            incomeSource = monthlyUnconverted
        }
        if incomeSource.count > 0 {
            for code in incomeSource.currencies { missing.currencies.insert(code) }
            var figures = ["yearlyIncome", "monthlyIncomeTax"]
            if recordedIncomeByPartner != nil { figures.append("recordedIncomeByPartner") }
            missing.figures.formUnion(figures)
        }

        return .object(
            JSObject([
                ("year", TaxJSON.number(yearOfOverview)),
                ("currency", .string(currency)),
                ("isHistorical", overview["isHistorical"] ?? .bool(false)),
                ("hasIncomeSources", .bool(hasIncomeSources)),
                ("hasStatsData", .bool(hasStatsData)),
                (
                    "isEmpty",
                    .bool(!(overview["hasProfile"]?.flag ?? false) && !hasStatsData)
                ),
                ("portfolioTaxesForYear", TaxJSON.number(portfolioTaxesForYear)),
                ("totalTaxIncludingPortfolio", TaxJSON.number(totalTaxIncludingPortfolio)),
                ("totalTaxIncludingPropertyEstimate", totalTaxIncludingPropertyEstimate ?? .null),
                ("yearlyIncome", .array(yearlyIncome)),
                ("monthlyIncomeTax", .array(monthlyIncomeTax)),
                ("recordedIncomeByPartner", recordedIncomeByPartner ?? .null),
                ("yearCalculations", .array(yearCalculations)),
                ("currentInputs", .object(profile)),
                ("exportProfile", .object(profile)),
                ("suggestions", .array(try suggestions(liveProfile, marginalRate: marginalRate))),
                ("householdBreakdownRows", .array(householdBreakdownRows)),
                ("rules", .array(rules)),
                ("unconvertedCurrencies", .array(missing.currencies.sorted().map(JSValue.string))),
                ("incompleteFigures", .array(missing.figures.sorted().map(JSValue.string))),
            ]))
    }

    /// `buildDashboardSuggestions(profile, marginalRate)`.
    static func suggestions(_ profile: JSObject, marginalRate: Double) throws -> [JSValue] {
        func number(_ key: String) -> Double {
            TaxMath.orZero(profile[key]?.javaScriptNumber)
        }
        func text(_ key: String) -> String? { profile.text(key) }
        var items: [JSValue] = []
        func item(
            _ id: String, _ titleKey: String, _ descriptionKey: String,
            estimate: Double? = nil, noteKey: String? = nil,
            descriptionParams: JSObject? = nil
        ) {
            items.append(
                .object(
                    JSObject([
                        ("id", .string(id)), ("titleKey", .string(titleKey)),
                        ("descriptionKey", .string(descriptionKey)),
                        ("estimate", estimate.map(TaxJSON.number)),
                        ("noteKey", noteKey.map(JSValue.string)),
                        ("descriptionParams", descriptionParams.map { .object($0) }),
                    ])))
        }

        let year = profile["taxYear"]?.javaScriptNumber ?? 0
        let table = BelgianTaxTable.table(for: year)
        let donationRate = table.charitableDonationRate
        let childcareRate = table.childcareRate
        let childcareDailyCap = table.childcareDailyCap
        let lifeInsuranceRate = table.lifeInsuranceRate
        let lifeInsuranceCap = table.lifeInsuranceCap
        let groupInsuranceRate = table.groupInsuranceRate
        let domesticHelpRate = table.domesticHelpRate
        let alimonyFraction = table.alimonyDeductibleFraction

        let pensionCeiling =
            text("pensionScheme") == "1350"  // lint:allow string-literal-compare the profile's scheme id of the TypeScript
            ? table.pensionSavingsCapAlternative : table.pensionSavingsCapStandard
        let pensionRate =
            text("pensionScheme") == "1350"  // lint:allow string-literal-compare the profile's scheme id of the TypeScript
            ? table.pensionSavingsRateAlternative : table.pensionSavingsRateStandard
        let pensionMaxCredit = pensionCeiling * pensionRate
        if profile["pensionEligible"]?.flag ?? false, !(number("personalPensionContributions") > 0) {
            item(
                "pension.no_amount", "tax.suggestions.item.pension", "tax.suggestions.pension.noAmount",
                estimate: pensionMaxCredit)
        } else if !(profile["pensionEligible"]?.flag ?? false), number("personalPensionContributions") > 0 {
            item(
                "pension.not_marked", "tax.suggestions.item.pension",
                "tax.suggestions.pension.notMarked",
                estimate: min(number("personalPensionContributions"), pensionCeiling) * pensionRate)
        } else if !(profile["pensionEligible"]?.flag ?? false), number("grossAnnualIncome") > 0,
            number("personalPensionContributions") == 0
        {
            item(
                "pension.suggest", "tax.suggestions.item.pension", "tax.suggestions.pension.suggest",
                estimate: pensionMaxCredit)
        }

        if profile["lifeInsuranceEligible"]?.flag ?? false, !(number("lifeInsurancePremiums") > 0) {
            item(
                "life.no_amount", "tax.suggestions.item.life", "tax.suggestions.life.noAmount",
                estimate: lifeInsuranceCap * lifeInsuranceRate)
        } else if !(profile["lifeInsuranceEligible"]?.flag ?? false), number("lifeInsurancePremiums") > 0 {
            item(
                "life.not_marked", "tax.suggestions.item.life", "tax.suggestions.life.notMarked",
                estimate: min(number("lifeInsurancePremiums"), lifeInsuranceCap) * lifeInsuranceRate)
        }

        if profile["employeeGroupInsuranceEligible"]?.flag ?? false,
            !(TaxMath.orZero(profile["employeeGroupInsuranceContributions"]?.javaScriptNumber) > 0)
        {
            item(
                "group.no_amount", "tax.suggestions.item.group", "tax.suggestions.group.noAmount",
                estimate: 0)
        } else if !(profile["employeeGroupInsuranceEligible"]?.flag ?? false),
            TaxMath.orZero(profile["employeeGroupInsuranceContributions"]?.javaScriptNumber) > 0
        {
            item(
                "group.not_marked", "tax.suggestions.item.group", "tax.suggestions.group.notMarked",
                estimate: TaxMath.orZero(profile["employeeGroupInsuranceContributions"]?.javaScriptNumber)
                    * groupInsuranceRate)
        } else if !(profile["employeeGroupInsuranceEligible"]?.flag ?? false),
            text("employmentType") == "employee",  // lint:allow string-literal-compare the profile's employment kind of the TypeScript
            !(TaxMath.orZero(profile["employeeGroupInsuranceContributions"]?.javaScriptNumber) > 0)
        {
            item(
                "group.suggest", "tax.suggestions.item.group", "tax.suggestions.group.suggest",
                estimate: 0)
        }

        if profile["charitableDonationsEligible"]?.flag ?? false, !(number("charitableDonations") > 0) {
            item(
                "donations.no_amount", "tax.suggestions.item.donations",
                "tax.suggestions.donations.noAmount", noteKey: "tax.suggestions.donations.note")
        } else if !(profile["charitableDonationsEligible"]?.flag ?? false), number("charitableDonations") > 0 {
            item(
                "donations.not_marked", "tax.suggestions.item.donations",
                "tax.suggestions.donations.notMarked",
                estimate: donationRate * number("charitableDonations"))
        }

        let childcareCap = number("childcareEligibleDays") * childcareDailyCap
        if profile["childcareEligible"]?.flag ?? false, !(number("childcareCosts") > 0) {
            item(
                "childcare.no_amount", "tax.suggestions.item.childcare",
                "tax.suggestions.childcare.noAmount", estimate: 0)
        } else if !(profile["childcareEligible"]?.flag ?? false), number("childcareCosts") > 0 {
            item(
                "childcare.not_marked", "tax.suggestions.item.childcare",
                "tax.suggestions.childcare.notMarked",
                estimate: childcareRate * min(number("childcareCosts"), childcareCap))
        } else if !(profile["childcareEligible"]?.flag ?? false), number("dependentChildren") > 0,
            number("childcareEligibleDays") == 0
        {
            let exampleDays = 120.0
            item(
                "childcare.suggest", "tax.suggestions.item.childcare",
                "tax.suggestions.childcare.suggest",
                estimate: childcareRate * (exampleDays * childcareDailyCap),
                descriptionParams: JSObject([("days", .number(exampleDays))]))
        }

        if profile["domesticHelpEligible"]?.flag ?? false,
            !(TaxMath.orZero(profile["domesticHelpCosts"]?.javaScriptNumber) > 0)
        {
            item(
                "domestic.no_amount", "tax.suggestions.item.domestic",
                "tax.suggestions.domestic.noAmount", estimate: 0)
        } else if !(profile["domesticHelpEligible"]?.flag ?? false),
            TaxMath.orZero(profile["domesticHelpCosts"]?.javaScriptNumber) > 0
        {
            item(
                "domestic.not_marked", "tax.suggestions.item.domestic",
                "tax.suggestions.domestic.notMarked",
                estimate: domesticHelpRate * TaxMath.orZero(profile["domesticHelpCosts"]?.javaScriptNumber))
        }

        if number("alimonyPaid") > 0 {
            let deduction = alimonyFraction * number("alimonyPaid")
            let marginal = max(0, min(marginalRate, 100)) / 100
            item(
                "alimony.applied", "tax.suggestions.item.alimony", "tax.suggestions.alimony.applied",
                estimate: deduction * marginal)
        }

        return items
    }
}

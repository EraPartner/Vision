import Foundation
import VisionNativeCore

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
    static let rules: [WireValue] = [
        .object(
            WireObject([
                ("titleKey", .string("tax.rules.federalBracketsTitle")),
                (
                    "itemKeys", .array((1...4).map { .string("tax.rules.federalBrackets.\($0)") })
                ),
            ])),
        .object(
            WireObject([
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
            WireObject([
                ("titleKey", .string("tax.rules.investmentTitle")),
                (
                    "itemKeys",
                    .array(["savings", "dividends", "foreign"].map {
                        .string("tax.rules.investment.\($0)")
                    })
                ),
            ])),
        .object(
            WireObject([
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
        let year = NumberText.fromString(String(date.prefix(4)))
        return year.isFinite ? year : nil
    }

    /// `Object.hasOwn(snapshots, year)`: a household snapshot for `year`, keyed as the overview
    /// writes it.
    private static func hasSnapshot(_ snapshots: WireObject, _ year: Double) -> Bool {
        snapshots.has(NumberText.text(year))
    }

    /// `object(value)`: a plain object or the empty object.
    private static func object(_ value: WireValue?) -> WireObject { value?.objectValue ?? WireObject() }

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
        _ investment: WireObject, _ year: Double, _ convert: (Double, String?) -> Double
    ) throws -> Double {
        var terms: [Double] = []
        for transaction in investment.objects("transactions") {
            guard yearOf(transaction.text("date")) == year else { continue }
            if transaction["type"] == .string("tax") {
                terms.append(convert(TaxMath.orZero(transaction["amount"]?.wireNumber), transaction.text("currency")))
            }
            terms.append(convert(TaxMath.orZero(transaction["taxes"]?.wireNumber), transaction.text("currency")))
        }
        return try terms.reduce(PrecisionDecimal.zero) { try $0.plus(PrecisionDecimal($1)) }.toNumber
    }

    /// The income categories a household's profile picks.
    private static func incomeCategories(_ household: WireValue?) throws -> Set<Double> {
        let profile = try HouseholdMigration.project(
            object(household), jointFiling: HouseholdTaxSettings.filesJointly)
        return Set((profile["taxIncomeCategoryIds"]?.arrayValue ?? []).map(\.wireNumber))
    }

    /// Whether `build` reads the category pivot: only for the year's or the live income
    /// categories.
    static func readsPivot(overview: WireObject) throws -> Bool {
        try !incomeCategories(overview["household"]).isEmpty || !incomeCategories(overview["liveHousehold"]).isEmpty
    }

    /// `buildTaxDashboard(overview, months, pivot, investments, convert, currency,
    /// monthlyUnconverted)`; `endDate` is the last day of the window the months cover.
    static func build(
        overview: WireObject,
        months: [WireObject],
        pivot: WireObject,
        investments: [WireObject],
        convert: @escaping MaybeConvert,
        currency: String,
        monthlyUnconverted: (count: Double, currencies: [String]),
        endDate: String
    ) throws -> WireValue {
        let missing = Missing()
        let profile = try HouseholdMigration.project(
            object(overview["household"]), jointFiling: HouseholdTaxSettings.filesJointly)
        let selected = Set(
            (profile["taxIncomeCategoryIds"]?.arrayValue ?? []).map(\.wireNumber))
        let liveProfile = try HouseholdMigration.project(
            object(overview["liveHousehold"]), jointFiling: HouseholdTaxSettings.filesJointly)
        let liveSelected = Set(
            (liveProfile["taxIncomeCategoryIds"]?.arrayValue ?? []).map(\.wireNumber))
        let hasIncomeSources = !selected.isEmpty

        var incomeByMonth: [String: Double] = [:]
        var ownersByMonth: [String: WireObject] = [:]
        var ownersOrder: [String] = []
        var transactionYears = Set<Double>()
        for (period, cells) in object(pivot["categoryPivot"]).entries.sorted(by: { $0.0 < $1.0 }) {
            for cell in cells.arrayValue?.map({ $0.objectValue ?? WireObject() }) ?? [] {
                let pathIds = (cell["categoryPathIds"]?.arrayValue ?? []).map(\.wireNumber)
                var path = pathIds
                if path.isEmpty, let categoryId = cell["categoryId"], categoryId != .null {
                    path = [categoryId.wireNumber]
                }
                if let income = cell["income"]?.wireNumber, income > 0,
                    path.contains(where: liveSelected.contains)
                {
                    transactionYears.insert(NumberText.fromString(String(period.prefix(4))))
                }
                guard path.contains(where: selected.contains) else { continue }
                let income = cell["income"]?.wireNumber ?? 0
                incomeByMonth[period] = (incomeByMonth[period] ?? 0) + income
                var owners = ownersByMonth[period] ?? WireObject()
                if ownersByMonth[period] == nil { ownersOrder.append(period) }
                for key in ["partner", "joint"] {
                    if let ownerIncome = cell["incomeByOwner"]?.objectValue?[key]?.wireNumber,
                        ownerIncome != 0
                    {
                        owners[key] = .number((owners[key]?.wireNumber ?? 0) + ownerIncome)
                    }
                }
                ownersByMonth[period] = owners
            }
        }
        func ownersFor(_ periods: [String]) -> WireObject {
            var result = WireObject()
            for period in periods {
                for key in ["partner", "joint"] {
                    let value = ownersByMonth[period]?[key]?.wireNumber ?? 0
                    result[key] = .number((result[key]?.wireNumber ?? 0) + value)
                }
            }
            return result
        }
        func householdForYear(_ year: Double) -> WireObject {
            if year == (overview["liveYear"]?.wireNumber ?? 0) {
                return object(overview["liveHousehold"])
            }
            if let snapshot = object(overview["householdSnapshots"])[NumberText.text(year)] {
                return snapshot.objectValue ?? WireObject()
            }
            var live = object(overview["liveHousehold"])
            live["taxYear"] = .number(year)
            return live
        }
        func metadataFor(_ year: Double) -> WireObject {
            object(object(overview["snapshotMetas"])[NumberText.text(year)])
        }
        func pitForGross(_ gross: Double, _ year: Double, _ owners: WireObject?) throws -> Double {
            guard gross > 0 else { return 0 }
            let frozen = object(metadataFor(year)["frozenCalculation"])
            if let frozenGross = frozen["grossIncome"]?.wireNumber, frozenGross > 0 {
                return (frozen["totalPIT"]?.wireNumber ?? 0) * (gross / frozenGross)
            }
            let household = householdForYear(year)
            var next =
                try RecordedIncomeAttribution.household(household, total: gross, byOwner: owners)
                ?? RecordedIncomeAttribution.household(household, partnerA: gross)
            next["taxYear"] = .number(year)
            let result = try HouseholdTax.compute(TaxHousehold(next))
            return TaxJSON.number(BelgianTaxCalculation.totalPIT(result)).wireNumber
        }

        let monthly = stableSorted(
            months.map { month -> (period: String, income: Double) in
                (
                    "\(NumberText.text(month["year"]?.wireNumber ?? 0))-"
                        + String(format: "%02d", Int(month["month"]?.wireNumber ?? 0)),
                    month["total_income"]?.wireNumber ?? 0
                )
            }
        ) { $0.period < $1.period }
        var yearIncome: [Double: Double] = [:]
        for month in monthly {
            let year = NumberText.fromString(String(month.period.prefix(4)))
            let income = hasIncomeSources ? (incomeByMonth[month.period] ?? 0) : month.income
            yearIncome[year] = (yearIncome[year] ?? 0) + income
        }
        let yearlyIncome = try yearIncome.sorted { $0.key < $1.key }
            .filter { $0.value > 0 }
            .map { year, income -> WireValue in
                let estimatedTax = try pitForGross(
                    income, year,
                    hasIncomeSources
                        ? ownersFor(ownersOrder.filter { $0.hasPrefix("\(NumberText.text(year))-") })
                        : nil)
                var row = WireObject([
                    ("year", .string(NumberText.text(year))),
                    ("income", TaxJSON.number(income)),
                    ("estimatedTax", TaxJSON.number(estimatedTax)),
                    ("netAfterTax", TaxJSON.number(max(income - estimatedTax, 0))),
                    ("isApproximated", .bool(BelgianTaxTable.isApproximated(year: year))),
                ])
                row["tableYear"] = BelgianTaxTable.substitute(year: year).map(WireValue.number)
                return .object(row)
            }
        // The reserve is one year's tax: a past year's months, or the last twelve calendar months.
        // Months without income count as months, or two years of quarterly pay would be taxed as one.
        let yearPrefix = "\(NumberText.text(overview["year"]?.wireNumber ?? 0))-"
        let firstPeriod = String(BelgianTaxArea.firstOfMonthYmd(endDate, -11).prefix(7))
        let series = monthly
            .filter { overview.flag("isHistorical") ? $0.period.hasPrefix(yearPrefix) : $0.period >= firstPeriod }
            .map { month -> (period: String, income: Double) in
                (
                    month.period,
                    hasIncomeSources ? (incomeByMonth[month.period] ?? 0) : month.income
                )
            }
            .filter { $0.income > 0 }
        let gross = series.reduce(0) { $0 + $1.income }
        let referenceYear =
            (overview.flag("isHistorical"))
            ? overview["year"]?.wireNumber ?? 0
            : (series.last.map { NumberText.fromString(String($0.period.prefix(4))) } ?? 0)
        let annualPIT =
            gross > 0
            ? try pitForGross(
                gross, referenceYear,
                hasIncomeSources ? ownersFor(series.map { $0.period }) : nil)
            : 0
        let monthlyIncomeTax: [WireValue] = series.map { month in
            .object(
                WireObject([
                    ("period", .string(month.period)),
                    ("income", TaxJSON.number(month.income)),
                    ("estimatedTax", TaxJSON.number(annualPIT * (month.income / gross))),
                ]))
        }

        let yearOfOverview = overview["year"]?.wireNumber ?? 0
        let convertPortfolioTaxes = leaveOutUnconverted(
            convert, missing,
            ["portfolioTaxesForYear", "totalTaxIncludingPortfolio", "totalTaxIncludingPropertyEstimate"])
        var portfolioTaxesForYear = 0.0
        for investment in investments {
            portfolioTaxesForYear += try recordedTaxesForYear(
                investment, yearOfOverview, convertPortfolioTaxes)
            for transaction in investment.objects("transactions") {
                if (transaction["taxes"]?.wireNumber ?? 0) > 0
                    || (transaction["fees"]?.wireNumber ?? 0) > 0
                    || transaction["type"] == .string("tax")
                    || transaction["type"] == .string("fee")
                {
                    let year = NumberText.fromString(
                        String((transaction.text("date") ?? "").prefix(4)))
                    if year.isFinite { transactionYears.insert(year) }
                }
            }
        }
        let viewedIncome = incomeByMonth
            .filter { $0.key.hasPrefix("\(NumberText.text(yearOfOverview))-") }
            .reduce(0) { $0 + $1.value }
        let recordedIncomeByPartner: WireValue?
        if hasIncomeSources,
            RecordedIncomeAttribution.hasPartnerB(object(overview["household"]))
        {
            let attributed = RecordedIncomeAttribution.attribute(
                viewedIncome,
                ownersFor(ownersOrder.filter { $0.hasPrefix("\(NumberText.text(yearOfOverview))-") }),
                hasPartnerB: true)
            recordedIncomeByPartner = .object(
                WireObject([("A", TaxJSON.number(attributed.a)), ("B", TaxJSON.number(attributed.b))]))
        } else {
            recordedIncomeByPartner = nil
        }

        var years = Set<Double>()
        years.insert(overview["liveYear"]?.wireNumber ?? 0)
        years.formUnion(
            object(overview["householdSnapshots"]).keys.compactMap {
                let year = NumberText.fromString($0)
                return year.isFinite ? year : nil
            })
        years.formUnion(
            object(overview["snapshotMetas"]).keys.compactMap {
                let year = NumberText.fromString($0)
                return year.isFinite ? year : nil
            })
        years.formUnion(transactionYears)
        let liveYear = overview["liveYear"]?.wireNumber ?? 0
        // The live household's calculation, which the overview of the live year already holds
        // unless it is a frozen filing (consolidated-95 #91).
        let liveCalculation: WireValue
        if !overview.flag("isHistorical"), overview["calculationSource"] == .string("computed"),
            let calculated = overview["calculation"]
        {
            liveCalculation = calculated
        } else {
            let model = TaxHousehold(object(overview["liveHousehold"]))
            liveCalculation = try BelgianTaxCalculation(HouseholdTax.compute(model), model).jsonValue
        }
        let yearCalculations: [WireValue] = try years
            .sorted { $0 > $1 }
            .map { year -> WireValue in
                let meta = metadataFor(year)
                let calculation: WireValue
                if let frozen = meta["frozenCalculation"] {
                    calculation = frozen
                } else if year == liveYear {
                    calculation = liveCalculation
                } else {
                    let model = TaxHousehold(householdForYear(year))
                    calculation = try BelgianTaxCalculation(HouseholdTax.compute(model), model).jsonValue
                }
                return .object(
                    WireObject([
                        ("year", TaxJSON.number(year)),
                        ("calculation", calculation),
                        ("isFiled", .bool(meta.flag("filing"))),
                        ("hasFrozenCalculation", .bool(meta.flag("frozenCalculation"))),
                        ("isCurrent", .bool(year == liveYear)),
                        ("hasSnapshot", .bool(hasSnapshot(object(overview["householdSnapshots"]), year))),
                        ("hasTransactions", .bool(transactionYears.contains(year))),
                    ]))
            }

        let calculation = object(overview["calculation"])
        let totalTaxIncludingPortfolio =
            (calculation["totalPIT"]?.wireNumber ?? 0) + portfolioTaxesForYear
        let propertyTaxEstimate = calculation["propertyTaxEstimate"]
        let totalTaxIncludingPropertyEstimate =
            propertyTaxEstimate == nil || propertyTaxEstimate == .null
            ? nil
            : TaxJSON.number(totalTaxIncludingPortfolio + (propertyTaxEstimate?.wireNumber ?? 0))
        // The overview's `result` is the frozen filing's JSON or the engine's own JSON; the
        // breakdown reads it as stored, so a frozen filing keeps its recorded figures.
        guard let resultPartners = overview["result"]?.objectValue?.objects("partners")
        else { throw BelgianTaxError.malformed("result") }
        func partnerNumber(_ partner: WireObject, _ path: [String]) -> Double {
            var value: WireValue? = .object(partner)
            for key in path { value = value?.objectValue?[key] }
            return value?.wireNumber ?? 0
        }
        func row(
            _ key: String, _ tone: String, _ pick: (WireObject) -> Double
        ) -> WireValue {
            var partnerAmounts = WireObject()
            for partner in resultPartners {
                partnerAmounts[partner.text("partnerId") ?? "undefined"] = TaxJSON.number(pick(partner))
            }
            return .object(
                WireObject([
                    ("key", .string(key)), ("tone", .string(tone)),
                    ("partnerAmounts", .object(partnerAmounts)),
                    ("household", TaxJSON.number(resultPartners.reduce(0) { $0 + pick($1) })),
                ]))
        }
        func pensionPart(_ partner: WireObject) -> Double {
            min(partnerNumber(partner, ["pensionReduction"]), partnerNumber(partner, ["reductionsApplied"]))
        }
        let yearMeta = metadataFor(yearOfOverview)
        let householdBreakdownRows: [WireValue] =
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
        let livePartner = try HouseholdTax.compute(TaxHousehold(object(overview["liveHousehold"]))).partners.first {
            $0.partnerID == .a
        }
        let marginalRate = liveCalculation.objectValue?["marginalRate"]?.wireNumber ?? 0

        let incomeSource: (count: Double, currencies: [String])
        if hasIncomeSources {
            incomeSource = (
                pivot["unconverted_count"]?.wireNumber ?? 0,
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

        var dashboard = WireObject([
            ("year", TaxJSON.number(yearOfOverview)),
            ("currency", .string(currency)),
            ("isHistorical", overview["isHistorical"] ?? .bool(false)),
            ("hasIncomeSources", .bool(hasIncomeSources)),
            ("hasStatsData", .bool(hasStatsData)),
            (
                "isEmpty",
                .bool(!(overview.flag("hasProfile")) && !hasStatsData)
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
            ("suggestions", .array(
                try suggestions(
                    liveProfile, marginalRate: marginalRate,
                    netProfessionalIncome: livePartner?.netProfessionalIncome ?? 0))),
            ("householdBreakdownRows", .array(householdBreakdownRows)),
            ("rules", .array(rules)),
            ("unconvertedCurrencies", .array(missing.currencies.sorted().map(WireValue.string))),
            ("incompleteFigures", .array(missing.figures.sorted().map(WireValue.string))),
        ])
        // Which year's amounts a year without its own table is computed with, for the page's note.
        dashboard["tableYear"] = BelgianTaxTable.substitute(year: yearOfOverview).map(WireValue.number)
        return .object(dashboard)
    }

    /// `buildDashboardSuggestions(profile, marginalRate)`; the income limits the life-insurance
    /// estimate as it limits the reduction itself.
    static func suggestions(
        _ profile: WireObject, marginalRate: Double, netProfessionalIncome: Double
    ) throws -> [WireValue] {
        func number(_ key: String) -> Double {
            TaxMath.orZero(profile[key]?.wireNumber)
        }
        func text(_ key: String) -> String? { profile.text(key) }
        var items: [WireValue] = []
        func item(
            _ id: String, _ titleKey: String, _ descriptionKey: String,
            estimate: Double? = nil, noteKey: String? = nil,
            descriptionParams: WireObject? = nil
        ) {
            items.append(
                .object(
                    // An undefined field is left out of the JSON, as JSON.stringify drops it.
                    WireObject(([
                        ("id", .string(id)), ("titleKey", .string(titleKey)),
                        ("descriptionKey", .string(descriptionKey)),
                        ("estimate", estimate.map(TaxJSON.number)),
                        ("noteKey", noteKey.map(WireValue.string)),
                        ("descriptionParams", descriptionParams.map { WireValue.object($0) }),
                    ] as [(String, WireValue?)]).compactMap { key, value in value.map { (key, $0) } })))
        }

        let year = profile["taxYear"]?.wireNumber ?? 0
        let table = BelgianTaxTable.table(for: year)
        let donationRate = table.charitableDonationRate
        let childcareRate = table.childcareRate
        let childcareDailyCap = table.childcareDailyCap
        let lifeInsuranceRate = table.lifeInsuranceRate
        let lifeInsuranceLimit = PersonalIncomeTax.lifeInsuranceLimit(
            netProfessionalIncome: netProfessionalIncome, table)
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
        if profile.flag("pensionEligible"), !(number("personalPensionContributions") > 0) {
            item(
                "pension.no_amount", "tax.suggestions.item.pension", "tax.suggestions.pension.noAmount",
                estimate: pensionMaxCredit)
        } else if !(profile.flag("pensionEligible")), number("personalPensionContributions") > 0 {
            item(
                "pension.not_marked", "tax.suggestions.item.pension",
                "tax.suggestions.pension.notMarked",
                estimate: min(number("personalPensionContributions"), pensionCeiling) * pensionRate)
        } else if !(profile.flag("pensionEligible")), number("grossAnnualIncome") > 0,
            number("personalPensionContributions") == 0
        {
            item(
                "pension.suggest", "tax.suggestions.item.pension", "tax.suggestions.pension.suggest",
                estimate: pensionMaxCredit)
        }

        if profile.flag("lifeInsuranceEligible"), !(number("lifeInsurancePremiums") > 0) {
            item(
                "life.no_amount", "tax.suggestions.item.life", "tax.suggestions.life.noAmount",
                estimate: lifeInsuranceLimit * lifeInsuranceRate)
        } else if !(profile.flag("lifeInsuranceEligible")), number("lifeInsurancePremiums") > 0 {
            item(
                "life.not_marked", "tax.suggestions.item.life", "tax.suggestions.life.notMarked",
                estimate: min(number("lifeInsurancePremiums"), lifeInsuranceLimit) * lifeInsuranceRate)
        }

        if profile.flag("employeeGroupInsuranceEligible"),
            !(TaxMath.orZero(profile["employeeGroupInsuranceContributions"]?.wireNumber) > 0)
        {
            item(
                "group.no_amount", "tax.suggestions.item.group", "tax.suggestions.group.noAmount",
                estimate: 0)
        } else if !(profile.flag("employeeGroupInsuranceEligible")),
            TaxMath.orZero(profile["employeeGroupInsuranceContributions"]?.wireNumber) > 0
        {
            item(
                "group.not_marked", "tax.suggestions.item.group", "tax.suggestions.group.notMarked",
                estimate: TaxMath.orZero(profile["employeeGroupInsuranceContributions"]?.wireNumber)
                    * groupInsuranceRate)
        } else if !(profile.flag("employeeGroupInsuranceEligible")),
            text("employmentType") == "employee",  // lint:allow string-literal-compare the profile's employment kind of the TypeScript
            !(TaxMath.orZero(profile["employeeGroupInsuranceContributions"]?.wireNumber) > 0)
        {
            item(
                "group.suggest", "tax.suggestions.item.group", "tax.suggestions.group.suggest",
                estimate: 0)
        }

        if profile.flag("charitableDonationsEligible"), !(number("charitableDonations") > 0) {
            item(
                "donations.no_amount", "tax.suggestions.item.donations",
                "tax.suggestions.donations.noAmount", noteKey: "tax.suggestions.donations.note")
        } else if !(profile.flag("charitableDonationsEligible")), number("charitableDonations") > 0 {
            item(
                "donations.not_marked", "tax.suggestions.item.donations",
                "tax.suggestions.donations.notMarked",
                estimate: donationRate * number("charitableDonations"))
        }

        let childcareCap = number("childcareEligibleDays") * childcareDailyCap
        if profile.flag("childcareEligible"), !(number("childcareCosts") > 0) {
            item(
                "childcare.no_amount", "tax.suggestions.item.childcare",
                "tax.suggestions.childcare.noAmount", estimate: 0)
        } else if !(profile.flag("childcareEligible")), number("childcareCosts") > 0 {
            item(
                "childcare.not_marked", "tax.suggestions.item.childcare",
                "tax.suggestions.childcare.notMarked",
                estimate: childcareRate * min(number("childcareCosts"), childcareCap))
        } else if !(profile.flag("childcareEligible")), number("dependentChildren") > 0,
            number("childcareEligibleDays") == 0
        {
            let exampleDays = 120.0
            item(
                "childcare.suggest", "tax.suggestions.item.childcare",
                "tax.suggestions.childcare.suggest",
                estimate: childcareRate * (exampleDays * childcareDailyCap),
                descriptionParams: WireObject([("days", .number(exampleDays))]))
        }

        if profile.flag("domesticHelpEligible"),
            !(TaxMath.orZero(profile["domesticHelpCosts"]?.wireNumber) > 0)
        {
            item(
                "domestic.no_amount", "tax.suggestions.item.domestic",
                "tax.suggestions.domestic.noAmount", estimate: 0)
        } else if !(profile.flag("domesticHelpEligible")),
            TaxMath.orZero(profile["domesticHelpCosts"]?.wireNumber) > 0
        {
            item(
                "domestic.not_marked", "tax.suggestions.item.domestic",
                "tax.suggestions.domestic.notMarked",
                estimate: domesticHelpRate * TaxMath.orZero(profile["domesticHelpCosts"]?.wireNumber))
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

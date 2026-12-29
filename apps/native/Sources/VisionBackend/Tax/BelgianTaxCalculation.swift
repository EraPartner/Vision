import Foundation
import VisionNativeCore

/// The flat calculation the screens and reports read (`BelgianTaxCalculation`).
struct BelgianTaxCalculation: Sendable {
    /// One line of the calculation's breakdown.
    struct Row: Sendable {
        let label: String
        let amount: Double
        let rate: Double?
        let bracket: String?
        let bracketNumber: Int?

        func screenValue() throws -> OpenAPI.BelgianTaxCalculation.BreakdownItem {
            .init(
                label: label, amount: try ScreenValue.decimal(amount), rate: try ScreenValue.decimal(ifPresent: rate),
                bracket: bracket, bracketNumber: bracketNumber.map { Decimal($0) })
        }

        var jsonValue: WireValue {
            TaxJSON.object([
                ("label", .string(label)), ("bracketNumber", bracketNumber.map(WireValue.int)),
                ("amount", TaxJSON.number(amount)), ("rate", rate.map(TaxJSON.number)),
                ("bracket", bracket.map(WireValue.string)),
            ])
        }
    }

    let grossIncome: Double
    let spouseProfessionalIncome: Double
    let householdGrossIncome: Double
    let employeeSocialSecurity: Double
    /// Only the wire form and the breakdown show it.
    let selfEmployedContributions: Double
    let specialSocialSecurityContribution: Double
    /// Paid back beyond the tax; only shown when there is one.
    let refundableChildCredit: Double
    let personalExemptionAmount: Double
    let netIncomeAfterSS: Double
    let professionalExpenses: Double
    let otherDeductionsTotal: Double
    let taxableIncome: Double
    let federalPITBracket1: Double
    let federalPITBracket2: Double
    let federalPITBracket3: Double
    let federalPITBracket4: Double
    let federalPITBeforeExemption: Double
    let personalExemptionBenefit: Double
    let federalTaxCredits: Double
    let ownHomeCredit: Double
    let taxReductions: Double
    let pensionReduction: Double
    let federalPITAfterReductions: Double
    let communalSurcharge: Double
    let totalPIT: Double
    let totalTaxBurden: Double
    let effectiveRate: Double
    let marginalRate: Double
    let netTakeHome: Double
    let monthlyTaxReserve: Double
    let propertyTaxEstimate: Double
    let dividendWhtReclaim: Double
    let savingsInterestTax: Double
    let maritalQuotientTransfer: Double
    let maritalQuotientBenefit: Double
    let serviceVoucherCredit: Double
    let mortgageInterestPaid: Double
    let unionDues: Double
    let ownHomeCreditRegime: MortgageCreditRegime
    let breakdown: [Row]

    private static func isIncomeLine(_ partner: PartnerTaxResult) -> Bool {
        partner.partnerID == .a || partner.activities.contains { $0.kind != .netProfessionalAmount }
            || partner.otherTaxableIncome > 0 || partner.alimonyDeduction > 0
    }

    private static func row(
        _ label: String, _ amount: Double, rate: Double? = nil, bracket: String? = nil, bracketNumber: Int? = nil
    ) -> Row {
        Row(label: label, amount: amount, rate: rate, bracket: bracket, bracketNumber: bracketNumber)
    }

    /// The calculation's `totalPIT` alone: federal tax after reductions and the communal surcharge.
    static func totalPIT(_ result: HouseholdTaxResult) -> Double {
        TaxMath.sum(result.partners, \.federalPITAfterReductions) + TaxMath.sum(result.partners, \.communalSurcharge)
    }

    /// `toBelgianTaxCalculation(result, household)`.
    init(_ result: HouseholdTaxResult, _ household: TaxHousehold) {
        let text = NumberText.text
        let table = BelgianTaxTable.table(for: result.incomeYear)
        let all = result.partners
        let lines = all.filter(Self.isIncomeLine)
        var gross = 0.0
        for partner in lines { gross += partner.grossIncome + partner.otherTaxableIncome }
        var spouseIncome = 0.0
        for partner in all where !Self.isIncomeLine(partner) {
            spouseIncome += TaxMath.sum(partner.activities, \.netProfessionalIncome) + partner.otherTaxableIncome
        }
        // Net professional amounts of a partner on an income line count toward household income
        // as the household totals count them; leaving them out turned take-home negative
        // (Astra report 1, finding 47).
        var lineNetAmounts = 0.0
        for partner in lines {
            lineNetAmounts += TaxMath.sum(
                partner.activities.filter { $0.kind == .netProfessionalAmount }, \.netProfessionalIncome)
        }
        let householdGross = gross + spouseIncome + lineNetAmounts
        let employeeSS = TaxMath.sum(all, \.employeeSocialSecurity)
        let contributions = TaxMath.sum(all, \.socialContributionsPaid)
        let netAfterSS = gross - employeeSS - contributions
        let expenses = TaxMath.sum(all, \.professionalExpenses)
        let otherDeductions = TaxMath.sum(all, \.alimonyDeduction)
        let unionDues = TaxMath.sum(all, \.unionDuesApplied)
        let taxableIncome = TaxMath.sum(lines, \.taxableIncomeBeforeQuotient)
        let bracketTax = all.reduce(BracketTax()) { $0 + $1.bracketTax }
        let exemptionBenefit = TaxMath.sum(all, \.exemptionBenefit)
        let appliedCredits = TaxMath.sum(all, \.reductionsApplied)
        let pensionReduction = TaxMath.sum(all, \.pensionReduction)
        let ownHomeCredit = TaxMath.sum(all, \.ownHomeCredit)
        let regime = all.first { $0.ownHomeCreditRegime != .none }?.ownHomeCreditRegime ?? .none
        let serviceVouchers = TaxMath.sum(all) { $0.reductions.serviceVouchers }
        let federalAfter = TaxMath.sum(all, \.federalPITAfterReductions)
        let communal = TaxMath.sum(all, \.communalSurcharge)
        let specialSS = result.csss.total
        let propertyTax = result.propertyTaxEstimate
        let totalPIT = Self.totalPIT(result)
        let burden = totalPIT + employeeSS + contributions + specialSS + propertyTax - result.totals.refundableChildCredit
        let effectiveRate = householdGross > 0 ? (burden / householdGross) * 100 : 0
        var marginalRate = table.brackets[0].rate * 100
        for partner in lines {
            marginalRate = TaxMath.max(
                marginalRate, PersonalIncomeTax.marginalRate(partner.taxableIncomeBeforeQuotient, table.brackets))
        }
        let netTakeHome = householdGross - burden
        let quotientTransfer = result.quotient.applied ? result.quotient.transfer : 0
        let quotientBenefit = result.quotient.applied ? result.quotient.benefit : 0
        let credits = all.reduce(PersonalIncomeTax.AppliedCredits()) { sum, partner in
            sum
                + PersonalIncomeTax.splitAppliedCredits(
                    partner.reductionsApplied, pension: partner.pensionReduction,
                    reductionsTotal: partner.reductions.total, serviceVouchers: partner.reductions.serviceVouchers,
                    ownHome: partner.ownHomeCredit)
        }

        // `buildCalculationBreakdown`
        var breakdown: [Row] = [Self.row("Gross Income", gross)]
        if spouseIncome > 0 { breakdown.append(Self.row("Spouse professional income", spouseIncome)) }
        if lineNetAmounts > 0 { breakdown.append(Self.row("Net professional amount", lineNetAmounts)) }
        breakdown.append(Self.row("Employee Social Security", -employeeSS, rate: table.employeeSSRate * 100))
        if contributions > 0 { breakdown.append(Self.row("Self-employed social contributions", -contributions)) }
        breakdown.append(Self.row("Net after Social Security", netAfterSS))
        breakdown.append(Self.row("Professional Expenses Deduction", -expenses))
        if household.partners.contains(where: { TaxMath.isNonZero($0.alimonyPaid) }) {
            let percent = text(NumberText.round(table.alimonyDeductibleFraction * 100))
            breakdown.append(Self.row("Alimony paid (\(percent)% deductible)", -otherDeductions))
        }
        if unionDues > 0 {
            breakdown.append(Self.row("Union dues (within actual professional expenses)", -unionDues))
        }
        breakdown.append(Self.row("Taxable Income", taxableIncome))
        for (index, bracket) in table.brackets.enumerated() {
            let amount = index < 4 ? bracketTax.bands[index] : .nan
            if amount <= 0 { continue }
            let isTop = index == table.brackets.count - 1
            breakdown.append(
                Self.row(
                    "Bracket \(index + 1) (\(text(bracket.rate * 100))%)", -amount, rate: bracket.rate * 100,
                    bracket: isTop ? "€\(text(bracket.from))+" : "€\(text(bracket.from)) – €\(text(bracket.to))",
                    bracketNumber: index + 1))
        }
        if quotientTransfer > 0 { breakdown.append(Self.row("Marital quotient transferred to spouse", -quotientTransfer)) }
        if quotientBenefit > 0 { breakdown.append(Self.row("Marital quotient tax saving", -quotientBenefit)) }
        if exemptionBenefit > 0 { breakdown.append(Self.row("Personal exemption benefit", -exemptionBenefit)) }
        if credits.pension > 0 { breakdown.append(Self.row("Pension reduction (arts 147-153)", -credits.pension)) }
        if credits.serviceVouchers > 0 {
            breakdown.append(Self.row("Service-voucher credit (dienstencheques)", -credits.serviceVouchers))
        }
        if credits.otherReductions > 0 { breakdown.append(Self.row("Other tax reductions", -credits.otherReductions)) }
        if credits.ownHome > 0 { breakdown.append(Self.row("Own-home credit", -credits.ownHome)) }
        breakdown.append(Self.row("Federal PIT (before exemption)", -bracketTax.total))
        breakdown.append(Self.row("Federal PIT (after credits)", -federalAfter))
        let surcharge = household.communalSurchargePercent
        breakdown.append(Self.row("Communal Surcharge (\(text(surcharge))%)", -communal, rate: surcharge))
        if specialSS > 0 { breakdown.append(Self.row("Special Social Security Contribution", -specialSS)) }
        if result.totals.refundableChildCredit > 0 {
            breakdown.append(Self.row("Refundable child tax credit", result.totals.refundableChildCredit))
        }
        if propertyTax > 0 { breakdown.append(Self.row("Property Tax (estimate)", -propertyTax)) }
        breakdown.append(Self.row("Net Take-Home", netTakeHome))

        mortgageInterestPaid = TaxMath.amount(household.home.mortgageInterestPaid)
        self.unionDues = unionDues
        ownHomeCreditRegime = regime
        self.breakdown = breakdown
        self.grossIncome = gross
        self.spouseProfessionalIncome = spouseIncome
        self.householdGrossIncome = householdGross
        self.employeeSocialSecurity = employeeSS
        self.selfEmployedContributions = contributions
        self.specialSocialSecurityContribution = specialSS
        self.refundableChildCredit = result.totals.refundableChildCredit
        self.personalExemptionAmount = TaxMath.sum(lines) { $0.exemption.ownTotal }
        self.netIncomeAfterSS = netAfterSS
        self.professionalExpenses = expenses
        self.otherDeductionsTotal = otherDeductions
        self.taxableIncome = taxableIncome
        self.federalPITBracket1 = bracketTax.b1
        self.federalPITBracket2 = bracketTax.b2
        self.federalPITBracket3 = bracketTax.b3
        self.federalPITBracket4 = bracketTax.b4
        self.federalPITBeforeExemption = bracketTax.total
        self.personalExemptionBenefit = exemptionBenefit
        self.federalTaxCredits = appliedCredits
        self.ownHomeCredit = ownHomeCredit
        self.taxReductions = exemptionBenefit + appliedCredits
        self.pensionReduction = pensionReduction
        self.federalPITAfterReductions = federalAfter
        self.communalSurcharge = communal
        self.totalPIT = totalPIT
        self.totalTaxBurden = burden
        self.effectiveRate = effectiveRate
        self.marginalRate = marginalRate
        self.netTakeHome = netTakeHome
        self.monthlyTaxReserve = totalPIT / 12
        self.propertyTaxEstimate = propertyTax
        self.dividendWhtReclaim = TaxMath.sum(all, \.dividendWhtReclaim)
        self.savingsInterestTax = TaxMath.sum(all, \.savingsInterestTax)
        self.maritalQuotientTransfer = quotientTransfer
        self.maritalQuotientBenefit = quotientBenefit
        self.serviceVoucherCredit = serviceVouchers
    }

    /// The deductions the calculation keeps apart; only three are ever filled.
    private var deductions: [(String, Double)] {
        [
            ("alimonyPaid", otherDeductionsTotal), ("personalPensionContributions", 0), ("lifeInsurancePremiums", 0),
            ("mortgageInterestPaid", mortgageInterestPaid), ("charitableDonations", 0), ("childcareCosts", 0),
            ("unionDues", unionDues), ("medicalExpenses", 0),
        ]
    }

    /// The calculation as the tax screens hold it.
    func screenValue() throws -> OpenAPI.BelgianTaxCalculation {
        OpenAPI.BelgianTaxCalculation(
            grossIncome: try ScreenValue.decimal(grossIncome),
            spouseProfessionalIncome: try ScreenValue.decimal(spouseProfessionalIncome),
            householdGrossIncome: try ScreenValue.decimal(householdGrossIncome),
            employeeSocialSecurity: try ScreenValue.decimal(employeeSocialSecurity),
            selfEmployedContributions: selfEmployedContributions > 0
                ? try ScreenValue.decimal(selfEmployedContributions) : nil,
            specialSocialSecurityContribution: try ScreenValue.decimal(specialSocialSecurityContribution),
            refundableChildCredit: refundableChildCredit > 0 ? try ScreenValue.decimal(refundableChildCredit) : nil,
            personalExemptionAmount: try ScreenValue.decimal(personalExemptionAmount),
            netIncomeAfterSS: try ScreenValue.decimal(netIncomeAfterSS),
            professionalExpenses: try ScreenValue.decimal(professionalExpenses),
            otherDeductionsTotal: try ScreenValue.decimal(otherDeductionsTotal),
            deductions: try Dictionary(uniqueKeysWithValues: deductions.map { ($0, try ScreenValue.decimal($1)) }),
            taxableIncome: try ScreenValue.decimal(taxableIncome),
            federalPITBracket1: try ScreenValue.decimal(federalPITBracket1),
            federalPITBracket2: try ScreenValue.decimal(federalPITBracket2),
            federalPITBracket3: try ScreenValue.decimal(federalPITBracket3),
            federalPITBracket4: try ScreenValue.decimal(federalPITBracket4),
            federalPITBeforeExemption: try ScreenValue.decimal(federalPITBeforeExemption),
            personalExemptionBenefit: try ScreenValue.decimal(personalExemptionBenefit),
            federalTaxCredits: try ScreenValue.decimal(federalTaxCredits),
            ownHomeCreditRegime: .init(rawValue: ownHomeCreditRegime.rawValue),
            ownHomeCredit: try ScreenValue.decimal(ownHomeCredit),
            taxReductions: try ScreenValue.decimal(taxReductions),
            pensionReduction: try ScreenValue.decimal(pensionReduction),
            federalPITAfterReductions: try ScreenValue.decimal(federalPITAfterReductions),
            communalSurcharge: try ScreenValue.decimal(communalSurcharge),
            totalPIT: try ScreenValue.decimal(totalPIT), totalTaxBurden: try ScreenValue.decimal(totalTaxBurden),
            effectiveRate: try ScreenValue.decimal(effectiveRate),
            marginalRate: try ScreenValue.decimal(marginalRate),
            netTakeHome: try ScreenValue.decimal(netTakeHome),
            monthlyTaxReserve: try ScreenValue.decimal(monthlyTaxReserve),
            propertyTaxEstimate: try ScreenValue.decimal(propertyTaxEstimate),
            dividendWhtReclaim: try ScreenValue.decimal(dividendWhtReclaim),
            savingsInterestTax: try ScreenValue.decimal(savingsInterestTax),
            maritalQuotientTransfer: try ScreenValue.decimal(maritalQuotientTransfer),
            maritalQuotientBenefit: try ScreenValue.decimal(maritalQuotientBenefit),
            serviceVoucherCredit: try ScreenValue.decimal(serviceVoucherCredit),
            breakdown: try breakdown.map { try $0.screenValue() })
    }

    var jsonValue: WireValue {
        let number = TaxJSON.number
        return TaxJSON.object([
            ("grossIncome", number(grossIncome)), ("spouseProfessionalIncome", number(spouseProfessionalIncome)),
            ("householdGrossIncome", number(householdGrossIncome)),
            ("employeeSocialSecurity", number(employeeSocialSecurity)),
            (
                "selfEmployedContributions",
                selfEmployedContributions > 0 ? number(selfEmployedContributions) : nil
            ),
            ("specialSocialSecurityContribution", number(specialSocialSecurityContribution)),
            ("refundableChildCredit", refundableChildCredit > 0 ? number(refundableChildCredit) : nil),
            ("personalExemptionAmount", number(personalExemptionAmount)),
            ("netIncomeAfterSS", number(netIncomeAfterSS)),
            ("professionalExpenses", number(professionalExpenses)),
            ("otherDeductionsTotal", number(otherDeductionsTotal)),
            ("deductions", TaxJSON.object(deductions.map { ($0, number($1)) })),
            ("taxableIncome", number(taxableIncome)), ("federalPITBracket1", number(federalPITBracket1)),
            ("federalPITBracket2", number(federalPITBracket2)),
            ("federalPITBracket3", number(federalPITBracket3)),
            ("federalPITBracket4", number(federalPITBracket4)),
            ("federalPITBeforeExemption", number(federalPITBeforeExemption)),
            ("personalExemptionBenefit", number(personalExemptionBenefit)),
            ("federalTaxCredits", number(federalTaxCredits)),
            ("ownHomeCreditRegime", .string(ownHomeCreditRegime.rawValue)),
            ("ownHomeCredit", number(ownHomeCredit)), ("taxReductions", number(taxReductions)),
            ("pensionReduction", number(pensionReduction)),
            ("federalPITAfterReductions", number(federalPITAfterReductions)),
            ("communalSurcharge", number(communalSurcharge)), ("totalPIT", number(totalPIT)),
            ("totalTaxBurden", number(totalTaxBurden)), ("effectiveRate", number(effectiveRate)),
            ("marginalRate", number(marginalRate)), ("netTakeHome", number(netTakeHome)),
            ("monthlyTaxReserve", number(monthlyTaxReserve)),
            ("propertyTaxEstimate", number(propertyTaxEstimate)),
            ("dividendWhtReclaim", number(dividendWhtReclaim)),
            ("savingsInterestTax", number(savingsInterestTax)),
            ("maritalQuotientTransfer", number(maritalQuotientTransfer)),
            ("maritalQuotientBenefit", number(maritalQuotientBenefit)),
            ("serviceVoucherCredit", number(serviceVoucherCredit)),
            ("breakdown", .array(breakdown.map(\.jsonValue))),
        ])
    }
}

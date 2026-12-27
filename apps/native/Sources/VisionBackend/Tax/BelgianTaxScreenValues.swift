import VisionNativeCore

// The tax engine's results as the tax screens hold them, equal to decoding their JSON form.

extension ActivityTaxResult {
    func screenValue() throws -> OpenAPI.BelgianTaxActivityTaxResult {
        OpenAPI.BelgianTaxActivityTaxResult(
            activityId: TaxPartnerActivityID(rawValue: activityID),
            kind: .init(rawValue: kind.rawValue), forfaitCategory: .init(rawValue: forfaitCategory.rawValue),
            grossIncome: try ScreenValue.decimal(grossIncome),
            employeeSocialSecurity: try ScreenValue.decimal(employeeSocialSecurity),
            socialContributionsPaid: try ScreenValue.decimal(socialContributionsPaid),
            professionalExpenses: try ScreenValue.decimal(professionalExpenses),
            netProfessionalIncome: try ScreenValue.decimal(netProfessionalIncome))
    }
}

extension CategoryTaxResult {
    func screenValue() throws -> OpenAPI.BelgianTaxCategoryTaxResult {
        OpenAPI.BelgianTaxCategoryTaxResult(
            category: .init(rawValue: category.rawValue), method: .init(rawValue: method.rawValue),
            grossAfterContributions: try ScreenValue.decimal(grossAfterContributions),
            professionalExpenses: try ScreenValue.decimal(professionalExpenses),
            unionDuesApplied: try ScreenValue.decimal(unionDuesApplied),
            netIncome: try ScreenValue.decimal(netIncome))
    }
}

extension BracketTax {
    func screenValue() throws -> OpenAPI.BelgianTaxBracketTax {
        OpenAPI.BelgianTaxBracketTax(
            b1: try ScreenValue.decimal(b1), b2: try ScreenValue.decimal(b2), b3: try ScreenValue.decimal(b3),
            b4: try ScreenValue.decimal(b4), total: try ScreenValue.decimal(total))
    }
}

extension ExemptionAllocation {
    func screenValue() throws -> OpenAPI.BelgianTaxExemptionAllocation {
        OpenAPI.BelgianTaxExemptionAllocation(
            basic: try ScreenValue.decimal(basic), disability: try ScreenValue.decimal(disability),
            dependentSupplements: try ScreenValue.decimal(dependentSupplements),
            isolatedParentSupplement: try ScreenValue.decimal(isolatedParentSupplement),
            ownTotal: try ScreenValue.decimal(ownTotal), transferredIn: try ScreenValue.decimal(transferredIn),
            transferredOut: try ScreenValue.decimal(transferredOut), total: try ScreenValue.decimal(total),
            applied: try ScreenValue.decimal(applied))
    }
}

extension TaxReductionBreakdown {
    func screenValue() throws -> OpenAPI.BelgianTaxTaxReductionBreakdown {
        OpenAPI.BelgianTaxTaxReductionBreakdown(
            pension: try ScreenValue.decimal(pension), lifeInsurance: try ScreenValue.decimal(lifeInsurance),
            groupInsurance: try ScreenValue.decimal(groupInsurance),
            donations: try ScreenValue.decimal(donations), childcare: try ScreenValue.decimal(childcare),
            domesticHelp: try ScreenValue.decimal(domesticHelp),
            serviceVouchers: try ScreenValue.decimal(serviceVouchers), total: try ScreenValue.decimal(total))
    }
}

extension MaritalQuotientResult {
    func screenValue() throws -> OpenAPI.BelgianTaxMaritalQuotientResult {
        OpenAPI.BelgianTaxMaritalQuotientResult(
            applied: applied, transfer: try ScreenValue.decimal(transfer),
            fromPartnerId: fromPartnerID.map { .init(rawValue: $0.rawValue) },
            toPartnerId: toPartnerID.map { .init(rawValue: $0.rawValue) },
            target: try ScreenValue.decimal(target), cap: try ScreenValue.decimal(cap),
            benefit: try ScreenValue.decimal(benefit))
    }
}

extension AssessmentDecision {
    func screenValue() -> OpenAPI.BelgianTaxAssessmentDecision {
        OpenAPI.BelgianTaxAssessmentDecision(
            mode: .init(rawValue: mode.rawValue), reason: .init(rawValue: reason), legalBasis: legalBasis, electable: electable ? true : nil,
            partnerIds: partnerIDs.map { .init(rawValue: $0.rawValue) })
    }
}

extension HouseholdTaxIssue {
    func screenValue() -> OpenAPI.BelgianTaxHouseholdTaxIssue {
        OpenAPI.BelgianTaxHouseholdTaxIssue(
            code: .init(rawValue: code), severity: .init(rawValue: severity.rawValue),
            partnerId: partnerID.map { .init(rawValue: $0.rawValue) }, activityId: activityID.map(TaxPartnerActivityID.init(rawValue:)))
    }
}

extension HouseholdTotals {
    func screenValue() throws -> OpenAPI.BelgianTaxHouseholdTotals {
        OpenAPI.BelgianTaxHouseholdTotals(
            grossIncome: try ScreenValue.decimal(grossIncome),
            employeeSocialSecurity: try ScreenValue.decimal(employeeSocialSecurity),
            professionalExpenses: try ScreenValue.decimal(professionalExpenses),
            netProfessionalIncome: try ScreenValue.decimal(netProfessionalIncome),
            taxableIncome: try ScreenValue.decimal(taxableIncome),
            federalPITBeforeExemption: try ScreenValue.decimal(federalPITBeforeExemption),
            personalExemptionBenefit: try ScreenValue.decimal(personalExemptionBenefit),
            taxReductions: try ScreenValue.decimal(taxReductions),
            federalPITAfterReductions: try ScreenValue.decimal(federalPITAfterReductions),
            communalSurcharge: try ScreenValue.decimal(communalSurcharge),
            totalPIT: try ScreenValue.decimal(totalPIT),
            specialSocialSecurityContribution: try ScreenValue.decimal(specialSocialSecurityContribution),
            propertyTaxEstimate: try ScreenValue.decimal(propertyTaxEstimate),
            totalTaxBurden: try ScreenValue.decimal(totalTaxBurden),
            netTakeHome: try ScreenValue.decimal(netTakeHome),
            dividendWhtReclaim: try ScreenValue.decimal(dividendWhtReclaim),
            savingsInterestTax: try ScreenValue.decimal(savingsInterestTax),
            refundableChildCredit: try ScreenValue.decimal(refundableChildCredit))
    }
}

extension PartnerTaxResult {
    func screenValue() throws -> OpenAPI.BelgianTaxPartnerTaxResult {
        OpenAPI.BelgianTaxPartnerTaxResult(
            partnerId: .init(rawValue: partnerID.rawValue),
            activities: try activities.map { try $0.screenValue() },
            categories: try categories.map { try $0.screenValue() },
            grossIncome: try ScreenValue.decimal(grossIncome),
            employeeSocialSecurity: try ScreenValue.decimal(employeeSocialSecurity),
            professionalExpenses: try ScreenValue.decimal(professionalExpenses),
            unionDuesApplied: try ScreenValue.decimal(unionDuesApplied),
            netProfessionalIncome: try ScreenValue.decimal(netProfessionalIncome),
            otherTaxableIncome: try ScreenValue.decimal(otherTaxableIncome),
            alimonyDeduction: try ScreenValue.decimal(alimonyDeduction),
            taxableIncomeBeforeQuotient: try ScreenValue.decimal(taxableIncomeBeforeQuotient),
            quotientAdjustment: try ScreenValue.decimal(quotientAdjustment),
            taxableIncome: try ScreenValue.decimal(taxableIncome), bracketTax: try bracketTax.screenValue(),
            exemption: try exemption.screenValue(), exemptionBenefit: try ScreenValue.decimal(exemptionBenefit),
            pitAfterExemption: try ScreenValue.decimal(pitAfterExemption),
            reductions: try reductions.screenValue(),
            ownHomeCreditRegime: .init(rawValue: ownHomeCreditRegime.rawValue),
            ownHomeCredit: try ScreenValue.decimal(ownHomeCredit),
            pensionReduction: try ScreenValue.decimal(pensionReduction),
            reductionsApplied: try ScreenValue.decimal(reductionsApplied),
            federalPITAfterReductions: try ScreenValue.decimal(federalPITAfterReductions),
            communalSurcharge: try ScreenValue.decimal(communalSurcharge),
            totalPIT: try ScreenValue.decimal(totalPIT),
            specialSocialSecurityContribution: try ScreenValue.decimal(specialSocialSecurityContribution),
            csssSubject: csssSubject, dividendWhtReclaim: try ScreenValue.decimal(dividendWhtReclaim),
            savingsInterestTax: try ScreenValue.decimal(savingsInterestTax),
            marginalRate: try ScreenValue.decimal(marginalRate))
    }
}

extension HouseholdTaxResult.SpecialContribution {
    func screenValue() throws -> OpenAPI.BelgianTaxHouseholdCsssResult {
        OpenAPI.BelgianTaxHouseholdCsssResult(
            scale: .init(rawValue: scale), base: try ScreenValue.decimal(base),
            total: try ScreenValue.decimal(total))
    }
}

extension HouseholdTaxResult {
    func screenValue() throws -> OpenAPI.BelgianTaxHouseholdTaxResult {
        OpenAPI.BelgianTaxHouseholdTaxResult(
            engineVersion: 2, incomeYear: try ScreenValue.integer(incomeYear),
            assessment: assessment.screenValue(), partners: try partners.map { try $0.screenValue() },
            quotient: try quotient.screenValue(), csss: try csss.screenValue(),
            propertyTaxEstimate: try ScreenValue.decimal(propertyTaxEstimate), totals: try totals.screenValue(),
            issues: issues.map { $0.screenValue() })
    }
}

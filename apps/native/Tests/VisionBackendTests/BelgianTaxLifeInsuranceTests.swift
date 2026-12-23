import Foundation
import Testing

@testable import VisionBackend

/// The life-insurance cap follows net professional income (tax source audit, finding 3).
@Suite struct BelgianTaxLifeInsuranceTests {
    @Test func theLimitIsFifteenPercentOfTheFirstTranchePlusSixOfTheRest() throws {
        for table in BelgianTaxTable.byYear {
            let limit = { PersonalIncomeTax.lifeInsuranceLimit(netProfessionalIncome: $0, table) }
            #expect(limit(-100) == 0 && limit(0) == 0)
            #expect(abs(limit(2_040) - 306) < 1e-9)
            #expect(abs(limit(20_000) - 1_383.60) < 1e-9)
            #expect(abs(limit(35_733.33) - 2_327.60) < 0.01)
            #expect(limit(37_800) == 2_450 && limit(200_000) == 2_450)
        }
    }

    @Test func aHouseholdOnALowIncomeGetsTheLowerLimit() throws {
        func reduction(gross: Int) throws -> (net: Double, life: Double) {
            let json = """
                {"version":2,"taxYear":2025,"profileConfigured":true,"region":"flanders","communalSurchargePercent":7,
                "partners":[{"id":"A","isDisabled":false,
                "activities":[{"id":"a","kind":"employee","grossIncome":\(gross)}],
                "professionalExpenses":{},"unionDues":0,"otherTaxableIncome":0,"alimonyPaid":0,
                "reductions":{"personalPensionContributions":0,"lifeInsurancePremiums":3000,
                "lifeInsuranceEligible":true,
                "charitableDonations":0,"childcareCosts":0,"medicalExpenses":0}}],"relationship":{"events":[]},
                "dependents":{"children":0,"otherPersons":0},"home":{"cadastralIncome":0,"mortgageInterestPaid":0}}
                """
            let stored = try #require(WireValue.parse(Data(json.utf8))?.objectValue)
            let partner = try #require(try HouseholdTax.compute(TaxHousehold(stored)).partners.first)
            return (partner.netProfessionalIncome, partner.reductions.lifeInsurance)
        }
        let low = try reduction(gross: 25_000)
        #expect(low.net > 2_040 && low.net < 37_773)
        #expect(abs(low.life - (183.60 + 0.06 * low.net) * 0.3) < 1e-9)
        #expect(try reduction(gross: 90_000).life == 735)
    }
}

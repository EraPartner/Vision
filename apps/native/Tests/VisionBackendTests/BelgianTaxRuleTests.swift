import Foundation
import Testing

@testable import VisionBackend

/// Tax rules read from the WIB 92 and FPS circulars, each against an amount worked out by hand
/// from the text (docs/reference/belgian-tax-rule-matrix.md names the sources).
@Suite struct BelgianTaxRuleTests {
    private static let union = #"{"id":"e","kind":"marriage","date":"2010-06-01"}"#

    /// One activity per partner, with `partner`, `reductions` and `household` text added to the JSON.
    /// Every household pays no communal surcharge and lives in Flanders unless it says otherwise.
    private static func compute(
        _ activities: [String], partner: [String] = [], reductions: [String] = [], married: Bool = false,
        dependents: String = #""children":0"#, home: String = "", year: Int = 2025, region: String = "flanders"
    ) throws -> HouseholdTaxResult {
        let partners = activities.enumerated().map { index, activity in
            let own = partner.count > index ? partner[index] : ""
            let reduction = reductions.count > index ? reductions[index] : ""
            return #"{"id":"\#(index == 0 ? "A" : "B")","activities":[\#(activity)],"reductions":{\#(reduction)}\#(own)}"#
        }
        let json = """
            {"version":2,"taxYear":\(year),"region":"\(region)","communalSurchargePercent":0,
            "partners":[\(partners.joined(separator: ","))],"relationship":{"events":[\(married ? union : "")]},
            "dependents":{\(dependents)},"home":{\(home)}}
            """
        return try HouseholdTax.compute(TaxHousehold(#require(WireValue.parse(Data(json.utf8))?.objectValue)))
    }

    private static func net(_ amount: Int) -> String {
        #"{"id":"n","kind":"net_professional_amount","netProfessionalIncome":\#(amount)}"#
    }

    private static func gross(_ kind: String, _ amount: Int, _ more: String = "") -> String {
        #"{"id":"\#(kind)","kind":"\#(kind)","grossIncome":\#(amount)\#(more)}"#
    }

    private static func close(_ value: Double, _ expected: Double) -> Bool { abs(value - expected) < 0.005 }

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

    /// The limit counts pensions as professional income and loses the payments of a loan from before
    /// 2016, up to the basket without its increases (art. 145/6).
    @Test(arguments: [
        (gross("pension", 25_000), "", (306 + 0.06 * 22_960) * 0.3),
        (net(90_000), "", 735.0), (net(90_000), "2012", 51), (net(90_000), "2015", 279), (net(90_000), "2016", 735),
    ])
    func lifeInsurance(activity: String, loanStart: String, reduction: Double) throws {
        let loan = #""mortgageIsPrimaryResidence":true,"mortgageInterestPaid":4000,"mortgageStartYear":"#
        let result = try Self.compute(
            [activity], reductions: [#""lifeInsurancePremiums":3000,"lifeInsuranceEligible":true"#],
            home: loanStart.isEmpty ? "" : loan + loanStart)
        #expect(Self.close(result.partners[0].reductions.lifeInsurance, reduction))
    }

    /// Art. 133: a parent taxed alone gets the supplement with a partner in the home (circular
    /// 2026/C/101 no. 7), not under a joint assessment nor beside treaty-exempt income.
    @Test func theIsolatedParentSupplementFollowsTheAssessment() throws {
        func supplements(married: Bool, treaty: Int = 0) throws -> [Double] {
            try Self.compute(
                [Self.net(40_000), Self.net(30_000)],
                partner: [#","isIsolatedParent":true"#, #","isIsolatedParent":true,"treatyExemptProfessionalIncome":\#(treaty)"#],
                married: married, dependents: #""children":1,"claimantPartnerId":"A""#
            ).partners.map(\.exemption.isolatedParentSupplement)
        }
        #expect(try supplements(married: false) == [1_980, 0])
        #expect(try supplements(married: true) == [0, 0])
        #expect(try supplements(married: true, treaty: 20_000) == [0, 0])
    }

    /// Julie of circular 2023/C/69, whose credit before its cap is the tax on her child supplements.
    @Test func theChildCreditMatchesTheCircularsExample() {
        let scale: [BelgianTaxTable.Bracket] = [
            .init(from: 0, to: 9_750, rate: 0.25), .init(from: 9_750, to: 13_870, rate: 0.3),
            .init(from: 13_870, to: 23_120, rate: 0.4),
        ]
        let credit = HouseholdExemptions.childCredit(
            otherExemption: 10_960, childSupplements: 4_865, taxableIncome: 10_990, incomeTax: 2_747.50, scale)
        #expect(Self.close(credit, 1_655))
    }

    /// Art. 134 §3 and §4: the unused tax on the child supplements comes back, at most 550 a child;
    /// a spouse's whole surplus moves to the one with the supplements and counts first.
    @Test(arguments: [([12_000], 1, 294.0), ([12_000], 2, 1_100), ([12_000, 5_000], 1, 550), ([40_000], 2, 0)])
    func theChildCredit(incomes: [Int], children: Int, credit: Double) throws {
        let result = try Self.compute(
            incomes.map(Self.net), married: true, dependents: #""children":\#(children)"#)
        #expect(Self.close(result.totals.refundableChildCredit, credit))
        #expect(Self.close(result.totals.netTakeHome - result.totals.grossIncome + result.totals.totalPIT, credit))
    }

    /// Art. 134 §4 al. 3: the pension reduction already leaves A, the higher income, no tax.
    @Test func theSupplementsGoToTheLowerIncomeWhenThatSavesTax() throws {
        let result = try Self.compute(
            [Self.gross("pension", 18_500, #","pensionKind":"other""#), Self.net(18_000)], married: true,
            dependents: #""children":1"#)
        #expect(result.partners.map(\.exemption.dependentSupplements) == [0, 1_980])
        #expect(Self.close(result.totals.totalPIT, 1_458))
    }

    /// Art. 178/1: the autonomy factor of Brussels (0.995) comes before the other reductions.
    @Test func reductionsComeOffTheReducedStateTax() throws {
        let result = try Self.compute(
            [Self.net(40_000)], reductions: [#""personalPensionContributions":1000,"pensionEligible":true"#],
            region: "brussels")
        #expect(Self.close(result.totals.totalPIT, 11_384.50 * 0.995 - 300))
    }

    /// Arts 51 and 52, 7°: a director's own contributions come off before the 3% lump sum.
    @Test func aDirectorDeductsTheContributionsPaid() throws {
        let result = try Self.compute([Self.gross("director", 50_000, #","socialContributionsPaid":10000"#)])
        #expect(Self.close(result.partners[0].netProfessionalIncome, 38_800))
    }

    /// Arts 145/34 and 145/35: half of the staff's wages counts, and spouses share both reductions
    /// by taxed income, here 3 to 1.
    @Test func spousesShareChildcareAndStaffReductions() throws {
        let paid =
            #""domesticHelpCosts":10000,"domesticHelpEligible":true,"childcareCosts":1000,"childcareEligibleDays":100,"childcareEligible":true"#
        let reductions = try Self.compute(
            [Self.net(45_000), Self.net(15_000)], reductions: ["", paid], married: true, year: 2024
        ).partners.map(\.reductions)
        #expect(Self.close(reductions[0].domesticHelp, 1_125) && Self.close(reductions[1].domesticHelp, 375))
        #expect(Self.close(reductions[0].childcare, 337.50) && Self.close(reductions[1].childcare, 112.50))
    }

    /// Circular Ci.RH.331/483.361 no. 17: alimony lowers the pension that leaves the base pro rata.
    @Test func alimonyLowersTheExcludedPension() throws {
        let result = try Self.compute(
            [Self.gross("pension", 20_000) + "," + Self.gross("employee", 40_000)],
            partner: [#","alimonyPaid":5000"#])
        let person = result.partners[0]
        let share = person.taxableIncome / person.netProfessionalIncome
        #expect(share < 1 && Self.close(result.csss.base, person.taxableIncome - 20_000 * share))
    }
}

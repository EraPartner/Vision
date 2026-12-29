import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Regression tests for the Belgian tax page and the reports (bug sweep, A12 findings), each
/// against a freshly migrated database.
@Suite struct BugSweepTaxReportsTests {
    typealias Seed = BugSweepAccountsTests
    typealias Statistics = BugSweepStatisticsTests

    /// The income category every tax seed below ticks as taxable.
    static let salary = 80

    static func taxDashboard(
        _ database: BackendDatabase, year: Int? = nil, today: String, window: StatisticsWindow = .all
    ) async throws -> TaxDashboardData {
        try await Statistics.home(database).taxDashboard(year: year, query: try Statistics.query(today, window: window))
    }

    /// A stored one-person profile with `salary` as its only income category.
    static func profile(taxYear: Int, gross: Int = 60_000) -> String {
        Statistics.setting(
            "belgian_tax_profile",
            #"{"grossAnnualIncome":\#(gross),"profileConfigured":true,"taxYear":\#(taxYear),"#
                + #""taxIncomeCategoryIds":[\#(salary)]}"#)
    }

    // MARK: - A12-12

    /// In January 2027 the page names the year without a table and the year whose amounts it uses.
    @Test func aYearWithoutATableNamesTheTableItUses() async throws {
        let database = try Seed.database(
            [
                Seed.account(1), Statistics.category(Self.salary, "SALARY"), Self.profile(taxYear: 2027),
                Seed.transaction(1, "2026-12-20", "4000", category: Self.salary),
                Seed.transaction(2, "2027-01-20", "4000", category: Self.salary),
            ], today: "2027-02-01")
        let data = try await Self.taxDashboard(database, today: "2027-02-01")
        #expect(data.year == 2027 && data.tableYear == 2026)
        #expect(data.yearlyIncome.map(\.year) == ["2026", "2027"])
        #expect(data.yearlyIncome.map(\.tableYear) == [nil, 2026])
        let past = try await Self.taxDashboard(database, year: 2026, today: "2027-02-01")
        #expect(past.tableYear == nil)
        #expect(try await Self.taxDashboard(database, year: 2022, today: "2027-02-01").tableYear == 2024)
    }

    // MARK: - Portfolio tax page (A12-1, A12-4, A12-14, A12-16)

    typealias Holdings = BugSweepSnapshotsTests

    static func trade(
        _ id: Int, on investment: Int = 1, _ type: String, _ date: String, _ amount: String, units: String = "0",
        taxes: String = "0", fees: String = "0", convention: String = "unknown", role: String = "standard"
    ) -> String {
        "INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, units, taxes, fees, currency,"
            + " dividend_amount_convention, income_recognition_role, created_at, updated_at) VALUES"
            + " (\(id), \(investment), '\(type)', '\(date)', vision_numeric('\(amount)', 18, 4),"
            + " vision_numeric('\(units)', 18, 8), vision_numeric('\(taxes)', 18, 4), vision_numeric('\(fees)', 18, 4),"
            + " 'EUR', '\(convention)', '\(role)', \(Holdings.stamp), \(Holdings.stamp))"
    }

    static func portfolioTax(
        _ database: BackendDatabase, year: Int, currency: CurrencyCode = .eur
    ) async throws -> VisionNativeCore.PortfolioTaxDashboard {
        try await BackendPortfolioService(
            dependencies: InProcessBackend.AppDependencies(
                database: database, fetcher: ParityTests.StubFetcher(stubs: [:]))
        ).portfolioTaxDashboard(year: year, currency: currency)
    }

    /// A dividend marked gross gives its reclaim, and income received as units is no dividend.
    @Test func aClassifiedDividendGivesItsReclaim() async throws {
        let database = try Seed.database(
            [
                Holdings.investment(1),
                Self.trade(1, "dividend", "2024-05-02", "100", taxes: "30", convention: "gross"),
                Self.trade(2, "dividend", "2024-06-03", "70", taxes: "30", convention: "net"),
                Self.trade(3, "dividend", "2024-07-01", "50", role: "included_in_units"),
            ], today: "2026-06-15")
        let data = try await Self.portfolioTax(database, year: 2024)
        #expect(data.dividend.unknownDividendConventionCount == 0)
        #expect(data.dividend.dividendWhtReclaim == 60 && data.dividend.dividendWhtNetCost == 0)
        #expect(data.dividend.totalDividendIncome == 170)
        #expect(data.hasInKindIncomeUnclassified)
    }

    /// The costs of the first year stay when a holding pays interest every day after it.
    @Test func theOldestCostsOfABusyHoldingStay() async throws {
        let database = try Seed.database(
            [
                Holdings.investment(1, "crypto"),
                Self.trade(1, "buy", "2023-01-02", "1000", units: "1", taxes: "35", fees: "12"),
                "INSERT INTO portfolio_transactions (id, investment_id, type, date, amount, currency, created_at, updated_at)"
                    + " WITH RECURSIVE day(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM day WHERE n < 1199)"
                    + " SELECT n + 1, 1, 'interest', date('2023-01-02', '+' || n || ' days'), vision_numeric('1', 18, 4), 'EUR',"
                    + " \(Holdings.stamp), \(Holdings.stamp) FROM day",
            ], today: "2026-06-15")
        let data = try await Self.portfolioTax(database, year: 2023)
        #expect(data.totals.totalRecordedTaxes == 35 && data.totals.totalRecordedFees == 12)
    }

    /// The income tax is a euro amount: a dollar page shows it in dollars, alone and in the sum.
    @Test func theIncomeTaxIsInTheCurrencyOfThePage() async throws {
        let database = try Seed.database(
            [
                Self.profile(taxYear: 2026), Holdings.investment(1),
                Self.trade(1, "buy", "2026-03-02", "1000", units: "10", taxes: "8"),
                Seed.rate("USD", "2026-01-02", "0.8", latest: true),
            ], today: "2026-06-15")
        let euros = try await Statistics.home(database).taxOverview(year: 2026).calculation.totalPIT
        #expect(euros > 10_000)
        func isClose(_ value: Decimal, _ expected: Decimal) -> Bool { abs(value - expected) < Decimal(1) / 100 }
        let data = try await Self.portfolioTax(database, year: 2026, currency: #require(CurrencyCode(rawValue: "USD")))
        #expect(isClose(data.totals.totalPIT, euros / Decimal(8) * 10))
        #expect(isClose(data.totals.portfolioTaxesPlusPIT, euros / Decimal(8) * 10 + 10))
        // Without a rate the euro amount is left out and the page says so.
        let yen = try await Self.portfolioTax(database, year: 2026, currency: #require(CurrencyCode(rawValue: "JPY")))
        #expect(yen.totals.totalPIT == 0 && yen.unconvertedCurrencies.contains(.eur))
    }

    /// A house is not in a securities account.
    @Test func aHouseIsNotInTheSecuritiesAccountTax() async throws {
        func estimate(units: String) async throws -> Decimal {
            let database = try Seed.database(
                [
                    Holdings.investment(1, "real_estate", price: nil), Self.trade(1, "buy", "2025-03-03", "800000"),
                    Holdings.investment(2), Self.trade(2, on: 2, "buy", "2025-03-03", "250000", units: units),
                ], today: "2026-06-15")
            return try await Self.portfolioTax(database, year: 2026).estimates.tacrEstimate
        }
        #expect(try await estimate(units: "25000") == 0)
        #expect(try await estimate(units: "120000") == 1800)
    }

    // MARK: - Recorded income (A12-2, A12-3, A12-11)

    /// A stored household; each partner is a list of (activity kind, entered gross).
    static func household(taxYear: Int, _ partners: [[(kind: String, gross: Int)]]) -> String {
        let people = partners.enumerated().map { index, activities in
            let jobs = activities.enumerated().map { at, job in
                #"{"id":"act_\#(index)_\#(at)","kind":"\#(job.kind)","grossIncome":\#(job.gross)}"#
            }.joined(separator: ",")
            return #"{"id":"\#(index == 0 ? "A" : "B")","isDisabled":false,"activities":[\#(jobs)],"#
                + #""professionalExpenses":{},"unionDues":0,"otherTaxableIncome":0,"alimonyPaid":0,"#
                + #""reductions":{"personalPensionContributions":0,"lifeInsurancePremiums":0,"charitableDonations":0,"#
                + #""childcareCosts":0,"medicalExpenses":0}}"#
        }.joined(separator: ",")
        return Statistics.setting(
            "belgian_tax_household_v2",
            #"{"version":2,"taxYear":\#(taxYear),"profileConfigured":true,"region":"flanders","#
                + #""communalSurchargePercent":7,"partners":[\#(people)],"relationship":{"events":[]},"#
                + #""dependents":{"children":0,"otherPersons":0},"home":{"cadastralIncome":0,"mortgageInterestPaid":0},"#
                + #""taxIncomeCategoryIds":[\#(salary)]}"#)
    }

    /// The tax on the recorded income of 2026 and the tax on the entered household.
    static func yearTax(
        _ partners: [[(kind: String, gross: Int)]], recorded: [String]
    ) async throws -> (recorded: Decimal, entered: Decimal) {
        let database = try Seed.database(
            [
                Seed.account(1), Seed.account(2), "UPDATE accounts SET owner = 'partner' WHERE id = 2",
                Statistics.category(salary, "SALARY"), household(taxYear: 2026, partners),
            ] + recorded, today: "2026-12-31")
        let data = try await taxDashboard(database, today: "2026-12-31")
        return (
            try #require(data.yearlyIncome.first { $0.year == "2026" }).estimatedTax,
            try await Statistics.home(database).taxOverview(year: 2026).calculation.totalPIT)
    }

    /// Recorded income that equals the entered income has the tax of the entered income, also with
    /// a side business.
    @Test func aSideBusinessIsNotTaxedTwice() async throws {
        let one = try await Self.yearTax(
            [[("employee", 40_000), ("self_employed_profits", 20_000)]],
            recorded: [Seed.transaction(1, "2026-06-01", "60000", category: Self.salary)])
        #expect(one.recorded == one.entered && one.entered > 10_000)
        let two = try await Self.yearTax(
            [[("employee", 30_000)], [("self_employed_profits", 20_000), ("employee", 40_000)]],
            recorded: [
                Seed.transaction(1, "2026-06-01", "30000", category: Self.salary),
                Seed.transaction(2, "2026-06-02", "60000", account: 2, category: Self.salary),
            ])
        #expect(two.recorded == two.entered)
    }

    // MARK: - Self-employed contributions and net amounts (A12-17, A12-18)

    /// The calculation of 2026 for one person with one activity, given by its kind and amounts.
    static func calculation(
        _ kind: String, _ amounts: String
    ) async throws -> OpenAPI.BelgianTaxHistoricalCalculation {
        let stored = household(taxYear: 2026, [[(kind, 1)]]).replacingOccurrences(of: #""grossIncome":1"#, with: amounts)
        let database = try Seed.database([Seed.account(1), stored], today: "2026-12-31")
        return try await Statistics.home(database).taxOverview(year: 2026).calculation
    }

    private static func close(_ amount: Decimal?, _ expected: Decimal) -> Bool {
        amount.map { ($0 - expected).magnitude < 0.005 } ?? false
    }

    /// The contributions a self-employed person paid lower the taxable income and are no take-home.
    @Test func paidContributionsAreDeductedAndSpent() async throws {
        let without = try await Self.calculation("self_employed_profits", #""grossIncome":60000"#)
        let paid = try await Self.calculation(
            "self_employed_profits", #""grossIncome":60000,"socialContributionsPaid":12000"#)
        #expect(without.selfEmployedContributions == nil && Self.close(without.netTakeHome, 60_000 - without.totalPIT))
        #expect(paid.selfEmployedContributions == 12_000)
        #expect(paid.totalPIT < without.totalPIT - 5_000)
        #expect(Self.close(paid.netTakeHome, 48_000 - paid.totalPIT))
        #expect(Self.close(paid.totalTaxBurden, 12_000 + paid.totalPIT))
        let expenses = try #require(paid.professionalExpenses)
        #expect(Self.close(paid.taxableIncome, 48_000 - expenses))
        #expect(paid.breakdown?.contains { $0.label == "Self-employed social contributions" && $0.amount == -12_000 } == true)
    }

    /// An amount entered as net professional income is taxable income, with its marginal rate.
    @Test func aNetProfessionalAmountIsTaxableIncome() async throws {
        let net = try await Self.calculation(
            "net_professional_amount", #""grossIncome":0,"netProfessionalIncome":50000"#)
        #expect(net.taxableIncome == 50_000 && net.marginalRate == 45)
        #expect(Self.close(net.netTakeHome, 50_000 - net.totalPIT))
    }

    /// The rows the Taxes screen shows add up to its totals, with a net professional amount and
    /// with the factor of Brussels.
    @Test(arguments: [("brussels", true), ("flanders", false)])
    func theShownTaxRowsAddUp(region: String, hasFactor: Bool) async throws {
        let stored = Self.household(taxYear: 2026, [[("employee", 60_000), ("net_professional_amount", 1)]])
            .replacingOccurrences(of: #""grossIncome":1}"#, with: #""grossIncome":0,"netProfessionalIncome":10000}"#)
            .replacingOccurrences(of: "flanders", with: region)
        let database = try Seed.database([Seed.account(1), stored], today: "2026-12-31")
        let overview = try await Statistics.home(database).taxOverview(year: 2026)
        let tax = overview.calculation
        #expect(tax.netProfessionalAmounts == 10_000)
        let kept = try #require(tax.netIncomeAfterSS) - (tax.professionalExpenses ?? 0) - (tax.otherDeductionsTotal ?? 0)
        #expect(Self.close(tax.taxableIncome, kept + 10_000))
        #expect((overview.regionalReduction != nil) == hasFactor)
        let less = (tax.personalExemptionBenefit ?? 0) + (tax.federalTaxCredits ?? 0) + (overview.regionalReduction ?? 0)
        #expect(Self.close(tax.federalPITAfterReductions, try #require(tax.federalPITBeforeExemption) - less))
    }

    /// Four quarterly payments of 15,000 a year are 60,000 of income, not the 120,000 of two years.
    @Test func quarterlyPayIsOneYearOfIncome() async throws {
        let payments = [2025, 2026].flatMap { year in
            ["03", "06", "09", "12"].enumerated().map { index, month in
                Seed.transaction(year * 10 + index, "\(year)-\(month)-15", "15000", category: Self.salary)
            }
        }
        let database = try Seed.database(
            [Seed.account(1), Statistics.category(Self.salary, "SALARY"), Self.profile(taxYear: 2026)] + payments,
            today: "2026-12-31")
        let data = try await Self.taxDashboard(database, today: "2026-12-31")
        #expect(data.monthlyIncomeTax.map(\.period) == ["2026-03", "2026-06", "2026-09", "2026-12"])
        let reserve = data.monthlyIncomeTax.reduce(Decimal(0)) { $0 + $1.estimatedTax }
        let tax = try await Statistics.home(database).taxOverview(year: 2026).calculation.totalPIT
        #expect(abs(reserve - tax) < Decimal(1) / 100)
    }

    /// Every year on the yearly chart is a whole one, and a year of the past keeps its months.
    @Test func theTaxChartsShowWholeYears() async throws {
        let months = (0..<30).map { index in
            Seed.transaction(
                index + 1, "\(2024 + index / 12)-\(index % 12 < 9 ? "0" : "")\(index % 12 + 1)-10", "2000",
                category: Self.salary)
        }
        let seed = [Seed.account(1), Statistics.category(Self.salary, "SALARY")] + months
        let live = try await Self.taxDashboard(
            try Seed.database(seed + [Self.profile(taxYear: 2026)], today: "2026-06-15"), today: "2026-06-15")
        #expect(live.yearlyIncome.map(\.year) == ["2024", "2025", "2026"])
        #expect(live.yearlyIncome.map(\.income) == [24_000, 24_000, 12_000])
        #expect(live.monthlyIncomeTax.count == 12)
        let past = try await Self.taxDashboard(
            try Seed.database(seed + [Self.profile(taxYear: 2027)], today: "2027-01-10"), year: 2024,
            today: "2027-01-10")
        #expect(past.monthlyIncomeTax.count == 12)
        #expect(past.yearlyIncome.first?.income == 24_000)
    }

    // MARK: - Reports (A12-5, A12-8, A12-9)

    static func context(_ today: String = "2026-06-15") throws -> ReportContext {
        ReportContext(
            currency: "EUR", period: .yearToDate,
            nowMs: epochMilliseconds(try #require(Instant("\(today)T11:00:00.000Z")).date), zone: try AppTimeZone())
    }

    static func text(_ kind: ReportKind, _ sections: [String], _ data: WireValue) throws -> String {
        ReportWords.text(ReportDocument.chapters(kind, sections: sections, data: data, context: try context()))
    }

    static let portfolioSections = ["portfolioExecutiveSummary", "portfolioAllocation", "topHoldings", "assetClassDetail"]

    /// A yen share without a rate is not counted 1:1 as euros, and a share without a quote is not a
    /// 100% loss: the report names both, and the other pages leave them out.
    @Test func holdingsWithoutAValueAreNamedNotValued() async throws {
        let database = try Seed.database(
            [
                Holdings.investment(1), Holdings.trade(1, "buy", "2025-03-03", "80", units: "10"),
                Holdings.investment(2, currency: "JPY", price: "1000"),
                Holdings.trade(2, on: 2, "buy", "2025-03-03", "900000", units: "1000", currency: "JPY"),
                Holdings.investment(3, price: nil), Holdings.trade(3, on: 3, "buy", "2025-03-03", "1000", units: "10"),
            ], today: "2026-06-15")
        let (data, performance, invested) = try await database.run { session in
            (
                try ReportData.portfolio(session, currency: "EUR", period: nil, sections: Self.portfolioSections),
                try InfoFiguresArea.breakdownSummary(try PortfolioSummaryResponse.build(session)),
                try CrossWorkspaceArea.assembleRebalanceInputs(session, currency: "EUR", rates: nil).actualValues
            )
        }
        for section in Self.portfolioSections {
            let text = try Self.text(.portfolio, [section], data)
            #expect(!text.contains("1,000,000") && !text.contains("900,000"), "\(section)")
            #expect(!text.contains("-100.0%"), "\(section)")
            #expect(text.contains("Incomplete") && text.contains("Holding 2, Holding 3"), "\(section)")
        }
        let top = try Self.text(.portfolio, ["topHoldings"], data)
        #expect(top.contains("Unavailable") && top.contains("EUR\u{00A0}100.00"))
        #expect(performance.map(\.id) == [1])
        #expect(invested.reduce(0) { $0 + $1.1 } == 100)
    }

    /// The tax report splits what a broker withheld on a sale as the Portfolio tax page does.
    @Test func theTaxReportSplitsASaleAsThePageDoes() async throws {
        let database = try Seed.database(
            [
                Holdings.investment(1), Self.trade(1, "buy", "2025-03-03", "20000", units: "200", taxes: "70"),
                Self.trade(2, "sell", "2025-07-01", "30000", units: "100", taxes: "105"),
                Self.trade(3, "sell", "2026-07-01", "50000", units: "100", taxes: "1175"),
            ], today: "2026-12-20")
        for (year, exchange, gains) in [(2025, 175.0, 0.0), (2026, 175, 1000)] {
            let page = try await Self.portfolioTax(database, year: year)
            #expect(page.estimates.tobRecorded == Decimal(exchange))
            #expect(page.taxBreakdown.map(\.value).reduce(0, +) == Decimal(exchange + gains))
            let report = try await database.run { session in
                try ReportData.tax(
                    session, currency: "EUR",
                    period: .object(WireObject([("kind", .string("year")), ("year", .number(Double(year)))])),
                    body: WireObject())
            }
            #expect(report.objectValue?["tobTotal"]?.wireNumber == exchange)
            #expect(report.objectValue?["sellTaxTotal"]?.wireNumber == gains)
        }
    }

    /// Property and savings show the money put in, not their value a second time.
    @Test func propertyShowsItsGainInTheReport() throws {
        let latest = WireValue.object(
            WireObject([
                ("invested", .string("280000")), ("value", .string("382000")), ("stocks_etfs_value", .string("12000")),
                ("stocks_etfs_invested", .string("10000")), ("cash_value", .string("370000")),
            ]))
        let buckets = ReportBlocks.assetClassBuckets(latest: latest, breakdown: [])
        #expect(buckets.map(\.value) == [12_000, 370_000])
        #expect(buckets.map(\.invested) == [10_000, 270_000])
        #expect(!buckets.contains { ReportWords.writer.text($0.label).contains("Cash") })
    }

    // MARK: - Financial report (A12-6, A12-7, A12-15)

    /// One section of the financial report over a period, as printed.
    static func financial(
        _ database: BackendDatabase, _ section: String, period: [(String, WireValue)] = [("kind", .string("ytd"))],
        today: String = "2026-06-15"
    ) async throws -> String {
        let period = WireValue.object(WireObject(period))
        let data = try await database.run { session in
            try ReportData.financial(
                session, currency: "EUR", period: period, sections: [section], excludedCategoryIds: [],
                excludedRecipientIds: [])
        }
        var context = try context(today)
        context.period = ReportPeriod(period)
        return ReportWords.text(ReportDocument.chapters(.financial, sections: [section], data: data, context: context))
    }

    /// Salary is no spending category, and a refund does not hide what a category spent: the
    /// categories add up to the expenses of the summary.
    @Test func incomeIsNotASpendingCategory() async throws {
        let database = try Seed.database(
            [
                Seed.account(1), Statistics.category(70, "GROCERIES"), Statistics.category(Self.salary, "SALARY"),
                Seed.transaction(1, "2026-03-01", "48000", category: Self.salary),
                Seed.transaction(2, "2026-03-02", "-6000", category: 70),
                Seed.transaction(3, "2026-03-03", "500", category: 70),
            ], today: "2026-06-15")
        let text = try await Self.financial(database, "categoryBreakdown")
        #expect(text.contains("GROCERIES") && text.contains("EUR\u{00A0}6,000.00"))
        #expect(!text.contains("SALARY"))
        #expect(try await Self.financial(database, "executiveSummary").contains("EUR\u{00A0}6,000.00"))
    }

    /// Money without an exchange rate is named in every section that leaves it out, and its
    /// account has no balance of 0.
    @Test func moneyWithoutARateIsNamedInTheReport() async throws {
        let database = try Seed.database(
            [
                Seed.account(1), Seed.account(2, name: "Savings", currency: "XYZ"),
                Seed.transaction(1, "2026-05-01", "-20"), Seed.transaction(2, "2026-06-01", "-30"),
                Seed.transaction(3, "2026-05-02", "250000", account: 2, currency: "XYZ"),
                Seed.transaction(4, "2026-06-03", "-400", account: 2, currency: "XYZ"),
            ], today: "2026-06-15")
        for section in ["executiveSummary", "cashflowTrend", "categoryBreakdown", "topRecipients", "bankBalances", "rollingAverages"] {
            let text = try await Self.financial(database, section)
            #expect(text.contains("Incomplete:") && text.contains("available for XYZ"), "\(section)")
        }
        let banks = try await Self.financial(database, "bankBalances")
        #expect(banks.contains("Unavailable") && !banks.contains("EUR\u{00A0}0.00"))
    }

    /// The monthly table says that it stops after 24 months, and the month comparison needs both
    /// months in the period.
    @Test func theFinancialReportSaysWhatItLeavesOut() async throws {
        let months = (0..<30).map { index in
            Seed.transaction(index + 1, "\(2024 + index / 12)-\(index % 12 < 9 ? "0" : "")\(index % 12 + 1)-10", "-100")
        }
        let database = try Seed.database([Seed.account(1)] + months, today: "2026-06-15")
        func custom(from: String) -> [(String, WireValue)] {
            [("kind", .string("custom")), ("from", .string(from)), ("to", .string("2026-06-15"))]
        }
        let summary = try await Self.financial(database, "executiveSummary", period: custom(from: "2024-01-01"))
        #expect(summary.contains("Showing the last 24 of 30 months."))
        #expect(!(try await Self.financial(database, "executiveSummary")).contains("Showing the last"))
        let whole = try await Self.financial(database, "topRecipients", period: custom(from: "2026-05-01"))
        #expect(whole.contains("Month-over-month"))
        let partial = try await Self.financial(database, "topRecipients", period: custom(from: "2026-05-08"))
        #expect(!partial.contains("Month-over-month"))
    }

    /// A report currency the history is never kept in names the ones it is kept in, instead of
    /// asking to come back tomorrow (A12-10).
    @Test func thePerformanceTrendNamesTheCurrenciesOfTheHistory() async throws {
        let database = try Seed.database([], today: "2026-06-15")
        func trend(_ currency: String) async throws -> String {
            let data = try await database.run { session in
                try ReportData.portfolio(session, currency: currency, period: nil, sections: ["performanceTrend"])
            }
            return try Self.text(.portfolio, ["performanceTrend"], data)
        }
        let francs = try await trend("CHF")
        #expect(francs.contains("The portfolio history is kept in EUR.") && !francs.contains("tomorrow"))
        #expect(try await trend("EUR").contains("Check back tomorrow"))
    }
}

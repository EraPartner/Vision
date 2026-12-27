import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Regression tests for the statistics part of the Swift bug sweep (A10 findings), each against a
/// freshly migrated database.
@Suite struct BugSweepStatisticsTests {
    typealias Seed = BugSweepAccountsTests

    static func category(_ id: Int, _ name: String, parent: Int? = nil) -> String {
        "INSERT INTO categories (id, general, detail, name, parent_id, legacy_compatible, created_at, updated_at) VALUES"
            + " (\(id), '\(name)', '\(name)', '\(name)', \(parent.map(String.init) ?? "NULL"), 0, \(Seed.stamp), \(Seed.stamp))"
    }

    static func setting(_ key: String, _ json: String) -> String {
        "INSERT INTO user_settings (key, value, updated_at) VALUES ('\(key)', vision_jsonb('\(json)'), \(Seed.stamp))"
    }

    static func decimal(_ text: String) throws -> Decimal { try #require(Decimal(string: text)) }

    static func home(_ database: BackendDatabase) -> BackendHomeService {
        BackendHomeService(database: database, caches: BackendResponseCaches())
    }

    static func query(_ today: String, window: StatisticsWindow = .all) throws -> StatisticsQuery {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "Europe/Brussels"))
        return StatisticsQuery(
            currency: .eur, window: window, exclusions: InsightExclusions(),
            today: try #require(Instant("\(today)T11:00:00.000Z")).date, calendar: calendar)
    }

    // MARK: - A10-1

    /// Home shows a new transaction at once, before the summary tables are refilled, and reads the
    /// tables again after the refill.
    @Test func homeShowsATransactionBeforeTheTablesAreRefilled() async throws {
        let database = try Seed.database(
            [Seed.account(1), Seed.transaction(1, "2026-06-01", "-100")], today: "2026-06-15")
        let views = MaterializedViewRefresher(database: database)
        try await views.refresh()
        let home = Self.home(database)
        func june() async throws -> Decimal? {
            try await home.homeMonthly(currency: .eur, exclusions: InsightExclusions()).months.last?.total_spending
        }
        #expect(try await june() == -100)
        let service = BackendTransactionsService(
            database: database, followUps: LedgerFollowUps(database: database, views: views), views: views)
        _ = try await service.createTransaction(
            OpenAPI.TransactionCreate(
                transactionDate: try #require(CalendarDay("2026-06-10")), accountId: 1, recipientId: 1, memo: "Rent",
                amount: -1000, currency: .eur))
        #expect(try await june() == -1100)
        let live = try await home.statisticsMonthly(try Self.query("2026-06-15"))
        #expect(live.months.last?.total_spending == -1100)

        try await views.refresh()
        #expect(try await june() == -1100)
        // A write of the same database body counts too, and so does a table that missed one.
        let (current, afterWrite) = try await database.run { session in
            let current = session.connection.derivedTablesAreCurrent
            _ = try session.rows("UPDATE transactions SET amount = '-1.0000' WHERE id = 1")
            return (current, try AggregationsArea.monthlySummaryData(
                session, target: "EUR", excludedCategoryIds: [], excludedRecipientIds: [], startDate: nil,
                endDate: nil, allTime: false).data["summary"]?.objectValue?["total_spending"]?.wireNumber)
        }
        #expect(current)
        #expect(afterWrite == -1001)
    }

    // MARK: - A10-2 and A10-3

    static func overspend(_ seed: [String], today: String = "2026-06-15") async throws -> [StatisticsDigest.Outlier] {
        try await home(try Seed.database(seed, today: today)).statisticsDigest().categoryOutliers
    }

    static func months(_ first: Int, amount: String, category: Int? = 70) -> [String] {
        (1...5).map { Seed.transaction(first + $0, "2026-0\($0)-05", amount, category: category) }
    }

    /// A hotel in yen counts at its worth, in the display currency.
    @Test func theOverspendInsightConvertsForeignAmounts() async throws {
        let seed =
            [Seed.account(1), Self.category(70, "Travel"), Seed.rate("JPY", "2026-06-01", "0.006", latest: true)]
            + Self.months(100, amount: "-100")
            + [Seed.transaction(1, "2026-06-10", "-20000", currency: "JPY", category: 70)]
        #expect(try await Self.overspend(seed).isEmpty)
        let more = seed + [Seed.transaction(2, "2026-06-11", "-10000", currency: "JPY", category: 70)]
        let finding = try #require(try await Self.overspend(more).first)
        #expect(finding.currentAmount == 180 && finding.baselineMedian == 100 && finding.currency == .eur)

        let dollars = more + [
            Seed.rate("USD", "2025-12-01", "0.5", latest: true),
            Self.setting("app_settings", #"{"defaultCurrency":"USD"}"#),
        ]
        let shown = try #require(try await Self.overspend(dollars).first)
        #expect(shown.currentAmount == 360 && shown.baselineMedian == 200 && shown.currency?.rawValue == "USD")
    }

    /// Transfers are no spending, and a payee's default category counts.
    @Test func theOverspendInsightReadsTheRowsOfTheCategoryTable() async throws {
        let seed = [Seed.account(1), Self.category(70, "Savings")] + Self.months(100, amount: "-100")
        let transfer = seed + [
            Seed.transaction(1, "2026-06-10", "-3000", category: 70), "UPDATE transactions SET is_transfer = 1",
        ]
        #expect(try await Self.overspend(transfer).isEmpty)

        let throughPayee =
            [Seed.account(1), Self.category(70, "Groceries"), "UPDATE recipients SET default_category_id = 70 WHERE id = 1"]
            + Self.months(100, amount: "-100", category: nil)
            + [Seed.transaction(1, "2026-06-10", "-400"), Seed.transaction(2, "2026-06-11", "-50", category: 70)]
        let finding = try #require(try await Self.overspend(throughPayee).first)
        #expect(finding.categoryId == 70 && finding.currentAmount == 450 && finding.baselineMedian == 100)
    }

    // MARK: - A10-4

    /// The badge and the AI tool read the forecast first; the page still shows its alert, for as
    /// long as the baseline is younger than a day.
    @Test func theForecastAlertWaitsForThePage() async throws {
        let database = try Seed.database([Seed.account(1)], today: "2026-06-15")
        func moved(isShown: Bool) async throws -> Bool? {
            try await database.run { session in
                try InsightsArea.cashForecastInsight(session, isShown: isShown)?["movedSignificantly"]
            } == .bool(true)
        }
        #expect(try await moved(isShown: false) == false)
        try await database.run { try $0.rows(Seed.transaction(1, "2026-06-15", "-1200")) }
        for isShown in [false, true, false, true] { #expect(try await moved(isShown: isShown) == true) }
        let page = try await Self.home(database).statisticsDigest()
        #expect(page.cashForecast?.movedSignificantly == true)

        try await database.run {
            try $0.rows("UPDATE insight_cash_projections SET observed_at = sub_interval(observed_at, '2 days')")
        }
        for (isShown, expected) in [(false, true), (false, true), (true, true), (true, false)] {
            #expect(try await moved(isShown: isShown) == expected)
        }
    }

    // MARK: - A10-5

    /// A dismissed price change comes back when the price changes again, and can be dismissed again.
    @Test func aLaterPriceChangeIsNotDismissed() async throws {
        let charges = [
            ("2026-01-05", "-11.99"), ("2026-02-05", "-11.99"), ("2026-03-05", "-11.99"), ("2026-04-05", "-13.99"),
            ("2026-05-05", "-13.99"),
        ].enumerated().map { Seed.transaction($0.offset + 1, $0.element.0, $0.element.1) }
        let database = try Seed.database([Seed.account(1)] + charges, today: "2026-06-15")
        func prices() async throws -> [Decimal] {
            try await Self.home(database).statisticsDigest().subscriptionCreep.priceChanges.map(\.newAmount)
        }
        func dismissed(_ day: String) async throws {
            let change = try #require(try await Self.home(database).statisticsDigest().subscriptionCreep.priceChanges.first)
            try await Self.home(database).dismissStatisticsInsight(change.dismissal)
            try await database.run { try $0.rows("UPDATE insight_dismissals SET dismissed_at = '\(day)T09:00:00.000000Z'") }
        }
        #expect(try await prices() == [try Self.decimal("13.99")])
        try await dismissed("2026-05-10")
        #expect(try await prices() == [])
        try await database.run { try $0.rows(Seed.transaction(10, "2026-06-05", "-17.99")) }
        #expect(try await prices() == [try Self.decimal("17.99")])
        // The second dismissal moves the day on: the row itself stays the only one of the payee.
        let change = try #require(try await Self.home(database).statisticsDigest().subscriptionCreep.priceChanges.first)
        try await Self.home(database).dismissStatisticsInsight(change.dismissal)
        #expect(try await prices() == [])
    }

    // MARK: - A10-6 and A10-8

    static let payees =
        "INSERT INTO recipients (id, name, normalized_name, is_active, created_at, updated_at) VALUES"
        + " (5, 'Landlord', 'LANDLORD', 1, \(Seed.stamp), \(Seed.stamp)),"
        + " (12, 'Landlord 123', 'LANDLORD 123', 1, \(Seed.stamp), \(Seed.stamp))"

    static func payment(_ id: Int, _ date: String, _ amount: String, to payee: Int) -> [String] {
        [Seed.transaction(id, date, amount), "UPDATE transactions SET recipient_id = \(payee) WHERE id = \(id)"]
    }

    static func emptySnapshot() throws -> StatisticsSnapshot {
        try snapshot(months: "[]")
    }

    static func snapshot(months: String, pivot: String = "{}") throws -> StatisticsSnapshot {
        func value<Value: Decodable>(_ type: Value.Type, _ json: String) throws -> Value {
            try JSONDecoder().decode(type, from: Data(json.utf8))
        }
        return StatisticsSnapshot(
            monthly: try value(InsightMonthlySummary.self, #"{"months":\#(months)}"#),
            pivot: try value(StatisticsCategoryPivot.self, #"{"categoryPivot":\#(pivot)}"#),
            recipients: try value(StatisticsRecipientInsights.self, #"{"topMerchants":[],"monthOverMonth":[]}"#),
            recipientYears: try value(StatisticsRecipientYears.self, #"{"recipientsByYear":{}}"#))
    }

    /// A saved chart of a payee that was merged into another keeps its series.
    @Test func aChartOfAMergedPayeeKeepsItsData() async throws {
        let database = try Seed.database(
            [Seed.account(1), Self.payees] + Self.payment(1, "2026-05-01", "-30", to: 5)
                + Self.payment(2, "2026-06-01", "-20", to: 12), today: "2026-06-15")
        _ = try await database.run { try RecipientsArea.merge($0, 5, [12]) }
        var chart = CustomChartDraft()
        chart.recipientIds = [12]
        let dataset = CustomChartDataset(
            configuration: chart, statistics: try Self.emptySnapshot(),
            recipients: try await Self.home(database).customRecipientPivot(currency: .eur, draft: chart), tags: nil,
            otherLabel: "Other")
        #expect(dataset.entities.map(\.id) == ["rec:5"])
        #expect(dataset.entities.first?.values == ["2026-05": 30, "2026-06": 20])
    }

    /// An excluded payee stays excluded after a merge, and Home's rows follow the same rule for
    /// merged payees and for categories below an excluded one (A10-9).
    @Test func exclusionsSurviveAMergeAndCoverSubcategories() async throws {
        let database = try Seed.database(
            [
                Seed.account(1), Self.payees, Self.category(70, "SAVINGS"), Self.category(71, "BONDS", parent: 70),
                Self.setting("dashboard_settings", #"{"excludedCategoryIds":[70],"excludedRecipientIds":[12]}"#),
                Seed.transaction(3, "2026-06-03", "-7"), Seed.transaction(4, "2026-06-04", "-500", category: 71),
            ] + Self.payment(1, "2026-06-01", "-30", to: 5) + Self.payment(2, "2026-06-02", "-20", to: 12),
            today: "2026-06-15")
        let home = Self.home(database)
        func shown() async throws -> (spending: Decimal?, recent: [Decimal]) {
            let exclusions = try await home.homeExclusions(scope: "dashboard")
            #expect(exclusions.categoryIds == [70] && exclusions.recipientIds == [12])
            return (
                try await home.homeMonthly(currency: .eur, exclusions: exclusions).months.last?.total_spending,
                try await HomeModel.recent(service: home, exclusions: exclusions).map(\.amount)
            )
        }
        var figures = try await shown()
        #expect(figures.spending == -37 && figures.recent == [-7, -30])
        _ = try await database.run { try RecipientsArea.merge($0, 5, [12]) }
        figures = try await shown()
        #expect(figures.spending == -7 && figures.recent == [-7])
    }

    // MARK: - A10-10

    /// The Flow tab, the report's categories and the monthly summary give one figure for a
    /// foreign expense: the one at the rate of its day.
    @Test func flowAndReportConvertAtTheDaysRate() async throws {
        let database = try Seed.database(
            [
                Seed.account(1), Self.category(70, "Travel"), Seed.rate("USD", "2022-05-10", "0.95"),
                Seed.rate("USD", "2026-06-15", "0.86", latest: true),
                Seed.transaction(1, "2022-05-10", "-10000", currency: "USD", category: 70),
            ], today: "2026-06-15")
        let home = Self.home(database)
        let flow = try await home.statisticsFlow(currency: .eur, year: 2022, exclusions: InsightExclusions())
        #expect(flow.nodes.first { $0.id == "__spending__" }?.value == 9500)
        #expect(flow.nodes.first { $0.id == "cat:70" }?.value == 9500)
        let monthly = try await home.statisticsMonthly(try Self.query("2026-06-15"))
        #expect(monthly.months.first?.total_spending == -9500)
        let total = try await database.run { session in
            try ReportData.categoryBreakdown(
                session, target: "EUR", startDate: "2022-01-01", endDate: "2022-12-31", excludedCategoryIds: [],
                excludedRecipientIds: [])["categories"]?.arrayValue?.first?.objectValue?["total"]?.wireNumber
        }
        #expect(total == -9500)
    }

    // MARK: - A10-11

    /// Four complete months of 2,000 and the running one: averages and counts stand on the four,
    /// in Statistics and in the report.
    @Test func averagesStandOnTheObservedMonths() async throws {
        let seed = ["02", "03", "04", "05"].enumerated().map {
            Seed.transaction($0.offset + 1, "2026-\($0.element)-05", "-2000")
        } + [Seed.transaction(8, "2026-05-06", "2500"), Seed.transaction(9, "2026-06-02", "-10")]
        let database = try Seed.database([Seed.account(1)] + seed, today: "2026-06-15")
        let summary = try await Self.home(database).statisticsMonthly(try Self.query("2026-06-15", window: .rolling24))
        #expect(summary.months.count == 24)
        let empty = try Self.emptySnapshot()
        let snapshot = StatisticsSnapshot(
            monthly: summary, pivot: empty.pivot, recipients: empty.recipients, recipientYears: empty.recipientYears)
        let typical = snapshot.typicalMonth(currentPeriod: "2026-06")
        #expect(typical.spending == 2000 && typical.income == 625)
        let extremes = try #require(snapshot.extremes(currentPeriod: "2026-06"))
        #expect(extremes.positive == 1 && extremes.count == 4)
        #expect(extremes.best.id == "2026-05" && extremes.worst.id == "2026-02")
        // The running month is all a first month has.
        #expect(ObservedMonths.of(["2026-05", "2026-06", "2026-07"], currentPeriod: "2026-06", period: { $0 },
            hasRecords: { $0 == "2026-06" }) == ["2026-06"])

        let monthly = try await database.run { session in
            try AggregationsArea.monthlySummaryData(
                session, target: "EUR", excludedCategoryIds: [], excludedRecipientIds: [], startDate: "2026-01-01",
                endDate: "2026-12-31", allTime: false).data
        }
        let now = try #require(Instant("2026-06-15T11:00:00.000Z")).date
        let chapter = ReportFinancialSections.executiveSummary(
            .object(WireObject([("monthly", .object(monthly))])),
            ReportContext(
                currency: "EUR", period: .year(2026), nowMs: epochMilliseconds(now),
                zone: try AppTimeZone()))
        let cards = chapter.blocks.flatMap { (block: NativeReportBlock) -> [NativeReportCard] in if case .cards(let cards, _) = block { cards } else { [] } }
        let average = try #require(cards.first { $0.label == .words(.reportSummaryAverageExpenses) })
        #expect(average.value.text == .money(2000, "EUR"))
    }

    // MARK: - A10-12 and A10-13

    /// The pivot's month adds up to the month's spending, uncategorised rows included.
    @Test func thePivotCountsUncategorisedTransactions() async throws {
        let database = try Seed.database(
            [
                Seed.account(1), Self.category(70, "FOOD"), Seed.transaction(1, "2026-03-05", "-2200", category: 70),
                Seed.transaction(2, "2026-03-06", "-800"),
            ], today: "2026-06-15")
        let home = Self.home(database)
        let query = try Self.query("2026-06-15")
        let pivot = try await home.statisticsCategories(query)
        let empty = try Self.emptySnapshot()
        let snapshot = StatisticsSnapshot(
            monthly: try await home.statisticsMonthly(query), pivot: pivot, recipients: empty.recipients,
            recipientYears: empty.recipientYears)
        let groups = snapshot.categoryGroups(metric: .expense)
        #expect(groups.map { $0.values["2026-03"] } == [2200, 800])
        #expect(groups.last?.categoryIds == [])
        #expect(snapshot.monthly.months.first?.total_spending == -3000)
    }

    /// A category that evens out over the periods keeps its row and its part of each total.
    @Test func aNetThatEvensOutStaysInThePivot() throws {
        func cell(_ id: Int, _ total: Int) -> String {
            #"{"categoryId":\#(id),"categoryName":"C\#(id)","categoryPathIds":[\#(id)],"categoryPathSegments":["C\#(id)"],"total":\#(total),"transactionCount":1}"#
        }
        let snapshot = try Self.snapshot(
            months: "[]",
            pivot: #"{"2026-01":[\#(cell(1, -500)),\#(cell(2, 90))],"2026-02":[\#(cell(1, 500)),\#(cell(3, 0))]}"#)
        let groups = snapshot.categoryGroups(metric: .net)
        #expect(groups.map(\.name) == ["C2", "C1"])
        #expect(["2026-01", "2026-02"].map { period in groups.reduce(0) { $0 + ($1.values[period] ?? 0) } } == [-410, 500])
    }
}

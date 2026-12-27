import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Regression tests for the dashboard screens of the Swift bug sweep (A19 and A20 findings): the
/// screens' own models over a freshly migrated database.
@MainActor
@Suite struct BugSweepDashboardsTests {
    typealias Seed = BugSweepAccountsTests
    typealias Statistics = BugSweepStatisticsTests

    static let today = "2026-06-15"
    static let strings = DictionaryStrings(
        language: .en, table: ["dashboard.other": "Other", "txPage.field.uncategorized": "Uncategorized"])

    static func now() throws -> Date { try #require(Instant("\(today)T11:00:00.000Z")).date }

    static func statistics(_ home: BackendHomeService) throws -> StatisticsModel {
        let now = try now()
        return StatisticsModel(service: home, now: { now })
    }

    /// Food in 2020, 2025 and 2026, all by payee 1.
    static var food: [String] {
        [
            Seed.account(1), Statistics.category(70, "Food"), Seed.transaction(1, "2020-03-05", "-10", category: 70),
            Seed.transaction(2, "2025-02-05", "-20", category: 70), Seed.transaction(3, "2025-11-05", "-30", category: 70),
            Seed.transaction(4, "2026-06-05", "-40", category: 70),
        ]
    }

    // MARK: - A19-1

    /// A total opens the transactions of the period it adds up, with the chosen metric.
    @Test func aPivotTotalOpensItsOwnPeriod() async throws {
        let home = Statistics.home(try Seed.database(Self.food, today: Self.today))
        let model = try Self.statistics(home)
        await model.appear(settings: .defaults, tab: .categories)
        model.categoryMetric = .expense
        model.pivotYear = 2025
        #expect(model.pivotGrandTotal == 50)
        let year = DestinationURL.Link(model.pivotDrill(categoryIds: [70], period: nil, label: "Food"))
        #expect(year.value("start_date") == "2025-01-01" && year.value("end_date") == "2025-12-31")
        let grand = DestinationURL.Link(model.pivotDrill(categoryIds: [], period: nil, label: "Total"))
        #expect(grand.value("start_date") == "2025-01-01" && grand.value("transaction_type") == "expense")
        let month = DestinationURL.Link(model.pivotDrill(categoryIds: [70], period: "2025-02", label: "Food"))
        #expect(month.value("start_date") == "2025-02-01" && month.value("end_date") == "2025-02-28")

        await model.appear(settings: .defaults, tab: .recipients, window: .rolling24)
        let payee = DestinationURL.Link(model.recipientDrill(1, label: "Payee"))
        #expect(payee.value("start_date") == "2024-07-01" && payee.value("end_date") == "2026-06-30")
    }

    // MARK: - A19-4

    /// A chosen year that the new window does not hold falls back to all years; the money flow,
    /// which reads any year, keeps offering its own.
    @Test func aYearOutsideTheWindowIsLetGo() async throws {
        let home = Statistics.home(try Seed.database(Self.food, today: Self.today))
        let model = try Self.statistics(home)
        await model.appear(settings: .defaults)
        model.pivotYear = 2020
        model.categoryYear = 2025
        model.recipientYear = 2020
        model.flowYear = 2020
        await model.appear(settings: .defaults, window: .rolling24)
        #expect(!model.offeredYears.contains(2020))
        #expect(model.pivotYear == nil && model.categoryYear == 2025 && model.recipientYear == nil)
        #expect(!model.pivotGroups.isEmpty)
        #expect(model.flowYears.contains(2020))
    }

    // MARK: - A19-2

    /// The categories of a custom chart cover the chart's own dates, whatever window and exclusions
    /// the page has, as its payees do.
    @Test func aCustomChartIgnoresThePagesWindowAndExclusions() async throws {
        let excluded = Statistics.setting("dashboard_settings", #"{"excludedCategoryIds":[70]}"#)
        let home = Statistics.home(try Seed.database(Self.food + [excluded], today: Self.today))
        var draft = CustomChartDraft()
        draft.name = "Food"
        draft.timeBucket = .yearly
        draft.categoryIds = [70]
        draft.recipientIds = [1]
        draft.dateRangeStart = "2020-01-01"
        draft.dateRangeEnd = "2025-12-31"
        let chart = try await home.saveChart(id: nil, draft: draft)
        let page = try Self.statistics(home)
        await page.appear(settings: .defaults, tab: .custom, window: .rolling24)
        let snapshot = try #require(page.filtered)
        let model = SavedChartsModel(service: home)
        await model.appear(snapshot: snapshot, currency: .eur, strings: Self.strings)
        let data = try #require(model.datasets[chart.id])
        let years: [String: Decimal] = ["2020": 10, "2025": 50]
        #expect(data.entities.map(\.id) == ["cat:70", "rec:1"])
        #expect(data.entities.allSatisfy { $0.values == years })

        // A19-11: the chart names what the picker of the page no longer offers.
        model.begin(chart: chart)
        #expect(model.seriesName("cat:70")?.uppercased() == "FOOD")
        #expect(model.seriesName("cat:71") == nil)
    }

    // MARK: - A19-5

    /// Hiding a card on Statistics, then one on Home that was read before, keeps both changes.
    @Test func aWidgetChangeSurvivesAChangeOnAnotherPage() async throws {
        let database = try Seed.database(Self.food, today: Self.today)
        let home = Statistics.home(database)
        let now = try Self.now()
        let first = HomeModel(service: home, now: { now })
        await first.appear(settings: .defaults, forecast: .init())
        let second = try Self.statistics(home)
        await second.appear(settings: .defaults)
        await second.setWidget("rhythm", visible: false)
        await first.setWidget("hero", visible: false)
        #expect(first.widgetError == nil)
        let stored = InsightWidgetVisibility(try await home.homeWidgetSetting().value)
        #expect(stored.pages["statistics"]?["rhythm"] == .bool(false))
        #expect(stored.pages["dashboard"]?["hero"] == .bool(false))
        #expect(!first.isVisible("hero"))
    }

    // MARK: - A19-7

    /// Two categories with one leaf name, and one that is called "Other", are told apart.
    @Test func slicesOfTheDonutHaveDifferentNames() async throws {
        func leaf(_ id: Int, _ general: String, _ detail: String) -> String {
            "INSERT INTO categories (id, general, detail, name, path_name, legacy_compatible, created_at, updated_at) VALUES"
                + " (\(id), '\(general)', '\(detail)', '\(general):\(detail)', '\(general):\(detail)', 1, \(Seed.stamp), \(Seed.stamp))"
        }
        let seed = [
            Seed.account(1), leaf(970, "HOUSING", "INSURANCE"), leaf(980, "CAR", "INSURANCE"), leaf(990, "FOOD", "OTHER"),
            leaf(1000, "FOOD", "GROCERIES"),
        ]
            + (0..<4).map { Seed.transaction($0 + 1, "2026-06-0\($0 + 1)", "-10", category: 970 + 10 * $0) }
        let home = Statistics.home(try Seed.database(seed, today: Self.today))
        let now = try Self.now()
        let model = HomeModel(service: home, now: { now })
        await model.appear(settings: .defaults, forecast: .init())
        let slices = model.categorySlices(strings: Self.strings)
        #expect(
            slices.map(\.name) == ["Housing › Insurance", "Car › Insurance", "Food › Other", "Groceries"])
        #expect(slices.map(\.root) == ["HOUSING", "CAR", "FOOD", "FOOD"])
    }

    // MARK: - A19-3

    /// The strip shows a weekly payment on both of its days and leaves a paid one out of the count,
    /// as the total beside it does.
    @Test func theWeekStripCountsWhatItsTotalCounts() async throws {
        typealias Planned = BugSweepPlannedTests
        let database = try Seed.database(
            [
                Seed.account(1), Planned.plan(1, date: Self.today, amount: "-50", pattern: "weekly"),
                Planned.plan(2, date: "2026-06-16", amount: "-200", more: [("is_executed", "1")]),
            ], today: Self.today)
        let service = BackendPlannedService(database: database, caches: BackendResponseCaches())
        let payments = try await service.plannedPayments(includePaused: false)
            .map { PlannedPayment($0, defaultCurrency: .eur) }
        let calculation = try #require(try await service.plannedCalculation(currency: .eur))
        let strip = PlannedStrip(
            payments: payments, due: calculation.window, today: try Self.now(), calendar: PlannedDates.local)
        #expect(calculation.totals.nextDaysTotal.net == -100)
        #expect(strip.dueCount == 2)
        #expect(strip.buckets.map(\.items.count) == [1, 1, 0, 0, 0, 0, 0, 1])
        #expect(strip.buckets.map(\.dueCount) == [1, 0, 0, 0, 0, 0, 0, 1])
    }

    // MARK: - A20-6

    /// Emptying the price of a hand-priced holding takes the stored price away.
    @Test func aManualPriceCanBeRemoved() async throws {
        typealias Portfolio = BugSweepPortfolioTests
        let database = try Portfolio.Seed.database([Portfolio.Seed.investment(1, price: "10")])
        let service = BackendPortfolioService(
            dependencies: InProcessBackend.AppDependencies(
                database: database, fetcher: ParityTests.StubFetcher(stubs: [:])))
        let investment = try #require(try await service.portfolioInvestments(limit: 10, offset: 0).items.first)
        #expect(investment.currentPrice == 10)
        var draft = PortfolioInvestmentDraft(investment: investment, settings: .init(numberFormat: .us))
        draft.symbol = "HLD"
        draft.currentPrice = ""
        let saved = try await service.portfolioUpdateInvestment(
            id: investment.id, payload: try draft.payload(format: .us))
        #expect(saved.currentPrice == nil)
    }
}

extension DestinationURL.Link {
    /// One query value of the link, as the app writes it.
    fileprivate func value(_ name: String) -> String? {
        URLComponents(string: DestinationURL.encode(self))?.queryItems?.first { $0.name == name }?.value
    }
}

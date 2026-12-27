import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Bug sweep of December 2026, planned payments, loans and the forecast (A05), each against a
/// freshly migrated database on a fixed day.
@Suite struct BugSweepPlannedTests {
    typealias R4 = AstraReport4BackendTests

    /// A migrated database with the seed, standing on `today`, and the live routes over it.
    struct Live {
        let database: BackendDatabase
        let transport: RoutingAPITransport

        init(today: String, _ seed: [String]) throws {
            let file = try ParityTests.migratedDatabase(seed: [R4.recipients, R4.account(1)] + seed)
            let now = Int64(PriceHistory.noon(today))
            database = BackendDatabase(
                path: file.path, time: ParityTests.recorderTime, wall: { SQLTimestamps.Instant(ms: now) })
            transport = RoutingAPITransport(
                backend: .live(
                    .init(database: database, fetcher: ParityTests.StubFetcher(stubs: [:]))))
        }

        /// The status and the envelope's `data` of one request.
        @discardableResult
        func send(_ method: HTTPMethod, _ path: String, _ body: String? = nil) async throws -> (Int, WireValue?) {
            let url = try #require(URL(string: "http://127.0.0.1:3001" + path))
            let response = try await transport.send(
                APIRequest(
                    method: method, url: url, headers: body == nil ? [:] : ["Content-Type": "application/json"],
                    body: body.map { Data($0.utf8) }))
            return (response.status, WireValue.parse(response.body)?.objectValue?["data"])
        }

        func text(_ sql: String) async throws -> String? {
            try await database.run { session in try session.row(sql)?.optionalText("v") }
        }

        /// `planned_date|amount|is_executed` of one plan.
        func plan(_ id: Int) async throws -> String? {
            try await text(
                "SELECT planned_date || '|' || amount || '|' || is_executed AS v FROM planned_transactions WHERE id = \(id)")
        }

        func execute(_ plan: Int, transaction: Int, on date: String) async throws -> Int {
            try await send(
                .post, "/api/planned-transactions/\(plan)/execute",
                #"{"executed_transaction_id":\#(transaction),"execution_date":"\#(date)"}"#
            ).0
        }

        func tool(_ name: String, _ args: WireObject = WireObject()) async throws -> WireObject? {
            let tool = try #require(AiToolsPlanned.tools.first { $0.name == name })
            return try await tool.run(args, AiChatTools.Context(database: database)).objectValue
        }
    }

    /// One plan on account 1; `more` adds columns.
    static func plan(
        _ id: Int, date: String, amount: String, currency: String = "EUR", pattern: String? = nil,
        more: [(String, String)] = []
    ) -> String {
        var columns: [(String, String)] = [
            ("id", "\(id)"), ("planned_date", "'\(date)'"), ("amount", "vision_numeric('\(amount)', 18, 4)"),
            ("currency", "'\(currency)'"), ("memo", "'PLAN \(id)'"), ("account_id", "1"),
            ("is_recurring", pattern == nil ? "0" : "1"), ("recurrence_pattern", pattern.map { "'\($0)'" } ?? "NULL"),
            ("is_active", "1"), ("created_at", R4.stamp), ("updated_at", R4.stamp),
        ]
        columns += more
        return "INSERT INTO planned_transactions (\(columns.map { $0.0 }.joined(separator: ", "))) VALUES"
            + " (\(columns.map { $0.1 }.joined(separator: ", ")))"
    }

    static func rate(_ code: String, _ rate: String) -> String {
        "INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, fetched_at, updated_at)"
            + " VALUES ('\(code)', vision_numeric('\(rate)', 20, 10), '2020-01-01', 1, \(R4.stamp), \(R4.stamp))"
    }

    /// An interest-only loan of 50,000 at 4 %: 166.67 a month, then the whole principal.
    static func interestOnlyLoan(term: Int, start: String) -> String {
        #"{"is_loan":true,"loan_type":"interest_only","loan_principal":50000,"loan_annual_interest_rate":4,"#
            + #""loan_term_months":\#(term),"loan_start_date":"\#(start)","loan_payment_day":15,"account_id":1}"#
    }

    // MARK: - The forecast overlay (A05-2, A05-10)

    /// The month-end or window-end figure of the simple average, and the planned dates.
    private static func forecast(_ payload: WireObject) throws -> (end: Double, planned: [String: Double]) {
        let method = try #require(
            payload["methods"]?.arrayValue?.first { $0.objectValue?["id"]?.stringValue == "simple_avg" }?.objectValue)
        let end = try #require(method["cumulative"]?.arrayValue?.last?.objectValue?["value"]).wireNumber
        let planned = (payload["planned"]?.arrayValue ?? []).compactMap(\.objectValue)
        return (
            end,
            Dictionary(
                planned.map { ($0["date"]?.stringValue ?? "", $0["net"]?.wireNumber ?? .nan) },
                uniquingKeysWith: { $0 + $1 })
        )
    }

    private static func rolling(_ live: Live, planned: Bool, excluding: [Int] = []) async throws
        -> (end: Double, planned: [String: Double])
    {
        try await live.database.run { session in
            var options = CashflowForecast.RollingOptions()
            options.includePlanned = planned
            options.excludedCategoryIds = excluding
            return try forecast(CashflowForecast.computeRolling(session, options: options).payload)
        }
    }

    private static func month(_ live: Live, planned: Bool) async throws -> (end: Double, planned: [String: Double]) {
        try await live.database.run { session in
            var options = CashflowForecast.MonthOptions()
            options.includePlanned = planned
            options.includeBacktest = false
            options.mcPaths = 20
            return try forecast(CashflowForecast.computeMonth(session, options: options).payload)
        }
    }

    /// A05-2: rent due three times in the next 90 days lowers the forecast three times.
    @Test func theRollingForecastCountsEveryDateOfARepeatingPlan() async throws {
        let live = try Live(today: "2026-12-22", [
            R4.transaction(id: 1, date: "2026-12-01", amount: "-10"),
            Self.plan(1, date: "2026-12-27", amount: "-1000", pattern: "monthly"),
        ])
        let (with, without) = (try await Self.rolling(live, planned: true), try await Self.rolling(live, planned: false))
        #expect(with.planned == ["2026-12-27": -1000, "2027-01-27": -1000, "2027-02-27": -1000])
        #expect(abs(with.end - without.end + 3000) < 0.001)
    }

    /// A05-2 and A05-4: the month view counts both weekly dates left in the month, and a loan
    /// brings each installment's own payment.
    @Test func theMonthForecastCountsEveryDateAndEachInstallment() async throws {
        let live = try Live(today: "2026-12-22", [
            R4.transaction(id: 1, date: "2026-12-01", amount: "-10"),
            Self.plan(1, date: "2026-12-23", amount: "-50", pattern: "weekly"),
        ])
        let (with, without) = (try await Self.month(live, planned: true), try await Self.month(live, planned: false))
        #expect(with.planned == ["2026-12-23": -50, "2026-12-30": -50])
        #expect(abs(with.end - without.end + 100) < 0.001)

        let loan = try Live(today: "2026-12-22", [])
        try await loan.send(.post, "/api/planned-transactions", Self.interestOnlyLoan(term: 3, start: "2027-01-15"))
        #expect(
            try await Self.rolling(loan, planned: true).planned
                == ["2027-01-15": -166.67, "2027-02-15": -166.67, "2027-03-15": -50166.67])
    }

    /// A05-10: a plan in an excluded category stays out, its own or its payee's default one.
    @Test func theForecastLeavesOutPlansOfExcludedCategories() async throws {
        let live = try Live(today: "2026-12-22", [
            "INSERT INTO categories (id, general, detail, name, created_at, updated_at) VALUES"
                + " (5, 'MONEY', 'INVESTMENTS', 'INVESTMENTS', \(R4.stamp), \(R4.stamp))",
            "UPDATE recipients SET default_category_id = 5 WHERE id = 1",
            Self.plan(1, date: "2026-12-27", amount: "-500", pattern: "monthly", more: [("category_id", "5")]),
            Self.plan(2, date: "2026-12-28", amount: "-40", more: [("recipient_id", "1")]),
            Self.plan(3, date: "2026-12-29", amount: "-7", more: [("recipient_id", "2")]),
        ])
        #expect(try await Self.rolling(live, planned: true, excluding: [5]).planned == ["2026-12-29": -7])
        #expect(try await Self.rolling(live, planned: true).planned.count == 5)
    }

    // MARK: - The stored forecast (A05-3)

    private static func stored(_ live: Live) async throws -> (source: String, planned: Int, unconverted: Double) {
        try await live.database.run { session in
            var options = CashflowForecast.RollingOptions()
            options.includePlanned = true
            let (payload, source, _) = try CashflowForecast.computeRolling(session, options: options)
            return (source, payload["planned"]?.arrayValue?.count ?? 0, payload["unconverted_count"]?.wireNumber ?? .nan)
        }
    }

    /// A05-3: a new plan or a new exchange rate shows at once; unchanged inputs still answer from
    /// the store, which keeps one row.
    @Test func theStoredForecastAnswersOnlyForTheSameInputs() async throws {
        let live = try Live(today: "2026-12-22", [R4.transaction(id: 1, date: "2026-12-01", amount: "-10")])
        #expect(try await Self.stored(live) == ("live", 0, 0))
        #expect(try await Self.stored(live) == ("cache", 0, 0))
        try await live.send(
            .post, "/api/planned-transactions",
            #"{"planned_date":"2026-12-28","amount":-2000,"currency":"CZK","account_id":1}"#)
        #expect(try await Self.stored(live) == ("live", 0, 1))
        try await live.database.run { session in _ = try session.write(Self.rate("CZK", "0.04")) }
        #expect(try await Self.stored(live) == ("live", 1, 0))
        #expect(try await Self.stored(live) == ("cache", 1, 0))
        #expect(try await live.text("SELECT CAST(count(*) AS text) AS v FROM cashflow_forecast_mc_rolling") == "1")
    }

    /// A05-3 for the month forecast the insights read: a new transaction is in the next answer.
    @Test func theStoredMonthForecastFollowsTheLedger() async throws {
        let live = try Live(today: "2026-12-22", [R4.transaction(id: 1, date: "2026-12-01", amount: "-10")])
        func actual() async throws -> [Double?] {
            try await live.database.run { session in
                let (first, source, _) = try CashflowForecast.computeMonth(session, options: .init())
                let (again, sourceAgain, _) = try CashflowForecast.computeMonth(session, options: .init())
                #expect(source == "live" && sourceAgain == "cache")
                return [first, again].map { $0["actual"]?.arrayValue?[21].objectValue?["cumulative"]?.wireNumber }
            }
        }
        #expect(try await actual() == [-10, -10])
        try await live.database.run { session in
            _ = try session.write(R4.transaction(id: 2, date: "2026-12-20", amount: "-90"))
        }
        #expect(try await actual() == [-100, -100])
    }

    // MARK: - The forecast methods (A05-12, A05-15, A05-16)

    private static func method(_ id: String, of payload: WireObject) throws -> WireObject {  // lint:allow raw-id the forecast method's id text, not a database id
        try #require(payload["methods"]?.arrayValue?.first { $0.objectValue?["id"]?.stringValue == id }?.objectValue)
    }

    /// Six months of a salary on the 25th, rent on the 1st and small daily spending.
    private static func salaryLedger() -> [String] {
        var rows: [String] = []
        for month in 6...11 {
            for day in 1...28 {
                let amount = day == 1 ? "-1000" : day == 25 ? "3000" : "-\(10 + (day * month) % 25)"
                let date = "2026-\(month < 10 ? "0" : "")\(month)-\(day < 10 ? "0" : "")\(day)"
                rows.append(R4.transaction(id: rows.count + 1, date: date, amount: amount))
            }
        }
        return rows
    }

    /// A05-12: the line of a Monte Carlo method ends inside its own 25-75 band.
    @Test func aMonteCarloLineStaysInsideItsBand() async throws {
        let live = try Live(today: "2026-12-02", Self.salaryLedger() + [R4.transaction(id: 900, date: "2026-12-01", amount: "-1000")])
        let payload = try await live.database.run { session in
            var options = CashflowForecast.MonthOptions()
            options.includeBacktest = false
            options.mcPaths = 500
            options.mcPercentiles = [25, 75]
            return try CashflowForecast.computeMonth(session, options: options).payload
        }
        for id in ["monte_carlo_parametric", "monte_carlo_block_bootstrap"] {
            let method = try Self.method(id, of: payload)
            func last(_ points: WireValue?) -> Double {
                points?.arrayValue?.last?.objectValue?["value"]?.wireNumber ?? .nan
            }
            let bands = method["cumulative_bands"]?.objectValue
            #expect(last(bands?["p25"]) < last(method["cumulative"]))
            #expect(last(method["cumulative"]) < last(bands?["p75"]))
            #expect(method["cumulative"]?.arrayValue?.count == 31)
            #expect(method["cumulative"]?.arrayValue?.first?.objectValue?["value"]?.wireNumber == -1000)
        }
    }

    /// A05-15: a filtered forecast leaves the stored accuracy alone, so the ensemble of the whole
    /// ledger does not move without new data.
    @Test func aFilteredForecastDoesNotMoveTheEnsemble() async throws {
        let live = try Live(today: "2026-12-02", Self.salaryLedger() + [
            "INSERT INTO categories (id, general, detail, name, created_at, updated_at) VALUES"
                + " (5, 'MONEY', 'SALARY', 'SALARY', \(R4.stamp), \(R4.stamp))",
            "UPDATE transactions SET category_id = 5 WHERE amount LIKE '3000%'",
        ])
        func ensemble(excluding: [Int]) async throws -> WireValue? {
            try await live.database.run { session in
                var options = CashflowForecast.MonthOptions()
                options.mcPaths = 20
                options.excludedCategoryIds = excluding
                return try Self.method("ensemble_imse", of: CashflowForecast.computeMonth(session, options: options).payload)["daily"]
            }
        }
        let rows = "SELECT CAST(count(*) AS text) AS v FROM cashflow_forecast_accuracy"
        _ = try await ensemble(excluding: [5])
        #expect(try await live.text(rows) == "0")
        _ = try await ensemble(excluding: [])
        let before = try await ensemble(excluding: [])
        #expect(try await live.text(rows) != "0")
        let filtered = try await ensemble(excluding: [5])
        #expect(filtered != before)
        #expect(try await ensemble(excluding: []) == before)
    }

    /// A05-16: money spent every Friday is forecast on Fridays, also when the ledger ends some
    /// days before the month does.
    @Test func holtWintersKeepsTheWeekdayBeforeTheFirstImportOfAMonth() async throws {
        let fridays = (0..<20).map { week in
            R4.transaction(
                id: week + 1, date: (try? CalendarDays.adding(-7 * week, to: "2026-11-27")) ?? "", amount: "-100")
        }
        let live = try Live(today: "2026-12-05", fridays.dropFirst() + [R4.transaction(id: 99, date: "2026-11-26", amount: "-1")])
        let daily = try await live.database.run { session in
            var options = CashflowForecast.MonthOptions()
            options.includeBacktest = false
            options.mcPaths = 20
            let payload = try CashflowForecast.computeMonth(session, options: options).payload
            return (try Self.method("holt_winters", of: payload)["daily"]?.arrayValue ?? []).compactMap(\.objectValue)
        }
        let week = daily.prefix(7).map { ($0["date"]?.stringValue ?? "", $0["value"]?.wireNumber ?? .nan) }
        #expect(week.min { $0.1 < $1.1 }?.0 == "2026-12-04")
    }

    // MARK: - A loan's own dates and amounts (A05-4)

    /// The final repayment is in next month's outlook, the month's rest and the cash estimate.
    @Test func theFinalRepaymentIsInEveryProjection() async throws {
        let live = try Live(today: "2026-02-10", [
            R4.transaction(id: 1, date: "2026-01-15", amount: "-166.67"),
            R4.transaction(id: 2, date: "2026-01-02", amount: "60166.67"),
        ])
        let created = try await live.send(
            .post, "/api/planned-transactions", Self.interestOnlyLoan(term: 3, start: "2026-01-15"))
        let plan = try R4.createdId(created.1)
        #expect(try await live.execute(plan, transaction: 1, on: "2026-01-15") == 200)
        #expect(try await live.plan(plan) == "2026-02-15|-166.6700|0")

        let outlook = try await live.database.run { session in try ReportData.plannedNextMonth(session, target: "EUR") }
        #expect(outlook["summary"]?.objectValue?["total_expenses"] == .number(-50166.67))
        let march = outlook["daily_data"]?.arrayValue?.first?.objectValue
        #expect(march?["date"] == .string("2026-03-15"))
        #expect(march?["transactions"]?.arrayValue?.first?.objectValue?["amount"] == .number(-50166.67))

        let (status, cash) = try await live.send(.post, "/api/cross-workspace/commitment-aware-cash", "{}")
        #expect(status == 200)
        #expect(cash?.objectValue?["occurrenceCount"]?.wireNumber == 2)
        // 60,000 in the account, less 166.67 and 50,166.67.
        #expect(cash?.objectValue?["minimumProjectedBalance"]?.wireNumber == 9666.66)
        #expect(cash?.objectValue?["minimumDate"] == .string("2026-03-15"))
    }

    /// Falling fixed-principal payments: 112, 111 and 110, on 31 January, 28 February, 31 March.
    @Test func laterInstallmentsHaveTheirOwnAmounts() async throws {
        let live = try Live(today: "2026-01-20", [])
        try await live.send(.post, "/api/planned-transactions", R4.loanBody(term: 12))
        let window = try await live.database.run { session in
            try PlannedArea.commitments(session, horizonEnd: "2026-03-31")
                .flatMap { try PlannedArea.occurrencesBetween($0, "2026-01-20", "2026-03-31") }
        }
        #expect(window.map(\.date) == ["2026-01-31", "2026-02-28", "2026-03-31"])
        #expect(try window.map { try PrecisionDecimal.from($0.amount).toNumber } == [-112, -111, -110])
    }

    /// A due date moved off a weekend stays the same installment: it is asked once, before and
    /// after it is paid.
    @Test func aMovedDueDateStaysTheSameInstallment() async throws {
        let live = try Live(today: "2026-02-10", [
            R4.transaction(id: 1, date: "2026-01-15", amount: "-166.67"),
            R4.transaction(id: 2, date: "2026-02-13", amount: "-166.67"),
        ])
        let plan = try R4.createdId(
            try await live.send(.post, "/api/planned-transactions", Self.interestOnlyLoan(term: 3, start: "2026-01-15")).1)
        #expect(try await live.execute(plan, transaction: 1, on: "2026-01-15") == 200)
        for (moved, first) in [("2026-02-13", "2026-02-13"), ("2026-02-20", "2026-02-20")] {
            try await live.send(.patch, "/api/planned-transactions/\(plan)", #"{"planned_date":"\#(moved)"}"#)
            let dates = try await live.database.run { session in
                try PlannedArea.commitments(session, horizonEnd: "2026-12-31")
                    .flatMap { try PlannedArea.occurrencesBetween($0, "2026-02-01", "2026-12-31").map(\.date) }
            }
            #expect(dates == [first, "2026-03-15"])
        }
        try await live.send(.patch, "/api/planned-transactions/\(plan)", #"{"planned_date":"2026-02-13"}"#)
        #expect(try await live.execute(plan, transaction: 2, on: "2026-02-13") == 200)
        #expect(try await live.plan(plan) == "2026-03-15|-50166.6700|0")
    }

    /// A05-17: a date moved onto a later installment brings that installment's payment along; a
    /// few days' delay of the same installment does not touch the amount.
    @Test func aDateOnAnotherInstallmentBringsItsPayment() async throws {
        let live = try Live(today: "2026-01-10", [])
        let id = try R4.createdId(
            try await live.send(.post, "/api/planned-transactions", Self.interestOnlyLoan(term: 3, start: "2026-01-15")).1)
        let path = "/api/planned-transactions/\(id)"
        try await live.send(.patch, path, #"{"planned_date":"2026-01-20","amount":-166.67}"#)
        #expect(try await live.plan(id) == "2026-01-20|-166.6700|0")
        try await live.send(.patch, path, #"{"planned_date":"2026-03-15","amount":-166.67}"#)
        #expect(try await live.plan(id) == "2026-03-15|-50166.6700|0")
        try await live.send(.patch, path, #"{"planned_date":"2026-02-15"}"#)
        #expect(try await live.plan(id) == "2026-02-15|-166.6700|0")
    }

    // MARK: - Editing a finished plan (A05-5)

    /// The transactions the plans below are paid with.
    private static let payments = (1...6).map {
        R4.transaction(id: $0, date: "2026-0\($0)-10", amount: "-40")
    }

    private static func patch(_ live: Live, _ body: String, plan: Int = 1) async throws -> String? {
        #expect(try await live.send(.patch, "/api/planned-transactions/\(plan)", body).0 == 200)
        return try await live.plan(plan)
    }

    /// More occurrences make a finished plan due on its next date, on its own day of the month,
    /// and it can be paid again. An edit of anything else leaves it paid.
    @Test func moreOccurrencesMakeAFinishedPlanDueAgain() async throws {
        let live = try Live(today: "2026-03-01", Self.payments + [
            Self.plan(1, date: "2026-01-31", amount: "-40", pattern: "monthly", more: [("max_occurrences", "2")]),
        ])
        #expect(try await live.execute(1, transaction: 1, on: "2026-01-10") == 200)
        #expect(try await live.execute(1, transaction: 2, on: "2026-02-10") == 200)
        #expect(try await live.plan(1) == "2026-02-28|-40.0000|1")
        #expect(
            try await Self.patch(live, #"{"memo":"GYM","planned_date":"2026-02-28","max_occurrences":2}"#)
                == "2026-02-28|-40.0000|1")
        #expect(try await Self.patch(live, #"{"planned_date":"2026-02-28","max_occurrences":3}"#) == "2026-03-31|-40.0000|0")
        #expect(try await live.execute(1, transaction: 3, on: "2026-03-10") == 200)
        #expect(try await live.plan(1) == "2026-03-31|-40.0000|1")
    }

    /// Fewer occurrences than already paid finish the plan instead of leaving a date nobody can
    /// pay; undoing the edit brings the same date back.
    @Test func fewerOccurrencesThanPaidFinishThePlan() async throws {
        let live = try Live(today: "2026-03-01", Self.payments + [
            Self.plan(1, date: "2026-01-31", amount: "-40", pattern: "monthly"),
        ])
        #expect(try await live.execute(1, transaction: 1, on: "2026-01-10") == 200)
        #expect(try await live.execute(1, transaction: 2, on: "2026-02-10") == 200)
        #expect(try await Self.patch(live, #"{"max_occurrences":1}"#) == "2026-02-28|-40.0000|1")
        #expect(try await Self.patch(live, #"{"max_occurrences":null}"#) == "2026-03-31|-40.0000|0")
        #expect(try await Self.patch(live, #"{"recurrence_end_date":"2026-03-30"}"#) == "2026-02-28|-40.0000|1")
        #expect(try await Self.patch(live, #"{"recurrence_end_date":"2026-12-31"}"#) == "2026-03-31|-40.0000|0")
    }

    /// A one-time payment moved to a later date after it was paid is due again; a correction to
    /// an earlier date is not.
    @Test func aPaidOneTimePaymentMovedLaterIsDueAgain() async throws {
        let live = try Live(today: "2026-03-01", Self.payments + [Self.plan(1, date: "2026-01-12", amount: "-40")])
        #expect(try await live.execute(1, transaction: 1, on: "2026-01-10") == 200)
        #expect(try await Self.patch(live, #"{"planned_date":"2026-01-10"}"#) == "2026-01-10|-40.0000|1")
        #expect(try await Self.patch(live, #"{"planned_date":"2027-01-12"}"#) == "2027-01-12|-40.0000|0")
        #expect(try await live.execute(1, transaction: 2, on: "2026-02-10") == 200)
    }

    /// A longer term gives a paid loan its next installment, with that installment's payment.
    @Test func aLongerTermMakesAPaidLoanDueAgain() async throws {
        let live = try Live(today: "2026-02-20", Self.payments)
        let id = try R4.createdId(
            try await live.send(.post, "/api/planned-transactions", Self.interestOnlyLoan(term: 2, start: "2026-01-15")).1)
        #expect(try await live.execute(id, transaction: 1, on: "2026-01-15") == 200)
        #expect(try await live.execute(id, transaction: 2, on: "2026-02-15") == 200)
        #expect(try await live.plan(id) == "2026-02-15|-50166.6700|1")
        #expect(
            try await Self.patch(live, #"{"planned_date":"2026-02-15","loan_term_months":3}"#, plan: id)
                == "2026-03-15|-50166.6700|0")
        #expect(try await live.execute(id, transaction: 3, on: "2026-03-15") == 200)
        #expect(try await live.plan(id) == "2026-03-15|-50166.6700|1")
    }

    // MARK: - A plan that becomes a loan (A05-6)

    /// The loan asks for its whole term: the plan's old limit is gone, and the payments made
    /// before it was a loan are no installments.
    @Test func aPlanThatBecomesALoanAsksForItsWholeTerm() async throws {
        let live = try Live(today: "2026-02-01", Self.payments + [
            Self.plan(
                1, date: "2026-01-15", amount: "-40", pattern: "monthly",
                more: [("max_occurrences", "2"), ("recurrence_end_date", "'2026-03-31'")]),
        ])
        #expect(try await live.execute(1, transaction: 1, on: "2026-01-10") == 200)
        #expect(
            try await Self.patch(live, Self.interestOnlyLoan(term: 3, start: "2026-02-15")) == "2026-02-15|-166.6700|0")
        let (_, answer) = try await live.send(.get, "/api/planned-transactions")
        let row = answer?.objectValue?["items"]?.arrayValue?.first ?? answer?.arrayValue?.first
        let schedule = row?.objectValue?["loan_schedule"]?.arrayValue ?? []
        #expect(schedule.map { $0.objectValue?["installment_number"]?.wireNumber } == [1, 2, 3])
        // Another rate keeps the place in the table.
        #expect(try await Self.patch(live, #"{"loan_annual_interest_rate":4}"#) == "2026-02-15|-166.6700|0")
        var steps: [String?] = []
        for (transaction, day) in [(2, "2026-02-15"), (3, "2026-03-15"), (4, "2026-04-15")] {
            #expect(try await live.execute(1, transaction: transaction, on: day) == 200)
            steps.append(try await live.plan(1))
        }
        #expect(steps == ["2026-03-15|-166.6700|0", "2026-04-15|-50166.6700|0", "2026-04-15|-50166.6700|1"])
    }

    // MARK: - Limits (A05-14)

    /// The app's own writer refuses a zero amount and an interval past the calendar, and a plan
    /// stored with such an interval does not take the totals down.
    @Test func theAppRefusesAZeroAmountAndAnEndlessInterval() async throws {
        let live = try Live(today: "2026-02-01", [
            Self.plan(1, date: "2026-02-10", amount: "-40"),
            Self.plan(2, date: "2026-02-11", amount: "-2", pattern: "every 9223372036854774784 days"),
        ])
        let service = BackendPlannedService(database: live.database, caches: BackendResponseCaches())
        let day = try #require(CalendarDay("2026-02-12"))
        func create(_ amount: Decimal, _ pattern: String?) -> OpenAPI.PlannedTransactionCreate {
            OpenAPI.PlannedTransactionCreate(
                plannedDate: day, accountId: 1, memo: "NEW", amount: amount, currency: .eur,
                isRecurring: pattern != nil, recurrencePattern: pattern)
        }
        await #expect(throws: (any Error).self) { try await service.createPlannedPayment(create(0, nil)) }
        await #expect(throws: (any Error).self) {
            try await service.createPlannedPayment(create(-5, "every 100000000 days"))
        }
        var patch = PlannedPaymentPatch()
        patch.amount = 0
        await #expect(throws: (any Error).self) { try await service.updatePlannedPayment(id: 1, patch: patch) }
        #expect(try await live.text("SELECT CAST(count(*) AS text) AS v FROM planned_transactions") == "2")
        _ = try await service.createPlannedPayment(create(-5, "every 3650 days"))
        let totals = try await service.plannedTotals(currency: .eur)
        #expect(totals?.restOfMonth.outgoing == -47)
    }

    // MARK: - The assistant's tools (A05-11)

    /// Koruna convert to euros, an ended plan is gone, an overdue plan keeps its later dates, and
    /// a currency without a rate is named instead of added.
    @Test func theAssistantCountsPlansAsThePlannedPageDoes() async throws {
        let live = try Live(today: "2026-12-22", [
            Self.rate("CZK", "0.04"),
            R4.transaction(id: 1, date: "2026-12-01", amount: "1000"),
            Self.plan(1, date: "2026-12-28", amount: "-10000", currency: "CZK"),
            Self.plan(2, date: "2025-01-05", amount: "-15", pattern: "monthly", more: [("recurrence_end_date", "'2025-06-30'")]),
            Self.plan(3, date: "2026-12-10", amount: "-100", pattern: "monthly"),
            Self.plan(4, date: "2026-12-24", amount: "-30.4375", pattern: "every 10 days"),
            Self.plan(5, date: "2026-12-26", amount: "-9", currency: "XYZ", pattern: "monthly"),
            Self.plan(6, date: "2026-12-05", amount: "-45", pattern: "monthly", more: [("max_occurrences", "1"), ("is_executed", "1")]),
        ])
        let balance = try #require(try await live.tool("getProjectedBalance"))
        let balanceMeta = balance["meta"]?.objectValue
        // 400 for the koruna plan, 100 on 10 January, 30.4375 on 24 December, 3 and 13 January.
        #expect(balanceMeta?["currentBalance"]?.wireNumber == 1000)
        #expect(balanceMeta?["plannedNetChange"]?.wireNumber == -591.31)
        #expect(balanceMeta?["projectedBalance"]?.wireNumber == 408.69)
        #expect(balanceMeta?["unconvertedCount"]?.wireNumber == 1)
        #expect(balanceMeta?["unconvertedCurrencies"] == .array([.string("XYZ")]))

        let upcoming = try #require(try await live.tool("getUpcomingPlanned"))
        let rows = (upcoming["data"]?.arrayValue ?? []).compactMap(\.objectValue)
        #expect(rows.compactMap { $0["id"].map { Int($0.wireNumber) } } == [4, 5, 1, 4, 3, 4])
        let koruna = rows.first { $0["id"]?.wireNumber == 1 }
        #expect(koruna?["amount"]?.wireNumber == -400)
        #expect(koruna?["originalAmount"]?.wireNumber == -10000)
        #expect(koruna?["originalCurrency"] == .string("CZK"))
        #expect(rows.first { $0["id"]?.wireNumber == 5 }?["amount"] == .null)

        let subscriptions = try #require(try await live.tool("getSubscriptionTotal"))
        let totals = try await live.send(.get, "/api/planned-transactions/totals").1?.objectValue
        let monthly = totals?["monthly_equivalent"]?.objectValue?["total"]?.wireNumber
        #expect(subscriptions["meta"]?.objectValue?["total"]?.wireNumber == monthly.map { -$0 })
        // 100 a month, and 30.4375 every 10 days is 92.64 a month.
        #expect(monthly == -192.64)
    }
}

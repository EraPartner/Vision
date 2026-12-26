import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The ledger rules that must hold on every screen, over one realistic database of three years: the
/// answers of the services against a simple count over the raw rows.
@Suite struct BugSweepInvariantsLedgerTests {
    typealias Seed = BugSweepAccountsTests

    // MARK: - The seed

    /// SplitMix64: the same rows and steps on every run.
    struct Generator: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var value = state
            value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
            value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
            return value ^ (value >> 31)
        }
    }

    static let today = "2026-06-15"

    static func insert(_ table: String, _ columns: [(String, String)]) -> String {
        "INSERT INTO \(table) (\(columns.map { $0.0 }.joined(separator: ", "))) VALUES"
            + " (\(columns.map { $0.1 }.joined(separator: ", ")))"
    }

    static func transaction(
        _ id: Int, _ date: String, _ amount: String, account: Int, currency: String = "EUR", payee: Int = 1,
        category: Int? = nil, balance: String? = nil, active: Bool = true, more: [(String, String)] = []
    ) -> String {
        insert(
            "transactions",
            [
                ("id", "\(id)"), ("date", "'\(date)'"), ("amount", "vision_numeric('\(amount)', 18, 4)"),
                ("currency", "'\(currency)'"), ("recipient_id", "\(payee)"), ("account_id", "\(account)"),
                ("category_id", category.map(String.init) ?? "NULL"), ("is_active", active ? "1" : "0"),
                ("balance", balance.map { "vision_numeric('\($0)', 18, 4)" } ?? "NULL"),
                ("memo", "'Row \(id)'"), ("created_at", Seed.stamp), ("updated_at", Seed.stamp),
            ] + more)
    }

    static func payee(_ id: Int, _ name: String, category: Int? = nil, primary: Int? = nil) -> String {
        insert(
            "recipients",
            [
                ("id", "\(id)"), ("name", "'\(name)'"), ("normalized_name", "'\(name.lowercased())'"),
                ("default_category_id", category.map(String.init) ?? "NULL"),
                ("primary_recipient_id", primary.map(String.init) ?? "NULL"), ("created_at", Seed.stamp),
                ("updated_at", Seed.stamp),
            ])
    }

    static func plan(
        _ id: Int, _ date: String, _ amount: String, currency: String = "EUR", pattern: String? = nil,
        more: [(String, String)] = []
    ) -> String {
        insert(
            "planned_transactions",
            [
                ("id", "\(id)"), ("planned_date", "'\(date)'"), ("amount", "vision_numeric('\(amount)', 18, 4)"),
                ("currency", "'\(currency)'"), ("memo", "'Plan \(id)'"), ("recipient_id", "3"),
                ("is_recurring", pattern == nil ? "0" : "1"),
                ("recurrence_pattern", pattern.map { "'\($0)'" } ?? "NULL"), ("created_at", Seed.stamp),
                ("updated_at", Seed.stamp),
            ] + more)
    }

    /// Four current accounts in three currencies, a closed one and a debt; categories in a tree and
    /// from a payee; a merged payee; transfers in and between currencies; excluded rows, refunds,
    /// splits, tags and plans; days without a rate, month ends, 29 February and clock changes.
    static let seed: [String] = {
        var random = Generator(state: 20_260_615)
        var sql = [
            Seed.account(1, name: "Main"), Seed.account(2, name: "Savings", type: "savings"),
            Seed.account(3, name: "Dollars", currency: "USD"), Seed.account(4, name: "Old bank"),
            Seed.account(5, name: "Car loan", type: "liability"), Seed.account(6, name: "Tokyo", currency: "JPY"),
            "UPDATE accounts SET multi_currency_cash = 1 WHERE id = 3",
            "UPDATE accounts SET is_active = 0, closed_at = '2025-03-31T10:00:00.000000Z' WHERE id = 4",
        ]
        for (id, name, parent) in [
            (70, "Living", nil), (71, "Groceries", 70), (72, "Rent", 70), (73, "Fun", nil), (74, "Salary", nil),
            (75, "Trips", 73), (76, "Hidden", nil),
        ] as [(Int, String, Int?)] {
            sql.append(BugSweepStatisticsTests.category(id, name, parent: parent))
        }
        sql += [
            payee(3, "Shop", category: 71), payee(4, "Shop Online", primary: 3), payee(5, "Employer", category: 74),
            payee(6, "Cinema"), payee(7, "Cinema old", category: 73, primary: 6),
        ]
        for id in 1...2 { sql.append(insert("tags", [("id", "\(id)"), ("slug", "'tag\(id)'")])) }

        // Rates on some days only, none before August 2023 and none in the last days.
        let start = "2023-07-01"
        var usd = 0.91, yen = 0.0063
        let days = (0...1080).compactMap { try? CalendarDays.adding($0, to: start) }
        for (index, day) in days.enumerated() where index > 31 && day < "2026-06-12" && index % 5 != 0 {
            usd += Double(Int.random(in: -20...20, using: &random)) / 10_000
            yen += Double(Int.random(in: -20...20, using: &random)) / 1_000_000
            sql.append(Seed.rate("USD", day, String(format: "%.6f", usd)))
            sql.append(Seed.rate("JPY", day, String(format: "%.8f", yen)))
        }
        sql.append(
            "UPDATE exchange_rates SET is_latest = 1 WHERE rate_date = (SELECT MAX(rate_date) FROM exchange_rates)")

        for (id, account, currency, balance) in [
            (1, 1, "EUR", "2500.55"), (2, 5, "EUR", "-18000"), (3, 3, "USD", "900.10"),
        ] {
            sql.append(
                transaction(
                    id, start, "0", account: account, currency: currency, balance: balance,
                    more: [("is_transfer", "1"), ("transfer_source", "'opening'")]))
        }
        var id = 10
        let corners = ["2024-02-29", "2024-03-31", "2024-10-27", "2025-03-30", "2025-10-26", "2025-12-31", "2026-02-28"]
        for (index, day) in (days.filter { $0 <= today } + corners).enumerated() {
            let account = [1, 1, 1, 2, 3, 4, 6].randomElement(using: &random) ?? 1
            guard account != 4 || day < "2025-03-31" else { continue }
            let currency = account == 6 ? "JPY" : account == 3 ? (index % 3 == 0 ? "EUR" : "USD") : "EUR"
            let units = Int.random(in: -900...300, using: &random)
            let amount = currency == "JPY" ? "\(units * 37)" : "\(units / 7).\(1000 + abs(units) * 9)"
            let payee = [1, 3, 4, 5, 6, 7].randomElement(using: &random) ?? 1
            let category = [nil, nil, 70, 71, 72, 73, 75, 76].randomElement(using: &random) ?? nil
            sql.append(
                transaction(
                    id, day, amount, account: account, currency: currency, payee: payee, category: category,
                    balance: account == 2 && index % 11 == 0 ? "\(4000 + units).25" : nil, active: index % 29 != 0))
            if index % 13 == 0 {
                sql.append(insert("transaction_tags", [("transaction_id", "\(id)"), ("tag_id", "\(1 + index % 2)")]))
            }
            id += 1
        }
        // Already known: one row later this month and one in the next.
        for (day, amount) in [("2026-06-20", "-55.55"), ("2026-07-02", "-77.77")] {
            sql.append(transaction(id, day, amount, account: 1, category: 72))
            id += 1
        }
        // Transfers: in one currency, and from euros to dollars and yen.
        for (index, month) in ["2023-09", "2024-02", "2024-11", "2025-06", "2026-01", "2026-06"].enumerated() {
            let (other, currency, arrived) = [
                (2, "EUR", "250"), (3, "USD", "271.15"), (6, "JPY", "40100"),
            ][index % 3]
            for (row, peer, account, code, amount) in [
                (id, id + 1, 1, "EUR", "-250"), (id + 1, id, other, currency, arrived),
            ] {
                sql.append(
                    transaction(
                        row, "\(month)-01", amount, account: account, currency: code,
                        more: [("is_transfer", "1"), ("transfer_source", "'manual'")]))
                if row == id + 1 {
                    sql.append("UPDATE transactions SET transfer_peer_id = \(peer) WHERE id = \(row)")
                    sql.append("UPDATE transactions SET transfer_peer_id = \(row) WHERE id = \(peer)")
                }
            }
            id += 2
        }
        // A dinner of which two friends owe a part, one with a repayment.
        sql.append(transaction(900_1, "2026-05-10", "-90.30", account: 1, payee: 6, category: 73))
        for (split, friend, amount) in [(1, 2, "30.10"), (2, 1, "30.10")] {
            sql.append(
                insert(
                    "transaction_splits",
                    [
                        ("id", "\(split)"), ("transaction_id", "9001"), ("recipient_id", "\(friend)"),
                        ("amount", "vision_numeric('\(amount)', 18, 4)"),
                    ]))
        }
        sql.append(
            insert("split_payments", [("id", "1"), ("split_id", "1"), ("amount", "vision_numeric('10', 18, 4)")]))
        sql += [
            plan(1, "2026-06-30", "-750", pattern: "monthly"), plan(2, "2026-06-18", "-19.99", currency: "USD", pattern: "weekly"),
            plan(3, "2026-07-31", "2400", pattern: "monthly", more: [("recurrence_end_date", "'2026-10-15'")]),
            plan(4, "2026-08-31", "-1200", currency: "JPY", pattern: "quarterly", more: [("max_occurrences", "2")]),
            plan(5, "2026-07-10", "-333.33"),
        ]
        return sql
    }()

    // MARK: - The app and its model

    /// The services of one running app on one database file.
    struct App {
        let database: BackendDatabase
        let transactions: BackendTransactionsService
        let accounts: BackendAccountsService
        let home: BackendHomeService
        let splits: BackendSplitsService
        let categories: BackendCategoriesService
        let payees: BackendRecipientsService
        let imports: BackendImportsService
        let planned: BackendPlannedService
        let views: MaterializedViewRefresher

        /// The background work waits until `settle`, so each step is the same on every run.
        init(_ database: BackendDatabase) {
            self.database = database
            let caches = BackendResponseCaches()
            views = MaterializedViewRefresher(
                database: database, timing: .init(debounce: .seconds(9000), maxWait: .seconds(9000)))
            let followUps = LedgerFollowUps(
                database: database, views: views,
                timing: .init(
                    reconcileDebounce: .seconds(9000), reconcileMaxWait: .seconds(9000),
                    cacheClearDebounce: .seconds(9000)))
            transactions = BackendTransactionsService(database: database, followUps: followUps, views: views)
            accounts = BackendAccountsService(database: database, followUps: followUps, caches: caches)
            home = BackendHomeService(database: database, caches: caches)
            splits = BackendSplitsService(database: database)
            categories = BackendCategoriesService(database: database, views: views)
            payees = BackendRecipientsService(database: database, views: views)
            imports = BackendImportsService(database: database, views: views)
            planned = BackendPlannedService(database: database, caches: caches)
        }

        /// What the app does some seconds after a write.
        func settle() async throws {
            try await database.run { session in _ = try TransferReconciliation.reconcile(session) }
            try await views.refresh()
        }

        /// The same file as an app started now reads it.
        func restarted() async throws -> App {
            let path = try await database.run { session in
                try session.rows("PRAGMA database_list").first?.text("file") ?? ""
            }
            return App(try BugSweepInvariantsLedgerTests.open(path))
        }
    }

    static func open(_ path: String, zone: String = "Europe/Brussels") throws -> BackendDatabase {
        let instant = try #require(Instant("\(today)T11:00:00.000Z"))
        let ms = Int64(instant.date.timeIntervalSince1970 * 1000)
        return BackendDatabase(
            path: path, time: SQLTimestamps(timeZone: try #require(TimeZone(identifier: zone))),
            wall: { SQLTimestamps.Instant(ms: ms) },
            attachmentsDirectory: URL(filePath: path).deletingLastPathComponent().path + "/attachments")
    }

    static func app(_ more: [String] = []) async throws -> App {
        let app = App(try Seed.database(seed + more, today: today))
        try await app.settle()
        return app
    }

    /// The raw rows, and every figure counted from them in the plainest way.
    struct Model {
        struct Row: Sendable {
            let id: Int, day: String, amount: Decimal, currency: String, account: Int, balance: Decimal?
            let sequence: Decimal?, active: Bool, transfer: Bool, category: Int?, payee: Int
            var shownPayee: Int? { payee }
        }
        let rows: [Row]
        let rates: [String: [(day: String, rate: Decimal)]]
        let parents: [Int: Int]

        init(_ session: BackendSession) throws {
            func decimal(_ row: SQLRow, _ column: String) throws -> Decimal? {
                try row.optionalText(column).flatMap { Decimal(string: $0) }
            }
            rows = try session.rows(
                """
                SELECT t.*, COALESCE(t.category_id, r.default_category_id, p.default_category_id) AS shown_category,
                       COALESCE(p.id, r.id) AS shown_payee
                  FROM transactions t JOIN recipients r ON r.id = t.recipient_id
                  LEFT JOIN recipients p ON p.id = r.primary_recipient_id
                """
            ).map { row in
                Row(
                    id: try row.integerId("id"), day: try row.text("date"), amount: try decimal(row, "amount") ?? 0,
                    currency: try row.text("currency"), account: try row.integerId("account_id"),
                    balance: try decimal(row, "balance"), sequence: try decimal(row, "bank_sequence"),
                    active: try row.bool("is_active"), transfer: try row.bool("is_transfer"),
                    category: try row.optionalInt64("shown_category").map(Int.init), payee: try row.integerId("shown_payee"))
            }
            var rates: [String: [(day: String, rate: Decimal)]] = [:]
            for row in try session.rows("SELECT * FROM exchange_rates ORDER BY rate_date") {
                rates[try row.text("currency_code"), default: []].append(
                    (try row.text("rate_date"), try decimal(row, "rate_to_eur") ?? 0))
            }
            self.rates = rates
            var parents: [Int: Int] = [:]
            for row in try session.rows("SELECT id, parent_id FROM categories WHERE parent_id IS NOT NULL") {
                parents[try row.integerId("id")] = try row.integerId("parent_id")
            }
            self.parents = parents
        }

        /// The rate of the day, or of the last day before it that has one.
        func euros(_ amount: Decimal, _ currency: String, on day: String) -> Decimal {
            guard currency != "EUR", let rates = rates[currency], let last = rates.last else { return amount }
            return amount * (rates.last { $0.day <= day }?.rate ?? last.rate)
        }

        func convert(_ amount: Decimal, _ currency: String, on day: String, to target: String) -> Decimal {
            currency == target ? amount : euros(amount, currency, on: day) / euros(1, target, on: day)
        }

        /// The last bank balance of a currency of an account plus what came after it, on `day`.
        func balances(on day: String) -> [Int: [String: Decimal]] {
            var result: [Int: [String: Decimal]] = [:]
            let ordered = rows.filter { $0.active && $0.day <= day }.sorted {
                ($0.day, $0.sequence ?? .greatestFiniteMagnitude, $0.id)
                    < ($1.day, $1.sequence ?? .greatestFiniteMagnitude, $1.id)
            }
            for row in ordered {
                result[row.account, default: [:]][row.currency] =
                    row.balance ?? (result[row.account]?[row.currency] ?? 0) + row.amount
            }
            return result
        }

        /// Income and spending outside transfers.
        func flows(
            _ target: String, from: String = "", to: String = "9999", without categories: Set<Int> = [],
            payees: Set<Int> = []
        ) -> [(row: Row, value: Decimal)] {
            rows.filter { row in
                var category = row.category
                while let id = category, !categories.contains(id) { category = parents[id] }
                return row.active && !row.transfer && row.day >= from && row.day <= to && category == nil
                    && !payees.contains(row.payee)
            }.map { ($0, convert($0.amount, $0.currency, on: $0.day, to: target)) }
        }
    }

    static func close(_ left: Decimal?, _ right: Decimal?, _ tolerance: Decimal = 0.03) -> Bool {
        guard let left, let right else { return left == right }
        return abs(left - right) <= tolerance
    }

    static func number(_ row: WireObject, _ key: String) throws -> Decimal {
        let text = row[key]?.jsonText.replacingOccurrences(of: "\"", with: "") ?? ""
        return try #require(Decimal(string: text), "\(key)")
    }

    // MARK: - Balances

    /// One balance per account on Accounts, in its rows, on Home and at the end of the history.
    @Test(arguments: ["EUR", "USD", "JPY"]) func anAccountHasOneBalance(_ code: String) async throws {
        let app = try await Self.app()
        let model = try await app.database.run { try Model($0) }
        let expected = model.balances(on: Self.today)
        let currency = try #require(CurrencyCode(rawValue: code))
        let tolerance: Decimal = code == "JPY" ? 2 : 0.03
        func total(_ accounts: [Int], on day: String = Self.today) -> Decimal {
            let balances = day == Self.today ? expected : model.balances(on: day)
            return accounts.reduce(0) { sum, id in
                (balances[id] ?? [:]).reduce(sum) { $0 + model.convert($1.value, $1.key, on: day, to: code) }
            }
        }
        for account in try await app.accounts.accounts(active: "all") {
            let id = account.id.rawValue
            let parts = Dictionary(
                uniqueKeysWithValues: (account.balanceParts ?? []).map { ($0.currency.rawValue, $0.balance) })
            #expect(parts == expected[id] ?? [:], "account \(id)")
            // The newest row of each currency up to today shows that same balance.
            let ledger = try await app.accounts.ledger(accountId: account.id, offset: 0, limit: 2000).rows
            #expect(ledger.count == model.rows.filter { $0.account == id && $0.active }.count, "account \(id)")
            for (partition, balance) in expected[id] ?? [:] {
                let newest = ledger.first { $0.date <= Self.today && $0.currency.rawValue == partition }
                #expect(newest?.runningBalance == balance, "account \(id) \(partition)")
            }
        }
        let totals = try await app.accounts.accountTotals(currency: currency)
        #expect(Self.close(totals.netCash.total, total([1, 2, 3, 5, 6]), tolerance), "\(totals.netCash.total)")
        for item in totals.accounts {
            #expect(Self.close(item.convertedBalance, total([item.id.rawValue]), tolerance), "account \(item.id)")
        }
        let home = try await app.home.homeBalances(currency: currency)
        #expect(Set(home.accounts.map(\.account_id.rawValue)) == [1, 2, 3, 6])
        for account in home.accounts {
            #expect(Self.close(account.balance, total([account.account_id.rawValue]), tolerance), "\(account.name)")
        }
        let worth = try await app.home.homeNetWorth(currency: currency)
        #expect(Self.close(worth.current.liquid, total([1, 2, 3, 6]), tolerance), "\(worth.current)")
        #expect(Self.close(abs(worth.current.liabilities), abs(total([5])), tolerance), "\(worth.current)")
        #expect(Self.close(worth.current.netWorth, total([1, 2, 3, 5, 6]), tolerance))
        #expect(Self.close(worth.snapshots.last?.netWorth, worth.current.netWorth, tolerance))
        for point in worth.snapshots where point.date != Self.today {
            let accounts = point.date < "2025-03-31" ? [1, 2, 3, 4, 5, 6] : [1, 2, 3, 5, 6]
            #expect(Self.close(point.netWorth, total(accounts, on: point.date), tolerance), "\(point.date)")
        }
    }

    // MARK: - Income, spending and categories

    /// The same month, year, category and payee totals on Home, Statistics, in reports and AI tools.
    @Test(arguments: ["EUR", "USD"], [false, true]) func totalsAreTheSameEverywhere(
        _ code: String, excluding: Bool
    ) async throws {
        let app = try await Self.app()
        let model = try await app.database.run { try Model($0) }
        let currency = try #require(CurrencyCode(rawValue: code))
        var exclusions = InsightExclusions()
        if excluding {
            exclusions.categoryIds = [73]
            exclusions.recipientIds = [3]
            let chosen = exclusions
            exclusions = try await app.database.run { try AggregationsArea.covering(chosen, $0) }
        }
        let categories: Set<Int> = excluding ? [73] : [], payees: Set<Int> = excluding ? [3] : []
        func flows(_ from: String, _ to: String) -> [(row: Model.Row, value: Decimal)] {
            model.flows(code, from: from, to: to, without: categories, payees: payees)
        }
        func check(_ months: [InsightMonth], _ name: String, to last: String = "9999") {
            #expect(!months.isEmpty)
            for month in months {
                let flow = flows("\(month.id)-01", min("\(month.id)-31", last))
                #expect(Self.close(month.total_income, flow.filter { $0.value > 0 }.reduce(0) { $0 + $1.value }), "\(name) \(month.id)")
                #expect(Self.close(month.total_spending, flow.filter { $0.value < 0 }.reduce(0) { $0 + $1.value }), "\(name) \(month.id)")
                #expect(month.transaction_count == flow.count, "\(name) \(month.id)")
            }
        }
        check(try await app.home.homeMonthly(currency: currency, exclusions: exclusions).months, "Home")
        for window in [StatisticsWindow.all, .rolling24] {
            let base = try BugSweepStatisticsTests.query(Self.today, window: window)
            let query = StatisticsQuery(
                currency: currency, window: window, exclusions: exclusions, today: base.today, calendar: base.calendar)
            let monthly = try await app.home.statisticsMonthly(query)
            // The last 24 months end today; every other view counts a row known ahead for this month.
            check(monthly.months, "Statistics \(window)", to: window == .all ? "9999" : Self.today)
            let pivot = try await app.home.statisticsCategories(query).categoryPivot
            for month in monthly.months {
                let items = pivot[month.id] ?? []
                #expect(Self.close(items.reduce(0) { $0 + ($1.income ?? 0) }, month.total_income, 0.1), "pivot \(month.id)")
                #expect(Self.close(items.reduce(0) { $0 - abs($1.expense ?? 0) }, month.total_spending, 0.1), "pivot \(month.id)")
                #expect(items.reduce(0) { $0 + $1.transactionCount } == month.transaction_count, "pivot \(month.id)")
            }
            #expect(Set(pivot.keys).isSubset(of: Set(monthly.months.map(\.id))), "\(window) \(pivot.keys.sorted().suffix(2))")
        }
        for year in 2023...2026 {
            let flow = flows("\(year)-01-01", "\(year)-12-31")
            let sankey = try await app.home.statisticsFlow(currency: currency, year: year, exclusions: exclusions)
            for (node, amount) in [
                ("__income__", flow.filter { $0.value > 0 }.reduce(0) { $0 + $1.value }),
                ("__spending__", flow.filter { $0.value < 0 }.reduce(0) { $0 - $1.value }),
            ] {
                #expect(Self.close(sankey.nodes.first { $0.id == node }?.value, amount), "\(node) \(year)")
            }
        }
    }

    @Test func reportsAndToolsAddUpToTheSameRows() async throws {
        let app = try await Self.app()
        let model = try await app.database.run { try Model($0) }
        let from = "2025-11-01"
        func total(_ flow: [(row: Model.Row, value: Decimal)], income: Bool) -> Decimal {
            abs(flow.filter { ($0.value > 0) == income }.reduce(0) { $0 + $1.value })
        }
        let all = model.flows("EUR", from: from, to: Self.today)
        let range = BugSweepAIToolsTests.range(from, Self.today)
        for (tool, period, spending) in [("getMonthlySpend", "bucket", "spend"), ("getNetCashflow", "period", "expenses")] {
            let rows = try await BugSweepAIToolsTests.tool(app.database, tool, range).rows
            #expect(rows.count == 8)
            for row in rows {
                let month = row[period]?.stringValue ?? "-"
                let flow = all.filter { $0.row.day.hasPrefix(month) }
                #expect(Self.close(try Self.number(row, "income"), total(flow, income: true)), "\(tool) \(month)")
                #expect(Self.close(try Self.number(row, spending), total(flow, income: false)), "\(tool) \(month)")
            }
        }
        for (tool, key) in [
            ("getSpendByCategory", \Model.Row.category), ("getTopRecipients", \Model.Row.shownPayee),
        ] {
            let rows = try await BugSweepAIToolsTests.tool(app.database, tool, range + [("topN", .int(100))]).rows
            let expected = Dictionary(grouping: all.filter { $0.value < 0 }) { $0.row[keyPath: key] }
                .values.map { total($0, income: false) }.sorted(by: >)
            #expect(rows.count == expected.count)
            for (row, amount) in zip(rows, expected) {
                #expect(Self.close(try Self.number(row, "total"), amount), "\(tool)")
            }
        }
        let report = try await app.database.run { session in
            try ReportData.financial(
                session, currency: "EUR",
                period: .object(
                    WireObject([
                        ("kind", .string("custom")), ("from", .string(from)), ("to", .string(Self.today)),
                    ])),
                sections: ReportData.financialSources.keys.sorted(), excludedCategoryIds: [73, 75],
                excludedRecipientIds: [3, 4])
        }
        for (monthly, categories, flow) in [
            ("monthly", "categories", all),
            ("filteredMonthly", "filteredCategories", model.flows("EUR", from: from, to: Self.today, without: [73], payees: [3])),
        ] {
            let summary = report[monthly]?["summary"]?.objectValue ?? WireObject()
            #expect(Self.close(try Self.number(summary, "total_income"), total(flow, income: true)), "\(monthly)")
            #expect(Self.close(abs(try Self.number(summary, "total_spending")), total(flow, income: false)), "\(monthly)")
            let spent = (report[categories]?["categories"]?.arrayValue ?? []).compactMap(\.objectValue)
            #expect(Self.close(try spent.reduce(0) { try $0 + abs(Self.number($1, "total")) }, total(flow, income: false), 0.05))
        }
    }

    // MARK: - Undo

    /// Every stored row of every table but the derived ones and the counters, without the stamps of
    /// the last change.
    static func contents(_ database: BackendDatabase, without tables: Set<String> = []) async throws -> [String: [String]] {
        try await database.run { session in
            var result: [String: [String]] = [:]
            let names = try session.rows(
                """
                SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'
                 AND name NOT LIKE 'mv_%' AND name NOT IN ('vision_sequences', 'insight_digest_state')
                 ORDER BY name
                """
            ).map { try $0.text("name") }
            for name in names where !tables.contains(name) {
                result[name] = try session.rows("SELECT * FROM \"\(name)\"").map { row in
                    zip(row.columns.names, row.values).filter { $0.0 != "updated_at" }.map { "\($0.0)=\($0.1)" }
                        .joined(separator: " ")
                }.sorted()
            }
            return result
        }
    }

    static func difference(_ before: [String: [String]], _ after: [String: [String]]) -> [String] {
        Set(before.keys).union(after.keys).sorted().flatMap { table -> [String] in
            let old = Set(before[table] ?? []), new = Set(after[table] ?? [])
            return old.subtracting(new).sorted().map { "\(table) lost \($0)" }
                + new.subtracting(old).sorted().map { "\(table) gained \($0)" }
        }
    }

    @Test func undoOfADeleteBringsEverythingBack() async throws {
        let app = try await Self.app()
        let friend = 900_1
        let chosen = try await app.database.run { session in
            let leg = try session.row("SELECT id FROM transactions WHERE transfer_source = 'manual' ORDER BY id")
            let tagged = try session.row("SELECT transaction_id FROM transaction_tags ORDER BY 1")
            let stamped = try session.row("SELECT id FROM transactions WHERE account_id = 2 AND balance IS NOT NULL")
            let pair = try session.rows("SELECT id FROM transactions WHERE is_transfer = 0 AND id > 20 ORDER BY id LIMIT 2")
                .map { try $0.integerId("id") }
            try session.write(
                "INSERT INTO transfer_dismissals (txn_a_id, txn_b_id) VALUES (?, ?)", [.integer(Int64(pair[0])), .integer(Int64(pair[1]))])
            return [friend, try leg?.integerId("id") ?? 0, try tagged?.integerId("transaction_id") ?? 0,
                try stamped?.integerId("id") ?? 0, pair[1]]
        }
        let manual = try await app.transactions.createTransaction(
            OpenAPI.TransactionCreate(
                transactionDate: try #require(CalendarDay(year: 2026, month: 6, day: 3)), accountId: 1, recipientId: 1,
                memo: "By hand", amount: -12.34, currency: .eur))
        for id in chosen + [manual.id.rawValue] {
            let before = try await Self.contents(app.database)
            let restore = try await app.transactions.deleteTransaction(id: TransactionID(rawValue: id))
            try await restore()
            let changed = Self.difference(before, try await Self.contents(app.database))
            #expect(changed.isEmpty, "row \(id): \(changed.prefix(4))")
        }
    }

    // MARK: - Reads after a write

    static func answers(_ app: App, forecast: Bool = true) async throws -> [String: String] {
        var result: [String: String] = [:]
        func note(_ name: String, _ value: some Sendable) { result[name] = String(describing: value) }
        let none = InsightExclusions()
        note("accounts", try await app.accounts.accounts(active: "all"))
        for currency in [CurrencyCode.eur, try #require(CurrencyCode(rawValue: "USD"))] {
            note("account totals \(currency)", try await app.accounts.accountTotals(currency: currency))
            note("home account totals \(currency)", try await app.home.homeAccountTotals(currency: currency))
            let balances = try await app.home.homeBalances(currency: currency)
            note("balances \(currency)", (balances.accounts, balances.total_net_position))
            for (name, points) in balances.history ?? [:] { note("history \(name) \(currency)", points) }
            note("net worth \(currency)", try await app.home.homeNetWorth(currency: currency))
            note("pace \(currency)", try await app.home.homePace(currency: currency))
            note("month \(currency)", try await app.home.homeMonthly(currency: currency, exclusions: none))
            note("owed \(currency)", try await app.splits.owedSummary(currency: currency))
            note("planned \(currency)", try await app.planned.plannedTotals(currency: currency))
            note("flow \(currency)", try await app.home.statisticsFlow(currency: currency, year: 2026, exclusions: none))
        }
        let query = try BugSweepStatisticsTests.query(today)
        note("statistics", try await app.home.statisticsMonthly(query))
        let pivot = try await app.home.statisticsCategories(query).categoryPivot
        for (month, items) in pivot { note("categories \(month)", items.map { "\($0)" }.sorted()) }
        note("payees", try await app.home.statisticsRecipients(query))
        for (year, items) in try await app.home.statisticsRecipientYears(query).recipientsByYear {
            note("payees \(year)", items)
        }
        var chart = CustomChartDraft()
        chart.allRecipients = true
        chart.allCategories = true
        chart.allTags = true
        for (month, items) in try await app.home.customRecipientPivot(currency: .eur, draft: chart).recipientPivot {
            note("chart payees \(month)", items)
        }
        for (month, items) in try await app.home.customTagPivot(currency: .eur, draft: chart).tagPivot {
            note("chart tags \(month)", items)
        }
        note("needs category", try await app.home.homeNeedsCategory())
        note("count", try await app.home.homeTransactionCount())
        note("tree", try await app.categories.categoryTree())
        note("exclusions", try await app.home.homeExclusions(scope: "home"))
        note("matches", try await app.home.homeMatches())
        guard forecast else { return result }
        var options = InsightForecastOptions()
        options.mode = .rolling
        options.includePlanned = true
        let shown = try await app.home.homeForecast(currency: .eur, exclusions: none, options: options)
        note("forecast", (shown.scheduled_actual, shown.planned))
        // The ensemble's weights follow the measured accuracy, one reading behind.
        for method in shown.methods where method.id != "ensemble_imse" { note("forecast \(method.id)", method.daily) }  // lint:allow string-literal-compare the forecast's fixed method id
        return result
    }

    @Test func everyWriteShowsInEveryAnswer() async throws {
        let app = try await Self.app()
        _ = try await Self.answers(app)
        let day = try #require(CalendarDay(year: 2026, month: 6, day: 9))
        var created: TransactionID = 0
        func check(_ step: String, forecast: Bool = false, _ write: () async throws -> Void) async throws {
            try await write()
            let shown = try await Self.answers(app, forecast: forecast)
            let fresh = try await Self.answers(try await app.restarted(), forecast: forecast)
            for key in Set(shown.keys).union(fresh.keys).sorted() where shown[key] != fresh[key] {
                Issue.record("\(step): \(key) \(shown[key]?.prefix(900) ?? "-") <> \(fresh[key]?.prefix(900) ?? "-")")
            }
        }
        try await check("create") {
            created = try await app.transactions.createTransaction(
                OpenAPI.TransactionCreate(
                    transactionDate: day, accountId: 1, recipientId: 3, amount: -45.67, currency: .eur, tags: ["tag1"])).id
        }
        try await check("edit", forecast: true) {
            var patch = TransactionPatch()
            patch.amount = 88.5
            patch.categoryId = .some(73)
            patch.transactionDate = "2026-05-31"
            _ = try await app.transactions.updateTransaction(id: created, patch: patch)
        }
        try await check("split") {
            try await app.splits.createSplits(
                transactionId: created, shares: [SplitShare(recipientId: 2, amount: 20, note: nil)])
        }
        try await check("exclude") {
            _ = try await app.transactions.bulkUpdate(.ids([created]), fields: BulkUpdateFields(isActive: false))
        }
        try await check("bulk", forecast: true) {
            _ = try await app.transactions.bulkUpdate(
                .ids([created]), fields: BulkUpdateFields(categoryId: .some(71), recipientId: 6, isActive: true))
        }
        try await check("tag") { _ = try await app.transactions.bulkTag(ids: [created], add: ["tag2"], remove: ["tag1"]) }
        try await check("opening") {
            _ = try await app.accounts.setOpeningBalance(
                id: 6, balance: 5000, date: "2024-01-01", currency: try #require(CurrencyCode(rawValue: "JPY")))
        }
        try await check("default category") {
            try await app.transactions.setRecipientDefaultCategory(recipientId: 1, categoryId: 72)
        }
        try await check("merge payees") { _ = try await app.payees.mergePayees(primaryId: 3, aliasIds: [6]) }
        try await check("merge categories") { try await app.categories.mergeCategoryNode(sourceId: 72, targetId: 76) }
        try await check("hide category") { try await app.categories.setCategoryActive(id: 76, isActive: false) }
        try await check("merge accounts") { _ = try await app.accounts.merge(targetId: 1, sourceIds: [2]) }
        try await check("delete", forecast: true) { _ = try await app.transactions.deleteTransaction(id: created) }
    }

    // MARK: - Merges

    @Test func mergesKeepTheTotals() async throws {
        let app = try await Self.app()
        func figures(months: Bool = true) async throws -> [String] {
            let query = try BugSweepStatisticsTests.query(Self.today)
            let worth = try await app.home.homeNetWorth(currency: .eur)
            let monthly = months ? try await app.home.statisticsMonthly(query).months : []
            return monthly.map { "\($0)" } + worth.snapshots.map { "\($0)" } + ["\(worth.current)"]
                + ["\(try await app.accounts.accountTotals(currency: .eur).netCash)"]
                + ["\(try await app.splits.owedSummary(currency: .eur).summary)"]
        }
        var before = try await figures()
        func compare(_ step: String, months: Bool = true) async throws {
            try await app.settle()
            let after = try await figures(months: months)
            #expect(zip(before, after).filter { $0 != $1 }.prefix(3).map { "\($0.0) -> \($0.1)" } == [], "\(step)")
            #expect(before.count == after.count)
        }
        _ = try await app.payees.mergePayees(primaryId: 3, aliasIds: [6, 1])
        try await compare("payees")
        try await app.payees.unmergePayee(id: 1)
        try await compare("payees apart")
        try await app.categories.mergeCategoryNode(sourceId: 75, targetId: 73)
        try await app.categories.mergeCategoryNode(sourceId: 73, targetId: 70)
        try await compare("categories")
        // Transfers between the two accounts become income and spending again (Astra report 4 #15),
        // so the monthly totals move here and the balances do not.
        before = try await figures(months: false)
        for (source, target) in [(6, 1), (3, 1), (2, 1)] as [(AccountID, AccountID)] {
            let preview = try await app.accounts.mergePreview(sourceId: source, targetId: target)
            _ = try await app.accounts.merge(targetId: target, sourceIds: [source])
            let merged = try #require(try await app.accounts.accounts(active: "all").first { $0.id == target })
            #expect(merged.computedBalance == preview.projectedBalance)
            #expect(merged.balanceParts == preview.balanceParts)
            // The newest bank balance counts for the merged rows: the preview shows that amount.
            if source != 2 { try await compare("account \(source)", months: false) }
        }
    }

    // MARK: - Import and export

    @Test func anExportComesBackAsTheSameRows() async throws {
        let app = try await Self.app()
        let file = ImportFile(name: "transactions.csv", data: try await app.imports.exportTransactions(.csv, filters: ExportFilters()))
        let other = App(try Seed.database(
            [(1, "MAIN", "EUR"), (2, "SAVINGS", "EUR"), (3, "DOLLARS", "USD"), (4, "OLD BANK", "EUR"), (5, "CAR LOAN", "EUR"), (6, "TOKYO", "JPY")]
                .map { Seed.account($0.0, name: $0.1, currency: $0.2) }
                + [(3, "Shop"), (5, "Employer"), (6, "Cinema")].map { Self.payee($0.0, $0.1) }, today: Self.today))
        let empty = try await Self.contents(other.database, without: ["import_batches", "import_staging_rows"])
        var outcome = try await other.imports.importStream(file: file, bankName: "vision") { _ in }
        if case .reviewRequired(let batch) = outcome {
            _ = try await other.imports.commitImportBatch(batchId: ImportBatchID(numeric: batch))
        }
        try await other.settle()
        func rows(_ database: BackendDatabase) async throws -> [String] {
            try await database.run { session in
                try session.rows(
                    """
                    SELECT t.date || ' ' || t.amount || ' ' || t.currency || ' ' || UPPER(a.name) || ' '
                           || UPPER(COALESCE(p.name, r.name)) || ' ' || UPPER(COALESCE(t.memo, '')) || ' '
                           || COALESCE(t.balance, '-') AS v
                      FROM transactions t JOIN accounts a ON a.id = t.account_id
                      JOIN recipients r ON r.id = t.recipient_id LEFT JOIN recipients p ON p.id = r.primary_recipient_id
                     WHERE t.is_active = 1
                    """
                ).map { try $0.text("v") }.sorted()
            }
        }
        let left = try await rows(app.database), right = try await rows(other.database)
        #expect(left.count == right.count)
        #expect(zip(left, right).filter { $0 != $1 }.prefix(5).map { "\($0.0) -> \($0.1)" } == [])
        let here = try await app.accounts.accounts(active: "all"), there = try await other.accounts.accounts(active: "all")
        for (one, two) in zip(here.sorted { $0.id < $1.id }, there.sorted { $0.id < $1.id }) {
            #expect(one.balanceParts == two.balanceParts, "\(one.name)")
        }
        // The same file again adds nothing.
        let once = try await Self.contents(other.database, without: ["import_batches", "import_staging_rows"])
        outcome = try await other.imports.importStream(file: file, bankName: "vision") { _ in }
        if case .reviewRequired(let batch) = outcome {
            let again = try await other.imports.commitImportBatch(batchId: ImportBatchID(numeric: batch))
            #expect(again.imported == 0)
            #expect(again.errors == 0)
        }
        try await other.settle()
        let addedBehind = Self.difference(
            once, try await Self.contents(other.database, without: ["import_batches", "import_staging_rows"]))
        #expect(addedBehind.isEmpty, "\(addedBehind.count): \(addedBehind.prefix(4))")
        for batch in try await other.imports.importBatches(limit: 10, offset: 0).items {
            _ = try await other.imports.rollbackImportBatch(id: batch.id)
        }
        try await other.settle()
        let leftBehind = Self.difference(
            empty, try await Self.contents(other.database, without: ["import_batches", "import_staging_rows"]))
        #expect(leftBehind.isEmpty, "\(leftBehind.count): \(leftBehind.prefix(4))")
    }

    // MARK: - Planned

    @Test func plansHaveTheSameDatesEverywhere() async throws {
        let app = try await Self.app()
        let totals = try #require(try await app.planned.plannedTotals(currency: .eur))
        let tool = try await BugSweepAIToolsTests.tool(app.database, "getUpcomingPlanned", [("horizonDays", .int(90))])
        var due: [String: Decimal] = [:], dates: [Int: [String]] = [:]
        for row in tool.rows {
            let day = try #require(row["date"]?.stringValue)
            due[day, default: 0] += try Self.number(row, "amount")
            dates[NSDecimalNumber(decimal: try Self.number(row, "id")).intValue, default: []].append(day)
        }
        #expect(dates[1] == ["2026-06-30", "2026-07-30", "2026-08-30"])
        #expect(dates[2]?.count == 13)
        #expect(dates[3] == ["2026-07-31", "2026-08-31"])
        #expect(dates[4] == ["2026-08-31"])
        #expect(dates[5] == ["2026-07-10"])

        var options = InsightForecastOptions()
        options.mode = .rolling
        options.includePlanned = true
        let forecast = try await app.home.homeForecast(currency: .eur, exclusions: InsightExclusions(), options: options)
        #expect(forecast.planned.map(\.date) == due.keys.sorted())
        for day in forecast.planned { #expect(Self.close(day.net, due[day.date]), "\(day.date)") }
        for day in totals.nextDays { #expect(Self.close(day.incoming + day.outgoing, due["\(day.date)"] ?? 0), "\(day.date)") }
        let rest = due.filter { $0.key <= "2026-06-30" }.values.reduce(0, +)
        #expect(Self.close(totals.restOfMonth.incoming + totals.restOfMonth.outgoing, rest))

        let report = try await app.database.run { try ReportData.plannedNextMonth($0, target: "EUR") }
        let july = (report["daily_data"]?.arrayValue ?? []).compactMap(\.objectValue)
        #expect(july.compactMap { $0["date"]?.stringValue } == due.keys.filter { $0.hasPrefix("2026-07") }.sorted())
        for day in july {
            let net = try Self.number(day, "total_income") + Self.number(day, "total_expenses")
            #expect(Self.close(net, due[day["date"]?.stringValue ?? ""]))
        }
    }

    // MARK: - Any order of steps

    /// Sixty steps in a fixed random order: after each block the balances, the monthly totals,
    /// the debts and the running balances are those of the raw rows, also on a day that has already
    /// changed in the app's own zone.
    @Test(arguments: ["Europe/Brussels", "Pacific/Kiritimati", "America/Los_Angeles"])
    func anyOrderOfStepsKeepsTheRules(_ zone: String) async throws {
        let file = try ParityTests.migratedDatabase(seed: [AstraReport4BackendTests.recipients] + Self.seed)
        let app = App(try Self.open(file.path, zone: zone))
        try await app.settle()
        var random = Generator(state: 77)
        var made: [TransactionID] = []
        var primaries: [RecipientID] = [1, 2, 3, 5, 6]
        for step in 1...60 {
            let day = try #require(
                CalendarDay(
                    year: Int.random(in: 2024...2026, using: &random), month: Int.random(in: 1...6, using: &random),
                    day: Int.random(in: 1...28, using: &random)))
            let payee = primaries.randomElement(using: &random) ?? 1
            let chosen = made.randomElement(using: &random)
            switch (Int.random(in: 0...10, using: &random), chosen) {
            case (0...3, _), (_, nil):
                let account = [1, 2, 3, 6].randomElement(using: &random) ?? 1
                let currency = [1: "EUR", 2: "EUR", 3: "USD", 6: "JPY"][account] ?? "EUR"
                let units = Int.random(in: 1...99_999, using: &random)
                made.append(
                    try await app.transactions.createTransaction(
                        OpenAPI.TransactionCreate(
                            transactionDate: day, accountId: AccountID(rawValue: account), recipientId: payee,
                            memo: "Step \(step)", amount: Decimal(sign: step % 3 == 0 ? .plus : .minus, exponent: -2, significand: Decimal(units)),
                            currency: CurrencyCode(rawValue: currency),
                            categoryId: step % 4 == 0 ? 71 : nil, allowDuplicate: true)
                    ).id)
            case (4, let id?):
                var patch = TransactionPatch()
                patch.transactionDate = "\(day)"
                patch.amount = Decimal(-step) / 4
                patch.categoryId = .some(step % 2 == 0 ? nil : 75)
                _ = try await app.transactions.updateTransaction(id: id, patch: patch)
            case (5, let id?):
                let before = try await Self.contents(app.database)
                let restore = try await app.transactions.deleteTransaction(id: id)
                if step % 2 == 0 {
                    made.removeAll { $0 == id }
                } else {
                    try await restore()
                    let changed = Self.difference(before, try await Self.contents(app.database))
                    #expect(changed.isEmpty, "step \(step): \(changed.prefix(4))")
                }
            case (6, let id?):
                _ = try await app.transactions.bulkUpdate(.ids([id]), fields: BulkUpdateFields(isActive: step % 2 == 0))
            case (7, let id?):
                if try await app.splits.splits(transactionId: id).isEmpty {
                    try await app.splits.createSplits(
                        transactionId: id, shares: [SplitShare(recipientId: 2, amount: 0.01, note: nil)])
                }
            case (8, _):
                if primaries.contains(5) {
                    _ = try await app.payees.mergePayees(primaryId: 3, aliasIds: [5])
                    primaries.removeAll { $0 == 5 }
                } else {
                    try await app.payees.unmergePayee(id: 5)
                    primaries.append(5)
                }
            case (9, let id?):
                _ = try await app.transactions.bulkTag(ids: [id], add: ["tag1"], remove: ["tag2"])
            default:
                let before = try await Self.contents(app.database, without: ["import_batches", "import_staging_rows"])
                let text = "Date,Bank Account,Recipient,Memo,Amount,Currency\n\(day),MAIN,Seeded,Import \(step),-3.21,EUR\n"
                let outcome = try await app.imports.importStream(
                    file: ImportFile(name: "bank.csv", data: Data(text.utf8)), bankName: "vision") { _ in }
                let batch = try #require(try await app.imports.importBatches(limit: 200, offset: 0)
                    .items.max { (Int($0.id.rawValue) ?? 0) < (Int($1.id.rawValue) ?? 0) })
                if case .reviewRequired(let id) = outcome {
                    _ = try await app.imports.commitImportBatch(batchId: ImportBatchID(numeric: id))
                }
                if step % 2 == 0 {
                    #expect(try await app.imports.rollbackImportBatch(id: batch.id) == 1)
                    let changed = Self.difference(
                        before, try await Self.contents(app.database, without: ["import_batches", "import_staging_rows"]))
                    #expect(changed.isEmpty, "step \(step): \(changed.prefix(4))")
                }
            }
            guard step % 20 == 0 else { continue }
            if step % 40 == 0 { try await app.settle() }
            try await Self.checkRules(app, "\(zone) step \(step)")
        }
    }

    static func checkRules(_ app: App, _ step: String) async throws {
        let (model, day, owed) = try await app.database.run { session in
            let owed = try session.rows(
                """
                SELECT s.amount AS amount, COALESCE((SELECT dec_sum(amount) FROM split_payments WHERE split_id = s.id), '0') AS paid,
                       t.currency FROM transaction_splits s JOIN transactions t ON t.id = s.transaction_id
                 WHERE s.is_settled = 0
                """
            ).map { (try $0.text("currency"), try $0.text("amount"), try $0.text("paid")) }
            return (try Model(session), session.today(), owed)
        }
        let expected = model.balances(on: day)
        for account in try await app.accounts.accounts(active: "all") {
            let id = account.id.rawValue
            let parts = Dictionary(
                uniqueKeysWithValues: (account.balanceParts ?? []).map { ($0.currency.rawValue, $0.balance) })
            #expect(parts == expected[id] ?? [:], "\(step): account \(id)")
            let ledger = try await app.accounts.ledger(accountId: account.id, offset: 0, limit: 2000).rows
            for (partition, balance) in expected[id] ?? [:] {
                let newest = ledger.first { $0.date <= day && $0.currency.rawValue == partition }
                #expect(newest?.runningBalance == balance, "\(step): account \(id) \(partition)")
            }
        }
        let query = try BugSweepStatisticsTests.query(today)
        for months in [
            try await app.home.statisticsMonthly(query).months,
            try await app.home.homeMonthly(currency: .eur, exclusions: InsightExclusions()).months,
        ] {
            for month in months {
                let flow = model.flows("EUR", from: "\(month.id)-01", to: "\(month.id)-31")
                #expect(close(month.net_amount, flow.reduce(0) { $0 + $1.value }), "\(step): \(month.id)")
                #expect(month.transaction_count == flow.count, "\(step): \(month.id)")
            }
        }
        let debts = try await app.splits.owedSummary(currency: .eur).items
        let remaining = owed.reduce(Decimal(0)) { sum, part in
            sum + model.convert(
                (Decimal(string: part.1) ?? 0) - (Decimal(string: part.2) ?? 0), part.0, on: "9999", to: "EUR")
        }
        #expect(close(debts.reduce(0) { $0 + $1.remaining }, remaining), "\(step)")
    }
}

import Foundation
import Synchronization
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The backend shortcuts of the November and December 2026 performance lists give the answers
/// of the plain code they replaced, on inputs the recorded corpora leave out.
@Suite struct BackendOptimisationTests {
    typealias R4 = AstraReport4BackendTests

    /// A migrated database with the seed, read at noon UTC of `today`.
    private static func database(_ seed: [String], today: String) throws -> BackendDatabase {
        let file = try ParityTests.migratedDatabase(seed: seed)
        let now = Int64(PriceHistory.noon(today))
        return BackendDatabase(
            path: file.path, time: ParityTests.recorderTime, wall: { SQLTimestamps.Instant(ms: now) })
    }

    // MARK: - The prepared forecast

    private static let forecastSeed =
        [R4.recipients, R4.account(1)]
        + (0..<150).map { day in
            R4.transaction(id: day + 1, date: ForecastTestDays.day(day), amount: day % 7 == 0 ? "210" : "-\(10 + day % 13)")
        }

    /// A forecast whose simulation runs between two reads is the one a single read works out, also
    /// when a row arrives during the simulation.
    @Test(arguments: [false, true])
    func theForecastSimulatesBetweenItsReads(aRowArrives: Bool) async throws {
        let database = try Self.database(Self.forecastSeed, today: ForecastTestDays.day(149))
        let reads = Mutex(0)
        let month = CashflowForecast.MonthOptions(historyMonths: 12)
        let rolling = CashflowForecast.RollingOptions(historyMonths: 12, includeBacktest: true)
        let caches = BackendResponseCaches()
        let read: @Sendable (@Sendable (BackendSession) throws -> [WireObject]) async throws -> [WireObject] = { body in
            defer { reads.withLock { $0 += 1 } }
            if aRowArrives, reads.withLock({ $0 == 1 }) {
                let row = R4.transaction(id: 900, date: ForecastTestDays.day(148), amount: "-75")
                _ = try await database.run { session in try session.write(row, []) }
            }
            return try await database.read(body)
        }
        let shown = try await ForecastSimulations.run(read) { session, simulations in
            [
                try CashflowForecast.computeMonth(session, options: month, caches: caches, simulations: simulations).payload,
                try CashflowForecast.computeRolling(
                    session, options: rolling, caches: caches, simulations: simulations),
            ]
        }
        #expect(reads.withLock { $0 } > 1)
        let single = try await database.run { session in
            [
                try CashflowForecast.computeMonth(session, options: month).payload,
                try CashflowForecast.computeRolling(session, options: rolling),
            ]
        }
        #expect(shown == single)
    }

    /// A simulation stopped with its request leaves nothing behind.
    @Test func aCancelledForecastStops() async throws {
        let database = try Self.database(Self.forecastSeed, today: ForecastTestDays.day(149))
        let caches = BackendResponseCaches()
        let home = BackendHomeService(database: database, caches: caches)
        let request = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await home.homeForecast(
                currency: .eur, exclusions: InsightExclusions(), options: InsightForecastOptions())
        }
        await #expect(throws: CancellationError.self) { try await request.value }
        #expect(caches.forecastPayload.storedKeys.isEmpty)
    }

    /// Consolidated-95 #33: after the warmup, Home's opening forecast is read from memory, and it
    /// is the one Home works out itself.
    @Test func theWarmupPreparesTheForecastHomeOpensWith() async throws {
        let today = ForecastTestDays.day(149)
        let caches = BackendResponseCaches()
        let database = try Self.database(Self.forecastSeed, today: today)
        await WarmupAdapters.warmHomeForecast(database: database, caches: caches)
        let prepared = caches.forecastPayload.storedKeys
        #expect(!prepared.isEmpty)
        let home = BackendHomeService(database: database, caches: caches)
        let exclusions = try await home.homeExclusions(scope: "dashboard")
        let shown = try await home.homeForecast(
            currency: .eur, exclusions: exclusions, options: InsightForecastOptions())
        #expect(caches.forecastPayload.storedKeys == prepared)
        let own = try await BackendHomeService(database: database, caches: BackendResponseCaches()).homeForecast(
            currency: .eur, exclusions: exclusions, options: InsightForecastOptions())
        #expect(shown == own)
    }

    private enum ForecastTestDays {
        static func day(_ offset: Int) -> String {
            (try? CalendarDays.adding(offset, to: "2026-01-02")) ?? ""
        }
    }

    /// Consolidated-95 #29: the short way for whole numbers writes what the long one wrote.
    @Test func wholeNumbersKeepTheirText() {
        let texts: [(Double, String)] = [
            (0, "0"), (-0.0, "0"), (1, "1"), (-1, "-1"), (120, "120"), (1_000_000, "1000000"),
            (9_007_199_254_740_991, "9007199254740991"), (-9_007_199_254_740_991, "-9007199254740991"),
            (9_007_199_254_740_992, "9007199254740992"), (1e20, "100000000000000000000"), (1e21, "1e+21"),
            (0.5, "0.5"), (-123.45, "-123.45"), (1.5e-7, "1.5e-7"),
        ]
        for (number, text) in texts { #expect(SQLArguments.wireText(number) == text) }
    }

    // MARK: - Prices

    private static let pricesSeed: [String] = {
        let stamp = R4.stamp
        func investment(_ id: Int) -> String {
            "(\(id), 'Holding \(id)', 'H\(id)', 'stock', 'EUR', vision_numeric('10', 18, 6), 1, 'custom', \(stamp), \(stamp))"
        }
        func price(_ investment: Int, _ date: String, _ price: String, _ source: String = "custom") -> String {
            "(\(investment), '\(date)', vision_numeric('\(price)', 18, 6), '\(source)', \(stamp), \(stamp))"
        }
        return [
            "INSERT INTO investments (id, name, symbol, asset_class, currency, current_price, is_active, price_provider,"
                + " created_at, updated_at) VALUES " + (1...4).map(investment).joined(separator: ", "),
            "INSERT INTO asset_price_history (investment_id, price_date, close_price, source, fetched_at, updated_at)"
                + " VALUES "
                + [
                    price(1, "2026-01-03", "13"), price(1, "2026-01-01", "11"), price(1, "2026-01-02", "12"),
                    price(2, "2025-12-31", "9.5"), price(4, "2026-01-01", "1"), price(4, "2026-01-02", "2", "yahoo"),
                ].joined(separator: ", "),
        ]
    }()

    /// Consolidated-95 #78: each investment's newest close, whatever the order of the rows, for
    /// repeated ids and ids without a price.
    @Test func theLatestStoredPriceIsTheNewestDay() async throws {
        let database = try Self.database(Self.pricesSeed, today: "2026-01-04")
        let latest = try await database.run { session in
            try PricesArea.latestStoredPoints(session, [2, 1, 1, 3, 99, 4])
        }
        #expect(latest.mapValues(\.price) == [1: 13, 2: 9.5, 4: 2])
        #expect(latest[1]?.timestampMs == PriceHistory.noon("2026-01-03"))
        #expect(try await database.run { session in try PricesArea.latestStoredPoints(session, []) }.isEmpty)
    }

    /// Consolidated-95 #79: the first price of an investment stays, in the order they came.
    @Test func resolvedPricesKeepTheFirstOfEachInvestment() {
        var resolved = PricesArea.Resolved()
        resolved.set(7, price: 1, source: "live")
        resolved.set(3, price: 2, source: "live")
        resolved.set(7, price: 9, source: "stored")
        #expect(resolved.entries.map(\.id) == [7, 3])
        #expect(resolved[7]?.price == 1)
        #expect(resolved[3]?.source == "live")
        #expect(resolved[4] == nil)
    }

    /// Consolidated-95 #36: the typed rules answer as the ones over JSON values, for ordered
    /// series and for the ones that need sorting, merging or dropping.
    @Test func typedPriceRulesMatchTheWireRules() throws {
        let day = PriceHistory.dayMs
        let noon = PriceHistory.noon("2026-01-05")
        let series: [[PricePoint]] = [
            [], [PricePoint(timestampMs: noon, price: 4)],
            (0..<5).map { PricePoint(timestampMs: noon + Double($0) * day - 3_000, price: Double($0) + 0.1) },
            [PricePoint(timestampMs: noon, price: 1), PricePoint(timestampMs: noon + 60_000, price: 2)],
            [PricePoint(timestampMs: noon, price: 1), PricePoint(timestampMs: noon - day, price: 2)],
            [PricePoint(timestampMs: noon, price: 0), PricePoint(timestampMs: noon + day, price: 2)],
            [PricePoint(timestampMs: .nan, price: 3), PricePoint(timestampMs: noon + day, price: -2)],
            [PricePoint(timestampMs: -0.5, price: 3), PricePoint(timestampMs: -day - 1, price: 2)],
            [PricePoint(timestampMs: -day - 1, price: 3), PricePoint(timestampMs: 0, price: 2)],
            [PricePoint(timestampMs: 253_402_300_799_999, price: 3), PricePoint(timestampMs: 253_402_300_800_000, price: 2)],
        ]
        func wire(_ points: [PricePoint]) -> WireValue {
            .array(points.map { .object(WireObject([("timestampMs", .number($0.timestampMs)), ("price", .number($0.price))])) })
        }
        for points in series {
            let normalized = try PriceHistory.normalize(points)
            #expect(normalized.map(\.jsonValue) == (try PriceHistory.normalize(wire(points))).map(\.jsonValue))
            for (from, to) in [(nil, nil), (noon - 3 * day, noon), (noon, noon + 9 * day), (.nan, .infinity)] as [(Double?, Double?)] {
                let expected = try PriceHistory.needsRefresh(
                    wire(points), from: from.map(WireValue.number), to: to.map(WireValue.number))
                #expect(PriceHistory.needsRefresh(normalized: normalized, from: from, to: to) == expected)
            }
            for other in series {
                #expect(
                    PriceHistory.changedPrices(points, other) == PriceHistory.changedPrices(wire(points), wire(other)))
            }
        }
    }

    /// Consolidated-95 #37: a series counts as stored only when every day has its row from the
    /// same source.
    @Test func aSeriesIsStoredOnlyFromItsOwnSource() async throws {
        let database = try Self.database(Self.pricesSeed, today: "2026-01-04")
        try await database.run { session in
            let first = try PricesArea.storedPoints(session, 1, from: nil, to: nil)
            #expect(first.map(\.price) == [11, 12, 13])
            #expect(try PricesArea.isStored(session, 1, first, source: "custom"))
            #expect(try PricesArea.isStored(session, 1, Array(first.dropFirst()), source: "custom"))
            #expect(try !PricesArea.isStored(session, 1, first, source: "yahoo"))
            #expect(try !PricesArea.isStored(session, 1, [], source: "custom"))
            let mixed = try PricesArea.storedPoints(session, 4, from: nil, to: nil)
            #expect(try !PricesArea.isStored(session, 4, mixed, source: "custom"))
            let extra = first + [PricePoint(timestampMs: PriceHistory.noon("2026-01-04"), price: 14)]
            #expect(try !PricesArea.isStored(session, 1, extra, source: "custom"))
        }
    }

    // MARK: - Planned payments

    private static func plan(
        _ id: Int, _ date: String, _ amount: String, currency: String = "EUR", pattern: String? = nil,
        maximum: Int? = nil, recipient: Int = 1
    ) -> String {
        "INSERT INTO planned_transactions (id, planned_date, amount, currency, recipient_id, is_recurring,"
            + " recurrence_pattern, max_occurrences, is_executed, is_active, created_at, updated_at) VALUES (\(id),"
            + " '\(date)', vision_numeric('\(amount)', 18, 4), '\(currency)', \(recipient), \(pattern == nil ? 0 : 1),"
            + " \(pattern.map { "'\($0)'" } ?? "NULL"), \(maximum.map(String.init) ?? "NULL"), 0, 1,"
            + " \(R4.stamp), \(R4.stamp))"
    }

    /// Consolidated-95 #80 and #81: the month and the eight-day strip count the same payments
    /// whichever of the two ends first, and a payment without a rate stays counted as such.
    @Test(arguments: [("2026-01-05", -276.0), ("2026-01-28", -46.0)])
    func plannedTotalsCountBothWindows(today: String, restOutgoing: Double) async throws {
        let database = try Self.database(
            [
                R4.recipients,
                // Overdue and daily: every remaining day of either window.
                Self.plan(1, "2023-01-01", "-10", pattern: "daily"),
                // Three left, from today on.
                Self.plan(2, today, "-2", pattern: "daily", maximum: 3),
                Self.plan(3, today, "100"),
                Self.plan(4, today, "-7", currency: "JPY"),
            ], today: today)
        let data = try await database.run { session in try PlannedArea.totals(session, currency: "EUR").data }
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(data)) as? [String: Any])
        func number(_ object: Any?, _ key: String) -> Double? {
            ((object as? [String: Any])?[key] as? NSNumber)?.doubleValue
        }
        #expect(number(object["rest_of_month"], "outgoing") == restOutgoing)
        #expect(number(object["rest_of_month"], "incoming") == 100)
        #expect(number(object["rest_of_month"], "unconverted_count") == 1)
        #expect(number(object["next_days_total"], "outgoing") == -86)
        #expect(number(object["next_days_total"], "incoming") == 100)
        #expect(number(object["next_days_total"], "unconverted_count") == 1)
        let days = try #require(object["next_days"] as? [[String: Any]])
        #expect(days.map { number($0, "outgoing") } == [-12, -12, -12, -10, -10, -10, -10, -10])
        #expect(days.map { number($0, "unconverted_count") } == [1, 0, 0, 0, 0, 0, 0, 0])
    }

    /// Consolidated-95 #83: suggestions keep to the plan's recipient and currency, newest first.
    @Test func matchSuggestionsKeepToOneRecipientAndCurrency() async throws {
        let stamp = R4.stamp
        func transaction(_ id: Int, _ date: String, currency: String = "EUR", recipient: Int = 1) -> String {
            "INSERT INTO transactions (id, date, amount, currency, recipient_id, account_id, is_active, created_at,"
                + " updated_at) VALUES (\(id), '\(date)', vision_numeric('-50', 18, 4), '\(currency)', \(recipient), 1, 1,"
                + " \(stamp), \(stamp))"
        }
        let database = try Self.database(
            [
                R4.recipients, R4.account(1),
                Self.plan(1, "2026-01-05", "-50"), Self.plan(2, "2026-01-05", "-50", currency: "USD"),
                Self.plan(3, "2026-01-05", "-50", currency: "GBP"),
                transaction(1, "2026-01-04"), transaction(2, "2026-01-05"), transaction(3, "2026-01-05", currency: "USD"),
                transaction(4, "2026-01-05", recipient: 2),
            ], today: "2026-01-06")
        let data = try await database.run { session in try PlannedArea.matchSuggestions(session).data }
        let object = try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(data)) as? [String: Any])
        let items = try #require(object["items"] as? [[String: Any]])
        let matches = Dictionary(
            uniqueKeysWithValues: items.map { item in
                (
                    (item["planned"] as? [String: Any])?["id"] as? Int ?? 0,
                    (item["candidates"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? Int }
                )
            })
        #expect(matches == [1: [2, 1], 2: [3]])
    }

    /// Consolidated-95 #84: a transaction links to its one plan near the date, and to none when
    /// two fit.
    @Test(arguments: [(["2026-01-01"], 1), (["2026-01-10"], 1), (["2026-01-11"], nil), (["2026-01-01", "2026-01-10"], nil)])
    func automaticLinkingNeedsOnePlan(dates: [String], expected: Int?) async throws {
        let plans = dates.enumerated().map { Self.plan($0.offset + 1, $0.element, "-50") }
        let database = try Self.database(
            [R4.recipients, R4.account(1), R4.transaction(id: 1, date: "2026-01-05", amount: "-50")] + plans,
            today: "2026-01-06")
        let linked = try await database.run { session in
            try PlannedArea.autoLink(
                session, transaction: TransactionID(rawValue: 1), fields: WireObject([("amount", .number(-50))]),
                txDate: "2026-01-05", accountId: 1)
        }
        #expect(linked == expected)
    }

    // MARK: - Recurring patterns, deductions and monitoring

    /// Consolidated-95 #85: the changes come from the last four rows by date, then id, whatever
    /// order they arrive in; a row without a readable date comes last.
    @Test func amountChangesReadTheLastFourRows() {
        func row(_ id: Int, _ date: String?, _ amount: String) -> InfoArea.Candidate {
            InfoArea.Candidate(
                id: id, date: date, amountText: amount, currency: "EUR", accountId: nil, bankAccount: nil,
                recipientId: RecipientID(rawValue: 1), recipientName: nil, effectiveCategoryId: nil, categoryName: nil)
        }
        let rows = [
            row(1, "2025-01-01", "-10"), row(2, "2025-02-01", "-20"), row(3, "2025-03-01", "-30"),
            row(4, "2025-04-01", "-40"), row(5, "2025-04-01", "-50"), row(6, "2025-05-01", "-60"),
        ]
        let expected = [30.0, 40, 50]
        for shift in rows.indices {
            let shuffled = Array(rows[shift...] + rows[..<shift])
            for order in [shuffled, shuffled.reversed()] {
                let changes = InfoArea.detectAmountChanges(order)
                #expect(changes.map(\.previousAmount) == expected)
                #expect(changes.map(\.newAmount) == [40, 50, 60])
            }
        }
        #expect(InfoArea.detectAmountChanges([rows[1], rows[0]]).map(\.newAmount) == [20])
        #expect(InfoArea.detectAmountChanges([row(9, nil, "-5"), rows[0]]).map(\.newAmount) == [5])
        #expect(InfoArea.detectAmountChanges([rows[0]]).isEmpty)
    }

    // MARK: - Net worth, pivots and the monthly summary

    private static func json(_ value: JSONValue) throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: JSONEncoder().encode(value)) as? [String: Any])
    }

    /// Consolidated-95 #1: the chart and the table pages share one history until a write.
    @Test func netWorthPagesShareOneHistoryUntilAWrite() async throws {
        let live = try R4.Live([
            R4.recipients, R4.account(1), R4.transaction(id: 1, date: "2026-01-05", amount: "100"),
            R4.transaction(id: 2, date: "2026-01-07", amount: "-30"),
        ])
        let caches = BackendResponseCaches()
        let page = PageParams(limit: IntegralDouble(value: 2), offset: IntegralDouble(value: 0))
        func answer(_ page: PageParams?, cached: Bool) async throws -> JSONValue {
            try await live.database.run { session in
                try InfoFiguresArea.netWorth(session, target: "EUR", page: page, caches: cached ? caches : nil).data
            }
        }
        #expect(try await answer(nil, cached: true) == answer(nil, cached: false))
        #expect(try await answer(page, cached: true) == answer(page, cached: false))
        let before = try await answer(page, cached: true)
        _ = try await live.send(.delete, "/api/transactions/2")
        #expect(try await answer(page, cached: true) == answer(page, cached: false))
        #expect(try await answer(page, cached: true) != before)
    }

    /// An analysis reads its data in the session and runs its statement after it: a write in between
    /// does not wait and does not show, and Cancel still reaches the statement.
    @Test func anAnalysisStatementRunsOutsideTheSession() async throws {
        let database = try Self.database(
            [R4.recipients, R4.account(1)]
                + (1...3).map { R4.transaction(id: $0, date: "2026-01-0\($0)", amount: "-\($0).50") },
            today: "2026-01-10")
        let id = "0f8fad5b-d9cb-469f-a165-70867728950e"
        func prepare() async throws -> AnalysisExecutor.Prepared {
            try await database.run { session in
                try AnalysisExecutor.prepare(
                    session,
                    .init(
                        requestId: id,
                        sql: "SELECT transaction_id, transaction_date, amount, is_active"
                            + " FROM vision_analysis.transactions_v2 ORDER BY transaction_id",
                        datasetIds: ["transactions"]))
            }
        }
        let run = try await prepare()
        try await database.run { _ = try $0.write("DELETE FROM transactions WHERE id = 3") }
        let rows = try run()["rows"]?.arrayValue?.compactMap(\.objectValue) ?? []
        #expect(rows.map { $0["transaction_date"]?.stringValue } == ["2026-01-01", "2026-01-02", "2026-01-03"])
        #expect(rows.first?["amount"] == .string("-1.5000") && rows.first?["is_active"] == .bool(true))

        do {
            let cancelled = try await prepare()
            #expect(AnalysisExecutor.cancel(id).cancelled)
            #expect(throws: AnalysisExecutor.Failure.self) { try cancelled() }
        }
        _ = try await prepare()
    }

    /// A CSV cell keeps the rules of the shared csv utility: a number is safe, another cell that
    /// could be a formula gets a quote mark, and separators are quoted.
    @Test(arguments: [
        ("", ""), ("-12.50", "-12.50"), ("7", "7"), ("0.1", "0.1"), ("-", "'-"), ("-.5", "'-.5"), ("5.", "5."),
        (".", "."), ("1.2.3", "1.2.3"), ("-1.2.3", "'-1.2.3"), ("--1", "'--1"), ("1-2", "1-2"), ("+1", "'+1"),
        ("=A1", "'=A1"), ("  @x", "'  @x"), ("\u{A0}=x", "'\u{A0}=x"), ("a,b", "\"a,b\""), ("1,5", "\"1,5\""),
        ("say \"hi\"", "\"say \"\"hi\"\"\""), ("=\"x\"", "\"'=\"\"x\"\"\""), ("two\nlines", "\"two\nlines\""),
        ("a\r\nb", "\"a\r\nb\""), ("é,ß", "\"é,ß\""), ("١٢", "١٢"), ("-١", "'-١"), ("\tx", "'\tx"),
    ])
    func aCsvCellIsEscaped(value: String, cell: String) {
        #expect(TransactionExportArea.escape(value) == cell)
    }

    /// Consolidated-95 #3: every level of a financial pivot answers as its own run over the source.
    @Test func financialPivotLevelsMatchSeparateRuns() async throws {
        let stamp = R4.stamp
        func rate(_ currency: String, _ date: String, _ rate: String) -> String {
            "INSERT INTO exchange_rates (currency_code, rate_to_eur, rate_date, is_latest, updated_at) VALUES"
                + " ('\(currency)', vision_numeric('\(rate)', 20, 10), '\(date)', 0, \(stamp))"
        }
        let database = try Self.database(
            [
                rate("USD", "2026-01-01", "0.9"), rate("USD", "2026-01-02", "0.8"), rate("GBP", "2026-01-01", "1.2"),
                rate("GBP", "2026-01-02", "1.1"), rate("JPY", "2026-01-02", "0.006"),
            ], today: "2026-01-03")
        let measure = "avg_rate_to_eur"
        @Sendable func plan(_ groups: [String]) -> WireObject {
            WireObject([
                ("version", .int(1)), ("datasetId", .string("fx-history")),
                ("fields", .array(groups.map(WireValue.string))), ("groups", .array(groups.map(WireValue.string))),
                ("measures", .array([.string(measure)])), ("orderBy", .array([])), ("limit", .int(1000)),
                (
                    "filters",
                    .array([
                        .object(WireObject([
                            ("fieldId", .string("currency")), ("operator", .string("neq")), ("value", .string("JPY")),
                        ]))
                    ])
                ),
            ])
        }
        try await database.run { session in
            let result = try AnalysisPivot.execute(
                session, plan: plan([]),
                config: WireObject([
                    ("rows", .array([.string("date")])), ("columns", .array([])), ("values", .array([.string(measure)])),
                ]), requestId: "0f8fad5b-d9cb-469f-a165-70867728950e")
            let levels = result["levels"]?.arrayValue ?? []
            #expect(levels.count == 2)
            for level in levels {
                let groups = level.objectValue?["groups"]?.arrayValue?.compactMap(\.stringValue) ?? []
                let alone = try AnalysisFinancialDatasets.execute(
                    session, plan: plan(groups), requestId: "0f8fad5b-d9cb-469f-a165-70867728950e-0-0", offset: 0,
                    limit: 1000)
                let rows = (level.objectValue?["rows"]?.arrayValue ?? []).compactMap(\.objectValue)
                let expected = (alone["rows"]?.arrayValue ?? []).compactMap(\.objectValue)
                #expect(rows.count == expected.count && !rows.isEmpty)
                for (row, other) in zip(rows, expected) {
                    #expect(row[measure] == other[measure])
                    #expect(groups.allSatisfy { row[$0] == other[$0] })
                }
            }
        }
    }

    /// Consolidated-95 #45: the six-month summary leaves out older and future rows as before.
    @Test func theMonthlySummaryKeepsItsSixMonths() async throws {
        let dates = ["2024-12-31", "2025-07-31", "2025-08-01", "2025-12-31", "2026-01-31", "2026-02-01"]
        let database = try Self.database(
            [R4.recipients, R4.account(1)]
                + dates.enumerated().map { R4.transaction(id: $0.offset + 1, date: $0.element, amount: "-10") },
            today: "2026-01-15")
        // The account scope takes the live query.
        let data = try await database.run { session in
            try AggregationsArea.monthlySummaryData(
                session, target: "EUR", excludedCategoryIds: [], excludedRecipientIds: [], startDate: nil, endDate: nil,
                allTime: false, accountIds: [1])
        }
        #expect(data.months.map(\.transactionCount) == [1, 0, 0, 0, 1, 1])
    }

    /// The Statistics screen's two payee answers share one read, and a new row reaches both.
    @Test func thePayeeAnswersShareOneReadUntilAWrite() async throws {
        let rows = [("2025-05-02", "-40"), ("2026-02-03", "-10"), ("2026-03-04", "-25")]
        let database = try Self.database(
            [R4.recipients, R4.account(1)]
                + rows.enumerated().map { R4.transaction(id: $0.offset + 1, date: $0.element.0, amount: $0.element.1) },
            today: "2026-03-15")
        try await database.run { session in
            let caches = BackendResponseCaches()
            func answers(
                _ caches: BackendResponseCaches?
            ) throws -> (insights: StatisticsRecipientInsights, years: StatisticsRecipientYears) {
                (
                    try AggregationsArea.recipientInsightsData(
                        session, target: "EUR", excludedCategoryIds: [], excludedRecipientIds: [], startDate: nil,
                        endDate: nil, caches: caches).value,
                    try AggregationsArea.recipientByYear(
                        session, target: "EUR", excludedCategoryIds: [], excludedRecipientIds: [], startDate: nil,
                        endDate: nil, caches: caches).value.data
                )
            }
            for write in [nil, R4.transaction(id: 9, date: "2025-06-01", amount: "-100")] {
                if let write { _ = try session.write(write, []) }
                let shared = try answers(caches)
                let separate = try answers(nil)
                #expect(shared == separate)
                #expect(shared.insights.topMerchants.first?.totalSpend == (write == nil ? 75 : 175))
                #expect(shared.years.recipientsByYear["2025"]?.first?.totalSpend == (write == nil ? 40 : 140))
            }
            #expect(caches.recipientStatistics.storedKeys.count == 1)
        }
    }

    /// Consolidated-95 #53: the month comparison reads the same days as before: this month so far
    /// (and later rows), and last month up to the same day.
    @Test(arguments: [("2026-03-31", 40.0, 30.0), ("2026-03-15", 40.0, 10.0)])
    func theMerchantComparisonKeepsItsWindows(today: String, current: Double, previous: Double) async throws {
        let rows = [
            ("2026-01-31", "-1"), ("2026-02-01", "-10"), ("2026-02-28", "-20"), ("2026-03-01", "-15"), ("2026-03-31", "-25"),
        ]
        let database = try Self.database(
            [R4.recipients, R4.account(1)]
                + rows.enumerated().map { R4.transaction(id: $0.offset + 1, date: $0.element.0, amount: $0.element.1) },
            today: today)
        let data = try await database.run { session in
            try AggregationsArea.recipientInsightsData(
                session, target: "EUR", excludedCategoryIds: [], excludedRecipientIds: [], startDate: nil, endDate: nil).value
        }
        #expect(data.monthOverMonth.first?.currentSpend == Decimal(current))
        #expect(data.monthOverMonth.first?.previousSpend == Decimal(previous))
    }

    // MARK: - Research documents

    /// Consolidated-95 #65: the compiled chain cleans as before: nested markup, entities in order,
    /// and characters outside the basic plane.
    @Test func htmlCleaningKeepsItsChain() {
        let html = "<style a>p{}</STYLE><P>caf\u{E9} &amp;lt; \u{1F600}&nbsp;x</P><br/>1 &LT; 2 &gt; 0<script>if(a<b){}</script>$1\\n<h2>T</h2>"
        #expect(AiResearchIngest.cleanHtml(html) == "  caf\u{E9} &lt; \u{1F600} x\n\n1 < 2 > 0 $1\\n T\n")
        #expect(AiResearchIngest.cleanHtml("") == "")
    }

    /// Consolidated-95 #10 and #11: a repeated upload answers the stored document, a changed one
    /// makes another, and the keyword search still finds the passages of both.
    @Test func aRepeatedResearchUploadAnswersTheStoredDocument() async throws {
        let database = try Self.database([], today: "2026-01-05")
        let stack = AiChatStack(fetcher: ParityTests.StubFetcher(stubs: [:]))
        func upload(_ text: String, source: String = " Notes ") async throws -> SQLRow {
            try await AiResearchIngest.ingest(
                database, stack: stack, title: "Notes", sourceName: source, mediaType: "text/plain",
                buffer: Data(text.utf8))
        }
        let first = try await upload("Solar output rose in spring.")
        let again = try await upload("Solar output rose in spring.")
        #expect(try again.text("id") == first.text("id"))
        let changed = try await upload("Solar output fell in autumn.")
        #expect(try changed.text("id") != first.text("id"))
        let found = try await database.run { session in
            try AiResearchDocuments.keywordSearch(session, search: "solar", limit: 5)
        }
        #expect(found.count == 2)
        #expect(found.allSatisfy { $0.score > 0 && $0.passage.embeddingVector == nil })
    }

    /// Consolidated-95 #9: a match and a rank of the same or of alternating documents read the
    /// right document.
    @Test func fullTextCallsReadTheirOwnDocument() throws {
        let documents = ["red blue red", "blue green", "red", "", "caf\u{E9} red", "cafe\u{301} red"]
        for query in ["red", "blue -green", "caf\u{E9}", "\"blue red\""] {
            let parsed = try SQLFullText.websearchToTsquery(query)
            for document in documents {
                let vector = SQLFullText.toTsvector(document)
                #expect(try SQLFullText.match(document, query) == SQLFullText.tsMatch(vector, parsed))
                #expect(try SQLFullText.rank(document, query) == SQLFullText.tsRankCd(vector, parsed))
            }
        }
    }

    // MARK: - Counts, transfers and the bulk checks

    /// Consolidated-95 #13 and #69: the count alone is the list's total, and the AI tools' page is
    /// the list's page.
    @Test func countsAndPagesMatchTheTransactionList() async throws {
        let database = try Self.database(
            [
                R4.recipients, R4.account(1), R4.transaction(id: 1, date: "2026-01-05", amount: "-10"),
                R4.transaction(id: 2, date: "2026-01-06", amount: "-20"),
                R4.transaction(id: 3, date: "2026-01-07", amount: "-30", active: false),
                "INSERT INTO categories (id, general, detail, name, path_name, updated_at) VALUES"
                    + " (1, 'Food', 'Out', 'Out', 'Food:Out', \(R4.stamp))",
                "UPDATE transactions SET category_id = 1 WHERE id = 2",
            ], today: "2026-01-08")
        try await database.run { session in
            var query = TransactionsArea.ListQuery()
            query.filters.active = true
            query.limit = IntegralDouble(value: 1)
            let counted = try TransactionsArea.uncategorisedCount(session, query)
            #expect(counted == 1)
            query.uncategorised = true
            let listed = try TransactionsArea.uncategorisedWithCount(session, query).1
            let countedAgain = try TransactionsArea.uncategorisedCount(session, query)
            #expect(countedAgain == listed)
            query.uncategorised = false
            query.limit = IntegralDouble(value: 10)
            let page = try TransactionsArea.page(session, query).map(\.id)
            let rows = try TransactionsArea.allWithCount(session, query).0.map(\.id)
            #expect(page == rows && page.count == 2)
            let unread = try AnalysisMonitors.unreadCount(session)
            #expect(unread == 0)
        }
    }

    /// The chat tool lists only the active rows whose effective category is empty: a recipient's
    /// default category counts, as on the Transactions screen.
    @Test func theUncategorisedChatToolSkipsCategorisedRows() async throws {
        let database = try Self.database(
            [
                R4.recipients, R4.account(1), R4.transaction(id: 1, date: "2026-01-05", amount: "-10"),
                R4.transaction(id: 2, date: "2026-01-06", amount: "-20"),
                R4.transaction(id: 3, date: "2026-01-07", amount: "-30", active: false),
                R4.transaction(id: 4, date: "2026-01-08", amount: "-40"),
                "INSERT INTO categories (id, general, detail, name, path_name, updated_at) VALUES"
                    + " (1, 'Food', 'Out', 'Out', 'Food:Out', \(R4.stamp))",
                "INSERT INTO recipients (id, name, normalized_name, default_category_id, updated_at) VALUES"
                    + " (90, 'Bakery', 'bakery', 1, \(R4.stamp))",
                "UPDATE transactions SET category_id = 1 WHERE id = 2",
                "UPDATE transactions SET recipient_id = 90 WHERE id = 4",
            ], today: "2026-01-09")
        let tool = try #require(AiChatTools.tools.first { $0.name == "getUncategorisedTransactions" })
        let answer = try await tool.run(WireObject(), AiChatTools.Context(database: database))
        let rows = try #require(answer.objectValue?["data"]?.arrayValue)
        #expect(rows.map { $0.objectValue?["id"] } == [.int(1)])
        #expect(answer.objectValue?["meta"]?.objectValue?["count"] == .int(1))
    }

    /// Consolidated-95 #47: one inflow pairs; two candidates, on either side, pair with none.
    @Test func transferPairsStayMutuallyUnique() async throws {
        let database = try Self.database(
            [
                R4.recipients, R4.account(1), R4.account(2), R4.account(3),
                R4.transaction(id: 1, date: "2026-01-05", amount: "-10"),
                R4.transaction(id: 2, date: "2026-01-06", amount: "10", account: 2),
                R4.transaction(id: 3, date: "2026-01-05", amount: "-20"),
                R4.transaction(id: 4, date: "2026-01-05", amount: "20", account: 2),
                R4.transaction(id: 5, date: "2026-01-05", amount: "20", account: 3),
                R4.transaction(id: 6, date: "2026-01-05", amount: "-30"),
                R4.transaction(id: 7, date: "2026-01-05", amount: "-30", account: 3),
                R4.transaction(id: 8, date: "2026-01-05", amount: "30", account: 2),
            ], today: "2026-01-08")
        let pairs = try await database.run { session in try TransferReconciliation.uniquePairs(session, windowDays: 3) }
        #expect(pairs == [TransferReconciliation.Pair(outId: 1, inId: 2)])
    }

    /// Consolidated-95 #66: a closed account refuses the bulk change; open accounts,
    /// rows without an account and unknown ids do not.
    @Test func bulkChangesNeedOpenAccounts() async throws {
        let database = try Self.database(
            [
                R4.recipients, R4.account(1), R4.account(2),
                R4.transaction(id: 1, date: "2026-01-05", amount: "-10"),
                R4.transaction(id: 2, date: "2026-01-05", amount: "-10", account: 2),
                "UPDATE accounts SET is_active = 0 WHERE id = 2",
                "INSERT INTO transactions (id, date, amount, currency, recipient_id, account_id, is_active, created_at,"
                    + " updated_at) VALUES (4, '2026-01-05', vision_numeric('-1', 18, 4), 'EUR', 1, NULL, 1,"
                    + " \(R4.stamp), \(R4.stamp))",
            ], today: "2026-01-08")
        try await database.run { session in
            for allowed in [[], [1], [4], [1, 4, 77]] { try TransactionBulkArea.lockAccounts(session, allowed) }
            for refused in [[2], [1, 2, 4]] {
                #expect(throws: BackendHTTPError.self) { try TransactionBulkArea.lockAccounts(session, refused) }
            }
        }
    }
}

@Suite("List-74 text and digest helpers")
struct TextHelperOptimisationTests {
    /// List-74 #2: the blocks searched for case variants hold every one of them.
    @Test func casedBlocksCoverEveryCaseVariant() {
        var missed: [UInt32] = []
        for value in UInt32(0)...0x10FFFF {
            guard let scalar = Unicode.Scalar(value) else { continue }
            let changes = scalar.properties.lowercaseMapping != String(scalar) || scalar.properties.uppercaseMapping != String(scalar)
            if changes, !RecipientText.casedBlocks.contains(where: { $0.contains(value) }) { missed.append(value) }
        }
        #expect(missed.isEmpty)
    }

    /// List-74 #16: the kept pattern follows the query's pattern and escape.
    @Test func ilikeFollowsAChangingPattern() throws {
        for (value, pattern, escape, expected) in [
            ("ABC", "a%", "\\", true), ("ABC", "b%", "\\", false), ("A%C", "a!%c", "!", true), ("ABC", "a!%c", "!", false),
            ("\u{C9}", "\u{E9}", "\\", true),
        ] {
            #expect(try SQLText.ilike(value, pattern, escape: escape) == expected)
            let folded = try SQLText.foldedPattern(pattern, escape: escape)
            #expect(try SQLText.ilike(value, folded: folded) == expected)
        }
    }

    /// List-74 #47: the published FIPS 180-4 answers.
    @Test func sha256MatchesTheStandard() {
        #expect(SHA256Digest.hex([]) == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(
            SHA256Digest.hex(Array("abc".utf8)) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    }
}

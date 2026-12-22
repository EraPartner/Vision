import Foundation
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

    /// Consolidated-95 #94: the request list and its total come from one reading, most used first.
    @Test func requestMetricsKeepTheirPercentiles() {
        let metrics = AdminRequestMetrics()
        for latency: Int64 in [90, 10, 50, 30, 70] {
            metrics.record(routeKey: "GET /a", status: latency == 90 ? 500 : 200, startedMs: 0, finishedMs: latency)
        }
        metrics.record(routeKey: "GET /b", status: 200, startedMs: 0, finishedMs: 5)
        let listed = metrics.metrics()
        #expect(listed.count == 2)
        #expect(listed.first?["count"] == .int(5))
        #expect(listed.first?["p50_ms"] == .int(50))
        #expect(listed.first?["p95_ms"] == .int(90))
        #expect(listed.first?["error_rate"] == .double(20))
    }
}

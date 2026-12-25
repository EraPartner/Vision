import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// ADR-284: a monthly plan keeps its day of the month across shorter months.
@Suite struct PlannedRecurrenceDayTests {
    typealias Seed = AstraReport4BackendTests

    private static func live(on date: String, pattern: String = "monthly") throws -> Seed.Live {
        try Seed.Live([
            Seed.recipients, Seed.account(1),
            Seed.transaction(id: 1, date: "2026-01-31", amount: "-5"),
            Seed.transaction(id: 2, date: "2026-02-28", amount: "-5"),
            Seed.transaction(id: 3, date: "2026-03-31", amount: "-5"),
            "INSERT INTO planned_transactions (id, planned_date, amount, currency, recipient_id, account_id,"
                + " is_recurring, recurrence_pattern, is_active, created_at, updated_at) VALUES (1, '\(date)',"
                + " vision_numeric('-5', 18, 4), 'EUR', 1, 1, 1, '\(pattern)', 1, \(Seed.stamp), \(Seed.stamp))",
        ])
    }

    private static func next(_ live: Seed.Live) async throws -> [String?] {
        [
            try await live.text("SELECT planned_date AS v FROM planned_transactions WHERE id = 1"),
            try await live.text("SELECT CAST(recurrence_day AS TEXT) AS v FROM planned_transactions WHERE id = 1"),
        ]
    }

    @Test func aPlanFromThe31stReturnsToItAfterFebruary() async throws {
        let live = try Self.live(on: "2026-01-31")
        #expect(try await Seed.execute(live, 1, transaction: 1, on: "2026-01-31") == 200)
        #expect(try await Self.next(live) == ["2026-02-28", "31"])
        let window = try await live.database.run { session in
            try PlannedArea.commitments(session, horizonEnd: "2026-06-30")
                .map { try PlannedArea.occurrencesBetween($0, "2026-02-01", "2026-06-30").map(\.date) }
        }
        #expect(window == [["2026-02-28", "2026-03-31", "2026-04-30", "2026-05-31", "2026-06-30"]])
        #expect(try await Seed.execute(live, 1, transaction: 2, on: "2026-02-28") == 200)
        #expect(try await Self.next(live) == ["2026-03-31", nil])
        #expect(try await Seed.execute(live, 1, transaction: 3, on: "2026-03-31") == 200)
        #expect(try await Self.next(live) == ["2026-04-30", "31"])
    }

    @Test func aNewDateOrPatternForgetsTheOldDay() async throws {
        for body in [#"{"planned_date":"2026-02-27"}"#, #"{"recurrence_pattern":"quarterly"}"#] {
            let live = try Self.live(on: "2026-01-31")
            #expect(try await Seed.execute(live, 1, transaction: 1, on: "2026-01-31") == 200)
            #expect(try await live.send(.patch, "/api/planned-transactions/1", body).0 == 200)
            #expect(try await Self.next(live)[1] == nil)
        }
        // The form sends every field: an unchanged date keeps the day.
        let live = try Self.live(on: "2026-01-31")
        #expect(try await Seed.execute(live, 1, transaction: 1, on: "2026-01-31") == 200)
        let same = #"{"planned_date":"2026-02-28","recurrence_pattern":"monthly","amount":-6}"#
        #expect(try await live.send(.patch, "/api/planned-transactions/1", same).0 == 200)
        #expect(try await Self.next(live) == ["2026-02-28", "31"])
    }

    @Test func aStoredDayCountsOnlyWhileTheDateIsThatDayShortened() throws {
        #expect(try Recurrence.anchorDay("2026-02-28", stored: 31) == 31)
        #expect(try Recurrence.anchorDay("2028-02-29", stored: 30) == 30)
        #expect(try Recurrence.anchorDay("2026-02-27", stored: 31) == 27)
        #expect(try Recurrence.anchorDay("2026-03-28", stored: 31) == 28)
        #expect(try Recurrence.anchorDay("2026-02-28", stored: nil) == 28)
        #expect(try Recurrence.shortenedDay("2026-04-30", anchorDay: 31) == 31)
        #expect(try Recurrence.shortenedDay("2026-05-31", anchorDay: 31) == nil)
        #expect(try Recurrence.nextOccurrenceYmd("2026-02-28", "weekly", anchorDay: 31) == "2026-03-07")
    }
}

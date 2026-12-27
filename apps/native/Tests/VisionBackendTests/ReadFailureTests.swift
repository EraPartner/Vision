import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// A setting that could not be read is not a setting that was never made.
@Suite struct ReadFailureTests {
    typealias R4 = AstraReport4BackendTests

    static func live(_ settings: [String: String]) throws -> R4.Live {
        try R4.Live(
            [
                R4.stock,
                R4.trade(id: 1, type: "buy", date: "2025-01-05", amount: "100", units: "10", price: "10"),
                R4.trade(id: 2, type: "buy", date: "2025-02-05", amount: "200", units: "10", price: "20"),
                R4.trade(id: 3, type: "sell", date: "2025-03-05", amount: "300", units: "10", price: "30"),
            ]
                + settings.map { key, value in
                    "INSERT INTO user_settings (key, value, updated_at) VALUES"
                        + " ('\(key)', vision_jsonb('\(value)'), \(R4.stamp))"
                })
    }

    /// The portfolio summary follows the chosen cost basis: of a purchase at 10 and one at 20,
    /// a sale at 30 leaves another gain under each method.
    @Test(arguments: [("weighted_avg", 150.0), ("fifo", 200), ("lifo", 100), (nil, 150)])
    func theSummaryUsesTheChosenCostBasis(method: String?, gain: Double) async throws {
        let live = try Self.live(method.map { ["cost_basis_method": "\"\($0)\""] } ?? [:])
        let realized = try await live.database.run { session in
            try PortfolioSummaryResponse.build(session).summaries.reduce(0) { $0 + $1.realizedGain }
        }
        #expect(abs(realized - gain) < 0.001)
    }

    @Test(arguments: [(nil, true), ("{}", true), (#"{"autoClearPlannedOnMatch":false}"#, false)])
    func autoClearIsOnUnlessItWasTurnedOff(settings: String?, on: Bool) async throws {
        let live = try Self.live(settings.map { ["app_settings": $0] } ?? [:])
        #expect(try await live.database.run { try PlannedArea.isAutoClearEnabled($0) } == on)
    }

    @Test func aFailedReadIsNotTheDefault() async throws {
        let live = try Self.live([:])
        try await live.database.run { _ = try $0.write("ALTER TABLE user_settings RENAME TO moved") }
        await #expect(throws: DatabaseError.self) {
            try await live.database.run { try PortfolioSummaryService.costBasisMethod($0) }
        }
        await #expect(throws: DatabaseError.self) {
            try await live.database.run { try PlannedArea.isAutoClearEnabled($0) }
        }
    }
}

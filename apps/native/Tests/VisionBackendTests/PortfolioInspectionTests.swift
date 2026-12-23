import Foundation
import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

@Suite struct PortfolioInspectionTests {
    @Test func remainingUnitsFollowWeightedSalesAndExcludeFutureTrades() async throws {
        typealias Seed = AstraReport4BackendTests
        let live = try Seed.Live([
            Seed.stock,
            Seed.trade(id: 1, type: "buy", date: "2025-01-02", amount: "100", units: "10", price: "10"),
            Seed.trade(id: 2, type: "buy", date: "2025-01-03", amount: "400", units: "20", price: "20"),
            Seed.trade(id: 3, type: "sell", date: "2025-02-01", amount: "300", units: "15", price: "20"),
            Seed.trade(id: 4, type: "buy", date: "2099-01-02", amount: "100", units: "10", price: "10"),
        ])
        let service = BackendPortfolioService(dependencies: InProcessBackend.AppDependencies(database: live.database))
        let lots = try await service.portfolioOpenLots(id: InvestmentID(1))
        #expect(lots == [
            PortfolioOpenLot(accountId: nil, acquiredDate: "2025-01-02", units: 5),
            PortfolioOpenLot(accountId: nil, acquiredDate: "2025-01-03", units: 10),
        ])
        let unrelated = try await service.portfolioOpenLots(id: InvestmentID(2))
        #expect(unrelated == [])
    }
}

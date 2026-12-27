import Foundation

@MainActor
public struct StatisticsScreens: Sendable {
    public let model: StatisticsModel
    public let saved: SavedChartsModel
    public let digest: StatisticsDigestModel
    public init(model: StatisticsModel, saved: SavedChartsModel, digest: StatisticsDigestModel) {
        self.model = model
        self.saved = saved
        self.digest = digest
    }
}

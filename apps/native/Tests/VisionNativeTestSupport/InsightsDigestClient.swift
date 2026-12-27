import Foundation
public import VisionNativeCore

extension APIClient: StatisticsDigestService {
    public func statisticsDigest() async throws -> StatisticsDigest {
        try await send(
            InsightRequest<OpenAPIOperations.GetInsightsDigest, StatisticsDigest>(
                OpenAPIOperations.GetInsightsDigest(), query: []))
    }
    public func dismissStatisticsInsight(_ body: JSONValue) async throws {
        _ = try await send(OpenAPIOperations.DismissInsight(body: .unknown(body)))
    }
}

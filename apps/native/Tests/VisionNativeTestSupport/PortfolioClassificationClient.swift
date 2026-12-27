import Foundation
public import VisionNativeCore

extension APIClient: PortfolioClassificationService {
    public func portfolioClassifications() async throws -> OpenAPI.PortfolioExposureClassifications {
        try await send(OpenAPIOperations.GetPortfolioExposureClassifications())
    }
    public func portfolioSaveClassifications(_ changes: PortfolioClassificationChanges) async throws
        -> OpenAPI.PortfolioExposureClassifications
    {
        try await send(OpenAPIOperations.SavePortfolioExposureClassifications(body: changes.body))
    }
}

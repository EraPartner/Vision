import Foundation
public import VisionNativeCore

extension APIClient: ForecastService {
    public func researchPortfolioForecast(_ input: TaxValue) async throws -> ResearchSnapshot<ResearchForecastData> {
        let response = try await sendWithMeta(
            ResearchRequest<OpenAPIOperations.ResearchPortfolioForecast, ResearchForecastData>(
                OpenAPIOperations.ResearchPortfolioForecast.self, body: ResearchForecastWire.body(input)))
        return .init(data: response.data, meta: .init(raw: response.meta))
    }
}

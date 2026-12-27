import Foundation

/// Forecast-specific additions leave existing ResearchService implementations unchanged.
public protocol ForecastService: ResearchService {
    func researchPortfolioForecast(_ input: TaxValue) async throws -> ResearchSnapshot<ResearchForecastData>
}
public enum ResearchForecastWire: Sendable {
    /// The same camel-to-snake mapping as lib/api/research.getPortfolioForecast.
    public static func body(_ input: TaxValue) -> TaxValue {
        let keys = [
            "horizonMonths": "horizon_months", "monthlyContribution": "monthly_contribution",
            "monthlyContributionSchedule": "monthly_contribution_schedule", "paths": "paths",
            "forwardBlend": "forward_blend", "method": "method", "targetValue": "target_value",
            "goalMonth": "goal_month", "currency": "currency", "seed": "seed",
        ]
        return .object(
            Dictionary(uniqueKeysWithValues: keys.compactMap { source, target in input[source].map { (target, $0) } }))
    }
}

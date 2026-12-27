import Foundation

/// The shared TypeScript engine owns every calculation, including per-partner assessment.
public protocol TaxComputationService: Sendable {
    func computeTax(household: OpenAPI.BelgianTaxHouseholdInput) async throws -> OpenAPI.BelgianTaxComputation
    func taxOverview(year: Int?) async throws -> OpenAPI.BelgianTaxOverview
}

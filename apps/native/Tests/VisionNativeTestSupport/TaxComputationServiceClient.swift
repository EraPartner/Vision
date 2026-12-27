import Foundation
public import VisionNativeCore

extension APIClient: TaxComputationService {
    public func taxOverview(year: Int? = nil) async throws -> OpenAPI.BelgianTaxOverview {
        try await send(OpenAPIOperations.GetBelgianTaxOverview(year: year))
    }
    public func computeTax(household: OpenAPI.BelgianTaxHouseholdInput) async throws -> OpenAPI.BelgianTaxComputation {
        try await send(OpenAPIOperations.ComputeBelgianTax(body: .init(household: household)))
    }
}

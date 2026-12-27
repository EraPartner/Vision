import Foundation

public protocol TaxDeductionsService: Sendable {
    func deductionCandidates(year: Int) async throws -> TaxDeductionCandidates
}

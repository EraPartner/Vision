import Foundation

/// The onboarding flow's service: the bank list, the starter categories and the first import.
public protocol NativeOnboardingService: Sendable {
    func onboardingAdapters() async throws -> [ImportAdapter]
    func onboardingCreateCategory(_ category: NativeOnboardingCategory) async throws
    func onboardingImport(file: ImportFile, bank: String) async throws -> NativeOnboardingImportReceipt
}
/// Reuses the existing import outcome decoder and preserves the nonstreaming review counts.
public struct NativeOnboardingImportReceipt: Decodable, Sendable, Equatable {
    public let outcome: ImportOutcome
    public let reviewRows: Int
    public init(outcome: ImportOutcome, reviewRows: Int = 0) {
        self.outcome = outcome
        self.reviewRows = reviewRows
    }
    public init(from decoder: any Decoder) throws {
        outcome = try ImportCsvResponse(from: decoder).outcome
        let raw = try TaxValue(from: decoder)
        let counts = raw["match_source_counts"]?.objectValue ?? [:]
        var rows = 0
        for value in counts.values {
            if value == .null { continue }
            guard let count = NativeOnboardingDraft.safeCount(value), rows <= 9_007_199_254_740_991 - count else {
                throw APIError.invalidRequest("Invalid onboarding import count")
            }
            rows += count
        }
        reviewRows = rows
    }
}

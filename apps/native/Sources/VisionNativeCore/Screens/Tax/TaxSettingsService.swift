import Foundation

public protocol TaxSettingsService: Sendable {
    func saveTaxSettings(_ patch: TaxSettingsPatch) async throws
}

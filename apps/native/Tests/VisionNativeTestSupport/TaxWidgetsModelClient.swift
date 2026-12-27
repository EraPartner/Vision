import Foundation
public import VisionNativeCore

extension APIClient: TaxWidgetSettingsService {
    public func readTaxWidgets() async throws -> OpenAPI.Setting {
        try await send(OpenAPIOperations.GetSetting(key: TaxWidgetsModel.settingsKey))
    }
    public func saveTaxWidgets(value: JSONValue, expected: JSONValue) async throws -> OpenAPI.Setting {
        try await send(
            OpenAPIOperations.SaveSetting(
                key: TaxWidgetsModel.settingsKey,
                body: OpenAPIOperations.SaveSetting.Body(value: value, expected: try OpenAPI.SettingBaseline(json: expected))))
    }
}

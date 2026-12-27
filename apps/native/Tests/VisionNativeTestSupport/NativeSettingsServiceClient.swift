import Foundation
public import VisionNativeCore

extension APIClient: NativeSettingsService {
    public func readNativeSettings() async throws -> NativeSettingsSnapshot {
        try await send(
            ResearchRequest<OpenAPIOperations.GetSettings, NativeSettingsSnapshot>(
                OpenAPIOperations.GetSettings.self, query: [.init(name: "withBaselines", value: "true")]))
    }
    public func readNativeSetting(_ key: SettingKey) async throws -> NativeSettingsRecord {
        try await send(
            ResearchRequest<OpenAPIOperations.GetSetting, NativeSettingsRecord>(
                OpenAPIOperations.GetSetting.self, parameters: ["key": key.rawValue]))
    }
    public func saveNativeSetting(_ key: SettingKey, value: TaxValue, expected: TaxValue) async throws
        -> NativeSettingsRecord
    {
        try await send(
            ResearchRequest<OpenAPIOperations.SaveSetting, NativeSettingsRecord>(
                OpenAPIOperations.SaveSetting.self, parameters: ["key": key.rawValue],
                body: .object(["value": value, "expected": expected])))
    }
    public func nativeSettingsCategories() async throws -> [OpenAPI.CategoryNode] {
        try await send(CategoryTreeRequest()).items
    }
    public func nativeSettingsRecipients() async throws -> [OpenAPI.Recipient] {
        try await send(OpenAPIOperations.GetRecipients(limit: 1000)).items
    }
}

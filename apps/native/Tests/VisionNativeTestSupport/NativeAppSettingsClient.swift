import Foundation
public import VisionNativeCore

extension APIClient {
    /// `GET /api/settings/app_settings`, migrated like the web app's hydration.
    public func appSettings() async throws -> NativeAppSettings {
        let setting = try await send(OpenAPIOperations.GetSetting(key: NativeAppSettings.settingsKey))
        return NativeAppSettings.migrate(setting.value)
    }
}

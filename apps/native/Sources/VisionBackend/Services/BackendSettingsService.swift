import Foundation
public import VisionNativeCore

/// The native settings service of ADR-275: the screens' `NativeSettingsService` served from
/// the in-process `SettingsArea` (and the categories and recipients lists the settings screens
/// read) — Swift values in and out, `DomainError` failures, no envelope, no path, no status.
/// Values still travel as the settings' JSON tax values (`TaxValue`) until Phase 2 replaces the
/// JS value model underneath; the conversions live at this seam.
public struct BackendSettingsService: NativeSettingsService, Sendable {
    private let database: BackendDatabase

    public init(database: BackendDatabase) {
        self.database = database
    }

    public func readNativeSettings() async throws -> NativeSettingsSnapshot {
        try await database.run { session in
            let listed = try SettingsArea.list(session, withBaselines: true)
            guard let settings = listed.objectValue?["settings"]?.objectValue,
                let expected = listed.objectValue?["expected"]?.objectValue
            else { throw DomainError.internal("the settings list lost its shape") }
            return NativeSettingsSnapshot(
                settings: try Self.taxValues(settings), expected: try Self.taxValues(expected))
        }
    }

    public func readNativeSetting(_ key: SettingKey) async throws -> NativeSettingsRecord {
        try await database.run { session in
            let record = try Self.call { try SettingsArea.get(session, key: key.rawValue) }
            guard let value = record["value"], let expected = record["expected"] else {
                throw DomainError.internal("the setting record lost its shape")
            }
            return NativeSettingsRecord(
                key: key.rawValue, value: try Self.taxValue(value), expected: try Self.taxValue(expected))
        }
    }

    public func saveNativeSetting(_ key: SettingKey, value: TaxValue, expected: TaxValue) async throws
        -> NativeSettingsRecord
    {
        let valueJSON = try Self.jsValue(value)
        let baseline = SettingsArea.Expectation(try Self.jsValue(expected))
            ?? SettingsArea.Expectation.absent
        return try await database.run { session -> NativeSettingsRecord in
            do {
                try SettingsArea.checkWriteKey(key.rawValue)
                let validated = try SettingsArea.validate(key: key.rawValue, value: valueJSON)
                let saved = try Self.call {
                    try SettingsArea.replace(session, key: key.rawValue, value: validated, expected: baseline)
                }
                guard let savedValue = saved["value"], let savedExpected = saved["expected"] else {
                    throw DomainError.internal("the saved setting record lost its shape")
                }
                return NativeSettingsRecord(
                    key: key.rawValue, value: try Self.taxValue(savedValue),
                    expected: try Self.taxValue(savedExpected))
            } catch let error as BackendHTTPError {
                throw DomainError(error)
            }
        }
    }

    /// The category tree the settings screens offer (the picker's list, every node).
    public func nativeSettingsCategories() async throws -> [OpenAPI.CategoryNode] {
        try await database.run { session in
            let tree = try CategoriesArea.tree(session)
            guard let items = tree.data["items"] else {
                throw DomainError.internal("the category tree lost its shape")
            }
            return try items.decode([OpenAPI.CategoryNode].self)
        }
    }

    /// The recipients the settings screens offer (`GET /api/recipients?limit=1000`).
    public func nativeSettingsRecipients() async throws -> [OpenAPI.Recipient] {
        let filters = RecipientsArea.ListFilters(
            limit: JavaScriptInteger(value: 1000), offset: JavaScriptInteger(value: 0), name: nil,
            search: nil, sortBy: nil, sortDir: nil, defaultCategoryId: nil, active: true,
            uncategorized: false)
        return try await database.run { session in
            let page = try RecipientsArea.list(session, filters)
            guard let items = page.data["items"] else {
                throw DomainError.internal("the recipient page lost its shape")
            }
            return try items.decode([OpenAPI.Recipient].self)
        }
    }

    /// Runs `body` and maps the envelope taxonomy's failures into the typed one.
    private static func call(_ body: () throws -> JSValue) throws -> JSObject {
        do {
            let value = try body()
            guard let object = value.objectValue else {
                throw DomainError.internal("the settings area answered a non-object")
            }
            return object
        } catch let error as BackendHTTPError {
            throw DomainError(error)
        }
    }

    /// A settings value as the screens hold it: the JS text the area stores, decoded as the
    /// exact-decimal tax JSON.
    /// The listed settings' objects, each value as a tax value.
    static func taxValues(_ object: JSObject) throws -> [String: TaxValue] {
        var values: [String: TaxValue] = [:]
        for (key, value) in object.entries { values[key] = try Self.taxValue(value) }
        return values
    }

    static func taxValue(_ value: JSValue) throws -> TaxValue {
        try JSONDecoder().decode(TaxValue.self, from: Data(value.jsonText.utf8))
    }

    /// A screen's tax value as the area stores it.
    static func jsValue(_ value: TaxValue) throws -> JSValue {
        guard let parsed = JSValue.parse(try APIBody.encode(value)) else {
            throw DomainError.internal("a settings value did not encode as JSON")
        }
        return parsed
    }
}

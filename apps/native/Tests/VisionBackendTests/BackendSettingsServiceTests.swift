import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The native settings service of ADR-275: the screens' settings reads and writes served from
/// the in-process area, beside the envelope path the parity corpus replays.
@Suite struct BackendSettingsServiceTests {
    static let seed: [String] = [
        """
        INSERT INTO user_settings (key, value, updated_at) VALUES
        ('app_settings', vision_jsonb('{"defaultCurrency":"USD","defaultPageSize":25,"adminMode":true}'), '2025-03-01T09:00:00.000000Z'),
        ('theme_settings', vision_jsonb('{"mode":"light"}'), '2025-03-01T09:00:00.000000Z'),
        ('cost_basis_method', vision_jsonb('"fifo"'), '2025-03-01T09:00:00.000000Z')
        """
    ]

    static func service() throws -> (BackendSettingsService, BackendDatabase, URL) {
        let file = try ParityTests.migratedDatabase(seed: seed)
        let database = BackendDatabase(path: file.path)
        return (BackendSettingsService(database: database), database, file)
    }

    @Test func readsTheSettingsWithTheirBaselines() async throws {
        let (service, _, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let snapshot = try await service.readNativeSettings()
        #expect(snapshot.settings["theme_settings"] == .object(["mode": .string("light")]))
        #expect(snapshot.expected["theme_settings"]?["exists"] == .bool(true))
        #expect(snapshot.expected["theme_settings"]?["value"] == .object(["mode": .string("light")]))
        #expect(snapshot.settings["cost_basis_method"] == .string("fifo"))
    }

    @Test func readsOneStoredSettingWithItsBaseline() async throws {
        let (service, _, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let record = try await service.readNativeSetting(.themeSettings)
        #expect(record.key == "theme_settings")
        #expect(record.value == .object(["mode": .string("light")]))
        #expect(record.expected["exists"] == .bool(true))
    }

    @Test func readsAnAbsentSettingWithItsDefaultAndAbsentBaseline() async throws {
        let (service, _, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let record = try await service.readNativeSetting(.widgetVisibility)
        #expect(record.expected["exists"] == .bool(false))
    }

    @Test func savesWithTheCurrentBaselineAndAnswersTheSavedRecord() async throws {
        let (service, _, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let current = try await service.readNativeSetting(.themeSettings)
        let saved = try await service.saveNativeSetting(
            .themeSettings, value: .object(["mode": .string("dark")]), expected: current.expected)
        #expect(saved.value == .object(["mode": .string("dark")]))
        #expect(saved.expected["exists"] == .bool(true))
        let reread = try await service.readNativeSetting(.themeSettings)
        #expect(reread.value == .object(["mode": .string("dark")]))
    }

    @Test func aStaleBaselineFailsAsConflict() async throws {
        let (service, _, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        await #expect(throws: DomainError.self) {
            _ = try await service.saveNativeSetting(
                .themeSettings, value: .object(["mode": .string("dark")]),
                expected: .object(["exists": .bool(false)]))
        }
    }

    @Test func offersTheCategoriesAndRecipientsLists() async throws {
        let (service, _, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        #expect(try await service.nativeSettingsCategories().isEmpty)
        #expect(try await service.nativeSettingsRecipients().isEmpty)
    }
}

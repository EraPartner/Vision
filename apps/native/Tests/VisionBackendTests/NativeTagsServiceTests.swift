import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// The native tags service of ADR-275: the screens' `TagsService` over the in-process area,
/// Swift values in and out, beside the envelope path the parity corpus replays.
@Suite struct NativeTagsServiceTests {
    static let seed: [String] = [
        """
        INSERT INTO tags (slug, color, is_active, created_at, updated_at) VALUES
        ('holiday', '#00aaff', 1, '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z'),
        ('rome-2020', NULL, 1, '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z'),
        ('archived', '#999999', 0, '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z'),
        ('business', NULL, 1, '2025-03-01T09:00:00.000000Z', '2025-03-01T09:00:00.000000Z')
        """
    ]

    static func service() throws -> (NativeTagsService, BackendDatabase, URL) {
        let file = try ParityTests.migratedDatabase(seed: seed)
        let database = BackendDatabase(path: file.path)
        return (NativeTagsService(database: database), database, file)
    }

    @Test func listsOnlyTheActiveTagsInSlugOrder() async throws {
        let (service, _, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let tags = try await service.tags()
        #expect(tags.map(\.slug) == ["business", "holiday", "rome-2020"])
        #expect(tags.allSatisfy { $0.isActive })
        #expect(tags.first { $0.slug == "holiday" }?.color == "#00aaff")
    }

    @Test func createNormalizesTheSlugAndAnswersTheStoredTag() async throws {
        let (service, _, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try await service.createTag(slug: "  Groceries   Weekly!! ", color: "#ff0000")
        let tags = try await service.tags()
        let created = try #require(tags.first { $0.slug == "groceries-weekly" })
        #expect(created.color == "#ff0000" && created.isActive)
    }

    @Test func createOfAnActiveTagKeepsItAndDoesNotFail() async throws {
        let (service, _, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        try await service.createTag(slug: "holiday", color: "#00ff00")
        let tags = try await service.tags()
        #expect(tags.filter { $0.slug == "holiday" }.count == 1)
        #expect(tags.first { $0.slug == "holiday" }?.color == "#00aaff")
    }

    @Test func createReactivatesAnInactiveTag() async throws {
        let (service, _, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let before = try await service.tags()
        #expect(!before.contains { $0.slug == "archived" })
        try await service.createTag(slug: "Archived", color: nil)
        let tags = try await service.tags()
        #expect(tags.contains { $0.slug == "archived" && $0.isActive })
    }

    @Test func createOfASlugThatNormalizesToNothingFailsAsValidation() async throws {
        let (service, _, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        await #expect(throws: DomainError.self) { try await service.createTag(slug: "!!!", color: nil) }
        #expect(try await service.tags().map(\.slug) == ["business", "holiday", "rome-2020"])
    }

    /// The typed core and the envelope route answer the same creates: what the corpus replays
    /// over the envelope is what the native service serves typed.
    @Test func theNativeServiceMatchesTheEnvelopeRoute() async throws {
        let (service, database, file) = try Self.service()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let transport = RoutingAPITransport(backend: .live(.init(database: database)))
        try await service.createTag(slug: "Café İstanbul", color: nil)
        let native = try await service.tags().map(\.slug)
        let url = try #require(URL(string: "http://127.0.0.1:3001/api/tags?active=true"))
        let response = try await transport.send(
            APIRequest(method: .get, url: url, headers: [:], body: nil))
        let parsed = try JSONValue.parse(response.body)
        let data = try #require(parsed.objectValue?["data"])
        let envelope = try JSONDecoder().decode(OpenAPI.TagList.self, from: APIBody.encode(data))
        #expect(native.sorted() == envelope.items.map(\.slug).sorted())
    }
}

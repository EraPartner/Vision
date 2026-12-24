import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// What the forms and the command palette offer.
@Suite struct BackendPickerServiceTests {
    private static let seed = [
        "INSERT INTO recipients (id, name, normalized_name, is_active) VALUES"
            + " (1, 'Bakery', 'BAKERY', 1), (2, 'Old Bakery', 'OLD BAKERY', 0)",
        "INSERT INTO accounts (id, name, is_active) VALUES (1, 'Checking', 1), (2, 'Closed', 0)",
    ]

    private static func service() throws -> BackendPickerService {
        let file = try ParityTests.migratedDatabase(seed: seed)
        return BackendPickerService(
            dependencies: .init(
                database: BackendDatabase(path: file.path, time: ParityTests.recorderTime),
                fetcher: ParityTests.StubFetcher(stubs: [:])))
    }

    /// A transaction that has a hidden payee must still show it; the palette opens pages, and a
    /// hidden payee is not on one.
    @Test func aFormFindsAHiddenPayeeAndThePaletteDoesNot() async throws {
        let service = try Self.service()
        let offered = try await service.recipients(search: "bakery", limit: 20)
        #expect(Set(offered.map(\.name)) == ["Bakery", "Old Bakery"])
        #expect(try await service.recipient(id: RecipientID(2)).name == "Old Bakery")
        #expect(try await service.paletteRecipients(query: "bakery").map(\.name) == ["Bakery"])
    }

    @Test func aFormOffersTheActiveAccounts() async throws {
        #expect(try await Self.service().accounts().map(\.name) == ["Checking"])
    }

    @Test func aNewTagIsOfferedAtOnce() async throws {
        let service = try Self.service()
        try await service.createTag(slug: "holiday", color: nil)
        #expect(try await service.tags().map(\.slug) == ["holiday"])
    }
}

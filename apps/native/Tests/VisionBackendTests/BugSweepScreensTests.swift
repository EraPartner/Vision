import Foundation
import Testing
import VisionNativeCore

@testable import VisionBackend

/// Regression tests for the screens part of the Swift bug sweep (A17 and A18 findings) that the
/// backend answers, each against a freshly migrated database.
@Suite struct BugSweepScreensTests {
    typealias Seed = BugSweepAccountsTests
    typealias Payees = BugSweepPayeesTests

    // MARK: - A17-7

    /// An archived tag the transaction carries survives another tag edit; an archived tag it does
    /// not carry is still refused, and one that is left out goes.
    @Test func anArchivedTagStaysOnItsTransaction() async throws {
        let database = try Seed.database(
            [
                Seed.account(1), Payees.transaction(1, "2026-06-01", "-20"), Payees.transaction(2, "2026-06-02", "-30"),
                "INSERT INTO tags (id, slug, is_active) VALUES (1, 'holiday-2024', 0), (2, 'refund', 1)",
                "INSERT INTO transaction_tags (transaction_id, tag_id) VALUES (1, 1)",
            ], today: "2026-06-15")
        let service = Payees.transactions(database)
        func set(_ id: Int, _ tags: [String]) async throws -> [String] {
            var patch = TransactionPatch()
            patch.tags = tags
            let answer = try await service.updateTransaction(id: TransactionID(rawValue: id), patch: patch)
            return (answer.tags ?? []).map(\.slug).sorted()
        }
        #expect(try await set(1, ["holiday-2024", "refund"]) == ["holiday-2024", "refund"])
        #expect(try await set(2, ["holiday-2024", "refund"]) == ["refund"])
        #expect(try await set(1, ["refund"]) == ["refund"])
    }

    // MARK: - A18-5

    /// A category under an inactive parent can be edited while its parent stays; it becomes active
    /// only after the parent, and no other category moves under the inactive one.
    @Test func aCategoryUnderAnInactiveParentCanBeEdited() async throws {
        let database = try Seed.database([Seed.account(1)], today: "2026-06-15")
        let service: BackendCategoriesService = Payees.categories(database)
        try await service.createCategoryNode(CategoryNodeBody(name: "KIDS", parentId: nil, description: nil))
        func id(_ name: String) async throws -> CategoryID {
            try #require(try await service.categoryTree().first { $0.name == name }).id
        }
        let kids = try await id("KIDS")
        try await service.createCategoryNode(CategoryNodeBody(name: "DAYCARE", parentId: kids, description: nil))
        try await service.createCategoryNode(CategoryNodeBody(name: "TOYS", parentId: nil, description: nil))
        let daycare = try await id("DAYCARE")
        let toys = try await id("TOYS")
        try await service.setCategoryActive(id: daycare, isActive: false)
        try await service.setCategoryActive(id: kids, isActive: false)

        try await service.updateCategoryNode(
            id: daycare, body: CategoryNodeBody(name: "DAYCARE", parentId: kids, description: "Monday"))
        let edited = try #require(try await service.categoryTree().first { $0.id == daycare })
        #expect(edited.description == "Monday")
        #expect(!edited.isActive)
        await #expect(throws: (any Error).self) { try await service.setCategoryActive(id: daycare, isActive: true) }
        await #expect(throws: (any Error).self) {
            try await service.updateCategoryNode(id: toys, body: CategoryNodeBody(name: "TOYS", parentId: kids, description: nil))
        }
        try await service.setCategoryActive(id: kids, isActive: true)
        try await service.setCategoryActive(id: daycare, isActive: true)
        #expect(try #require(try await service.categoryTree().first { $0.id == daycare }).isActive)
    }
}

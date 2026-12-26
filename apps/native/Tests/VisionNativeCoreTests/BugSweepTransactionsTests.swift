import Foundation
import Testing
@testable import VisionNativeCore

/// Regression tests for the Transactions screen part of the Swift bug sweep (A01 findings).
@MainActor
@Suite struct BugSweepTransactionsTests {
    // MARK: - A01-7

    /// The category pickers know when no category means the payee's default, its own or that of
    /// the payee it was merged into, also right after Always use.
    @Test func thePickersKnowThePayeesDefaultCategory() async throws {
        let alias = OpenAPI.Recipient(
            id: 6, name: "Bol", primaryRecipientId: 5, isActive: true, createdAt: "2026-01-01T00:00:00.000Z", links: [])
        let payees = [TxFixture.recipient(4, "Garage"), TxFixture.recipient(5, "Bol.com", defaultCategory: 9), alias]
        let service = FakeTransactionsService(rows: [TxFixture.wire(id: 1, recipientId: 4, recipient: "Garage", categoryId: 9)])
        await service.setRecipients(payees)
        let (model, shell) = try await TxFixture.opened(service, pickers: FakePickerService(recipients: payees))
        defer { withExtendedLifetime(shell) {} }
        await model.pickers.load()
        #expect([4, 5, 6].map { model.pickers.hasDefaultCategory($0) } == [false, true, true])
        #expect(!model.pickers.hasDefaultCategory(nil))
        model.select(1)
        await model.alwaysUse()
        #expect(model.pickers.hasDefaultCategory(4))
    }

    // MARK: - A01-11

    /// The banner's export takes Show excluded along, like the list.
    @Test func theExportFollowsShowExcluded() async throws {
        let service = FakeTransactionsService(rows: TxFixture.rows(2))
        let (model, shell) = try await TxFixture.opened(service)
        defer { withExtendedLifetime(shell) {} }
        model.save = { _, _ in true }
        await model.export(.csv)
        await model.setShowAll(true)
        await model.export(.csv)
        #expect(await service.exports.map(\.includeExcluded) == [false, true])
    }

    // MARK: - A01-12

    /// Undo puts the deleted row back, not a copy, also when a search or a reload sent the held
    /// delete, and while that delete is still on its way.
    @Test func undoPutsTheRowBackAfterTheDeleteWasSent() async throws {
        let service = FakeTransactionsService(rows: TxFixture.rows(3))
        let (model, shell) = try await TxFixture.opened(service)
        defer { withExtendedLifetime(shell) {} }
        model.requestDelete(try #require(model.row(2)))
        await model.confirmDelete()
        model.searchText = "payee"
        await model.commitSearch()
        #expect(await service.deleted == [2])
        await model.clearSearch()
        #expect(model.rows?.map(\.id) == [1, 3])
        await model.performPendingAction()
        #expect(model.notice?.key == "transactions.restored")
        #expect(model.rows?.map(\.id) == [1, 2, 3])
        #expect(await service.restored == [2])
        #expect(await service.created.isEmpty)
        // A delete that failed put the row back itself: nothing is left to undo.
        await service.failDeletes(true)
        model.requestDelete(try #require(model.row(3)))
        await model.confirmDelete()
        let undo = try #require(model.pendingAction)
        await model.flushDeferredDeletes()
        #expect(model.pendingAction == undo)
        await model.performPendingAction()
        #expect(model.notice?.key == "transactions.deleteFailedTitle")
        #expect(model.rows?.map(\.id) == [1, 2, 3])
        #expect(await service.restored == [2])
    }
}

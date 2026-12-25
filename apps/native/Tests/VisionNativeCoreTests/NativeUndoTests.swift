import Foundation
import Testing
@testable import VisionNativeCore

/// The window's undo history without AppKit: the last step runs first.
@MainActor final class FakeUndoRecorder: NativeUndoRecorder {
    private(set) var undoable: [NativeUndoStep] = []
    private(set) var redoable: [NativeUndoStep] = []

    func record(_ step: NativeUndoStep) {
        discard(step.id)
        undoable.append(step)
        redoable = []
    }

    func discard(_ id: UUID) {
        undoable.removeAll { $0.id == id }
        redoable.removeAll { $0.id == id }
    }

    @discardableResult func undo() async -> Bool {
        guard let step = undoable.popLast() else { return false }
        if step.redo != nil { redoable.append(step) }
        let done = await step.undo()
        if !done { discard(step.id) }
        return done
    }

    @discardableResult func redo() async -> Bool {
        guard let step = redoable.popLast(), let redo = step.redo else { return false }
        undoable.append(step)
        let done = await redo()
        if !done { discard(step.id) }
        return done
    }
}

@MainActor @Suite struct NativeUndoTests {
    // MARK: Notices

    @Test func anUndoNoticeIsInTheHistoryUntilItGoes() async {
        let center = NativeNoticeCenter(now: { Date(timeIntervalSince1970: 100) }, automaticExpiry: false)
        let history = FakeUndoRecorder()
        center.undoRecorder = history
        var undone = 0
        let id = center.publish(
            ScreenNotice(id: 1, kind: .success, key: "deleted"), source: UUID(), isUndo: true, undoName: .menuDelete,
            action: { undone += 1 })
        #expect(history.undoable.map(\.name) == [.menuDelete])
        #expect(await history.undo())
        #expect(undone == 1 && center.entries.isEmpty && history.redoable.isEmpty)

        let expired = center.publish(
            ScreenNotice(id: 2, kind: .success, key: "deleted"), source: UUID(), isUndo: true, action: { undone += 1 })
        #expect(history.undoable.count == 1 && expired != id)
        center.dismiss(expired)
        #expect(history.undoable.isEmpty)
    }

    @Test func aChangeWithARedoOutlivesItsNotice() async {
        let center = NativeNoticeCenter(now: { Date(timeIntervalSince1970: 100) }, automaticExpiry: false)
        let history = FakeUndoRecorder()
        center.undoRecorder = history
        var active = false
        let publish = {
            center.publish(
                ScreenNotice(id: 1, kind: .success, key: "inactive"), source: UUID(), isUndo: true,
                undoName: .undoMarkInactive,
                redo: {
                    active = false
                    return true
                }, action: { active = true })
        }
        center.dismiss(publish())
        #expect(history.undoable.count == 1)
        await history.undo()
        #expect(active)
        await history.redo()
        #expect(!active)

        // The notice's own button takes the change back; the menu must not offer it again.
        let shown = publish()
        #expect(await center.performAction(shown))
        #expect(active)
        #expect(!history.undoable.contains { $0.id == shown })
    }

    // MARK: Transactions

    private func opened(
        _ rows: [OpenAPI.Transaction], bulk: FakeTransactionBulkService = FakeTransactionBulkService()
    ) async throws -> (TransactionsModel, NativeShellModel, FakeTransactionsService, FakeUndoRecorder) {
        let service = FakeTransactionsService(rows: rows)
        await service.setCategoryNames([5: "Food", 6: "Fuel"])
        await bulk.write(to: service)
        let (model, shell) = try await TxFixture.opened(service, bulk: bulk)
        let history = FakeUndoRecorder()
        shell.notices.undoRecorder = history
        return (model, shell, service, history)
    }

    @Test func anEditIsUndoneAndRedone() async throws {
        let (model, shell, service, history) = try await opened(TxFixture.rows(3))
        let row = try #require(model.row(1))
        await model.selectCategory(row, categoryId: 6)
        #expect(model.row(1)?.categoryId == 6)
        #expect(history.undoable.map(\.name) == [.undoChangeCategory])
        #expect(await history.undo())
        #expect(model.row(1)?.categoryId == 5)
        #expect(await history.redo())
        #expect(model.row(1)?.categoryId == 6)
        // An Undo is not itself a new step.
        #expect(history.undoable.count == 1 && history.redoable.isEmpty)
        #expect(await service.patches.count == 3)
        withExtendedLifetime(shell) {}
    }

    @Test func clearedFieldsComeBack() async throws {
        let wire = TxFixture.wire(
            id: 1, categoryId: 5, category: "Food", memo: "Bread", tags: [TxFixture.tag(1, "home")])
        let (model, shell, _, history) = try await opened([wire])
        await model.selectCategory(try #require(model.row(1)), categoryId: nil)
        #expect(model.row(1)?.categoryId == nil)
        await history.undo()
        #expect(model.row(1)?.categoryId == 5)
        let before = try #require(model.row(1))
        var after = before
        after.memo = nil
        after.tags = []
        after.isActive = false
        let change = try #require(TransactionChange(from: before, to: after))
        #expect(change.undo.memo == .some("Bread") && change.undo.tags == ["home"] && change.undo.isActive == true)
        #expect(change.redo.memo == .some(nil) && change.redo.tags == [])
        #expect(change.undo.holds(in: before) && !change.undo.holds(in: after))
        #expect(change.redo.holds(in: after) && !change.redo.holds(in: before))
        #expect(TransactionChange(from: before, to: before) == nil)
        withExtendedLifetime(shell) {}
    }

    @Test func aRowChangedSinceIsLeftAlone() async throws {
        let (model, shell, service, history) = try await opened(TxFixture.rows(2))
        await model.selectCategory(try #require(model.row(1)), categoryId: 6)
        var later = TransactionPatch()
        later.categoryId = .some(5)
        _ = try await service.updateTransaction(id: 1, patch: later)
        let writes = await service.patches.count
        #expect(await history.undo() == false)
        #expect(await service.patches.count == writes)
        #expect(model.notice?.key == "undo.failed")
        #expect(history.redoable.isEmpty)
        withExtendedLifetime(shell) {}
    }

    @Test func aFailedUndoLeavesTheHistory() async throws {
        let (model, shell, service, history) = try await opened(TxFixture.rows(2))
        await model.selectCategory(try #require(model.row(1)), categoryId: 6)
        await service.failUpdates(true)
        #expect(await history.undo() == false)
        #expect(model.row(1)?.categoryId == 6)
        #expect(history.undoable.isEmpty && history.redoable.isEmpty)
        withExtendedLifetime(shell) {}
    }

    /// Rows with different categories get each their own back, in one request per category.
    @Test func aBulkEditIsUndoneRowByRow() async throws {
        let bulk = FakeTransactionBulkService()
        let (model, shell, _, history) = try await opened(TxFixture.rows(3), bulk: bulk)
        for id: TransactionID in [1, 2, 3] { model.toggleSelection(id) }
        model.setBulkCategory(6)
        await model.applyBulkCategory()
        #expect(model.rows?.map(\.categoryId) == [6, 6, 6])
        #expect(await history.undo())
        #expect(model.rows?.map(\.categoryId) == [5, 5, nil])
        let writes = await bulk.updateSelectors
        #expect(writes.count == 3)
        #expect(await history.redo())
        #expect(model.rows?.map(\.categoryId) == [6, 6, 6])
        withExtendedLifetime(shell) {}
    }

    @Test func anAdditionIsTakenBackAndMadeAgain() async throws {
        let (model, shell, service, history) = try await opened(TxFixture.rows(3))
        await model.duplicate(try #require(model.row(1)))
        #expect(await service.rows.count == 4)
        #expect(history.undoable.map(\.name) == [.undoDuplicateTransaction])
        #expect(await history.undo())
        #expect(await service.rows.map(\.id) == [1, 2, 3])
        #expect(await history.redo())
        #expect(await service.rows.count == 4)
        // The next Undo takes back the row Redo made, not the first one.
        #expect(await history.undo())
        #expect(await service.rows.map(\.id) == [1, 2, 3])
        withExtendedLifetime(shell) {}
    }

    @Test func anAdditionWithAFileStays() async throws {
        let (model, shell, service, history) = try await opened(TxFixture.rows(2))
        await model.duplicate(try #require(model.row(1)))
        await service.setAttachments([TxFixture.attachment("4", transactionId: 1001, name: "receipt.pdf")])
        #expect(await history.undo() == false)
        #expect(await service.rows.count == 3)
        #expect(model.notice?.key == "undo.failed")
        withExtendedLifetime(shell) {}
    }

    @Test func bothLegsOfATransferGo() async throws {
        let bulk = FakeTransactionBulkService()
        let (model, shell, _, history) = try await opened(TxFixture.rows(3), bulk: bulk)
        model.recordCreation(.undoAddTransfer, [try #require(model.row(1)), try #require(model.row(2))])
        #expect(await history.undo())
        #expect(await bulk.deletes == [.ids([1, 2])])
        #expect(history.redoable.isEmpty)
        withExtendedLifetime(shell) {}
    }

    // MARK: Forms

    @Test func aPayeeEditIsUndoneFieldByField() async throws {
        let service = FakeRecipientsService(payees: RecipientsFixture.payees())
        let (model, shell) = try await RecipientsFixture.opened(service)
        let history = FakeUndoRecorder()
        shell.notices.undoRecorder = history
        let payee = try #require(model.rows?.first)
        model.startEditing(payee)
        model.editing?.name = "New name"
        await model.saveEditing()
        #expect(history.undoable.map(\.name) == [.undoEditPayee])
        #expect(await history.undo())
        #expect(await history.redo())
        let bodies = await service.bodies
        #expect(bodies.count == 3 && bodies[0] == bodies[2])
        #expect(bodies[0].contains("New name") && bodies[1].contains(payee.name))
        // Saving the same values is not a change.
        model.startEditing(payee)
        await model.saveEditing()
        #expect(history.undoable.count == 1)
        withExtendedLifetime(shell) {}
    }

    @Test func aCategoryEditIsUndone() async throws {
        let service = FakeCategoriesService(nodes: CategoriesFixture.tree())
        let (model, shell) = try await CategoriesFixture.opened(service)
        let history = FakeUndoRecorder()
        shell.notices.undoRecorder = history
        let node = try #require(model.tree.node(2))
        model.openEdit(node)
        model.form?.setName("Renamed")
        await model.submitForm()
        #expect(history.undoable.map(\.name) == [.undoEditCategory])
        #expect(await history.undo())
        let bodies = await service.bodies
        #expect(bodies.count == 2 && bodies[0].contains("Renamed") && bodies[1].contains(node.name))
        await service.set(writeFailure: APIError.network("offline"))
        #expect(await history.redo() == false)
        #expect(history.undoable.isEmpty && history.redoable.isEmpty)
        withExtendedLifetime(shell) {}
    }

    @Test func aPlannedPaymentIsPutBackAndItsAdditionUndone() async throws {
        let editing = FakePlannedEditingService()
        let rent = OpenAPI.PlannedTransaction(
            id: 1, plannedDate: "2026-10-14", accountId: 7, memo: "Rent", amount: -950, currency: "EUR",
            isRecurring: false, isExecuted: false, executionCount: 0, isActive: true, links: [])
        let model = await EditingFixture.page([rent], editing: editing)
        let center = NativeNoticeCenter(now: { Date(timeIntervalSince1970: 100) }, automaticExpiry: false)
        let history = FakeUndoRecorder()
        center.undoRecorder = history
        model.attachNotices(center)
        model.openEditor(for: model.payments[0])
        let form = try #require(model.editor)
        form.amount = "1000"
        await model.saveEditor(strings: EditingFixture.strings)
        #expect(history.undoable.map(\.name) == [.undoEditPlannedPayment])
        #expect(await history.undo())
        #expect(await editing.patches[1]?.map(\.amount) == [-1000, -950])
        #expect(model.payments[0].amount == -950)

        model.openEditor(for: nil)
        let new = try #require(model.editor)
        new.name = "Netflix"
        new.amount = "12,99"
        new.pickAccount(name: "Main", id: 7)
        await model.saveEditor(strings: EditingFixture.strings)
        #expect(history.undoable.last?.name == .undoAddPlannedPayment)
        #expect(await history.undo())
        #expect(!model.payments.contains { $0.name == "Netflix" })
        #expect(await history.redo())
        #expect(model.payments.contains { $0.name == "Netflix" })
    }

    // MARK: Transaction menu

    @Test func theMenuFollowsTheSelection() async throws {
        let (model, shell, _, _) = try await opened(TxFixture.rows(4))
        #expect(model.menuActions.isEmpty)
        model.select(1)
        #expect(model.menuActions.isSuperset(of: [.edit, .category, .duplicate, .delete]))
        #expect(!model.menuActions.contains(.details))
        model.toggleSelection(2)
        // A checked row wins over the inspector's row.
        #expect(model.commandRow?.id == 2)
        #expect(model.menuActions.contains(.details))
        model.toggleSelection(3)
        #expect(model.commandRow == nil)
        #expect(!model.menuActions.contains(.edit) && model.menuActions.contains(.delete))
        let context = shell.menuContext(acceptsInput: true, openDialogs: 0, isEditingText: false, canPrint: false)
        #expect(context.isReady && context.transactionActions == model.menuActions)
        #expect(context.path == "/transactions")
    }

    @Test func aMenuDialogChecksTheInspectorsRowAndLetsGo() async throws {
        let (model, shell, _, _) = try await opened(TxFixture.rows(2))
        model.select(1)
        await model.perform(.category) { _ in }
        #expect(model.bulkDialog == .recategorize && model.selection.ids == [1])
        model.closeBulkDialog()
        #expect(model.selection.ids.isEmpty)
        await model.perform(.delete) { _ in }
        #expect(model.pendingDelete?.id == 1)
        withExtendedLifetime(shell) {}
    }

    @Test func copiedRowsPasteAsATable() async throws {
        let wire = TxFixture.wire(id: 1, recipient: "=Evil", categoryId: 5, category: "Food", memo: "a\tb\nc")
        let (model, shell, _, _) = try await opened([wire])
        model.select(1)
        var copied = ""
        await model.perform(.copy) { copied = $0 }
        #expect(copied == "2026-10-01\t'=Evil\tFood\tBE00 1234\t-4.5\tEUR\ta b c")
        withExtendedLifetime(shell) {}
    }

    // MARK: The list as a Mac list

    @Test func shiftAndArrowsStretchTheCheckedRange() async throws {
        let (model, shell, _, _) = try await opened(TxFixture.rows(5))
        model.select(2)
        #expect(model.handleRowKey(.extendDown, from: 2) == nil)
        #expect(model.focusRequest == 3)
        // Focus follows without opening the next row in the inspector.
        model.rowFocused(3)
        #expect(model.selectedId == 2)
        _ = model.handleRowKey(.extendDown, from: 3)
        #expect(model.selection.ids == [2, 3, 4])
        _ = model.handleRowKey(.extendUp, from: 4)
        #expect(model.selection.ids == [2, 3])
        _ = model.handleRowKey(.extendUp, from: 3)
        _ = model.handleRowKey(.extendUp, from: 2)
        #expect(model.selection.ids == [1, 2])
        // The first row is the end of the list.
        _ = model.handleRowKey(.extendUp, from: 1)
        #expect(model.selection.ids == [1, 2])
        withExtendedLifetime(shell) {}
    }

    @Test func farKeysStopAtTheEnds() async throws {
        let (model, shell, _, _) = try await opened(TxFixture.rows(25))
        #expect(model.handleRowKey(.last, from: 3) == 25 && model.handleRowKey(.first, from: 3) == 1)
        #expect(model.handleRowKey(.pageDown, from: 3) == 13 && model.handleRowKey(.pageDown, from: 20) == 25)
        #expect(model.handleRowKey(.pageUp, from: 13) == 3 && model.handleRowKey(.pageUp, from: 1) == nil)
        withExtendedLifetime(shell) {}
    }

    @Test func selectAllThenEscape() async throws {
        let (model, shell, _, _) = try await opened(TxFixture.rows(3))
        model.selectAll()
        model.selectAll()
        #expect(model.selection.ids == [1, 2, 3])
        _ = model.handleRowKey(.close, from: 1)
        #expect(model.selection.ids.isEmpty)
        withExtendedLifetime(shell) {}
    }

    @Test func aDragTakesTheCheckedRowsOrTheOneUnderThePointer() async throws {
        let (model, shell, _, _) = try await opened(TxFixture.rows(4))
        model.toggleSelection(1)
        model.toggleSelection(3)
        #expect(model.dragRows(from: try #require(model.row(3))).map(\.id) == [1, 3])
        #expect(model.dragRows(from: try #require(model.row(2))).map(\.id) == [2])
        withExtendedLifetime(shell) {}
    }

    @Test func draggedRowsAreAQuotedFile() async throws {
        let wire = TxFixture.wire(id: 1, recipient: "Bakery, \"Old\"", categoryId: 5, category: "Food", memo: "Bread")
        let (model, shell, _, _) = try await opened([wire])
        let text = TransactionTable.csv(
            model.visibleRows, labels: model.labels, accountNames: model.accountNames,
            strings: DictionaryStrings(language: .en, table: ["txPage.col.date": "Date"]))
        let lines = text.components(separatedBy: "\r\n")
        #expect(lines.count == 3 && lines[0].hasPrefix("Date,"))
        #expect(lines[1] == "2026-10-01,\"Bakery, \"\"Old\"\"\",Food,BE00 1234,-4.5,EUR,Bread")
        withExtendedLifetime(shell) {}
    }

    // MARK: Find

    @Test func findAnswersOnTheTopLevelOnly() {
        let targets = NativeCommandTargets()
        var focused: [String] = []
        let sheet = UUID()
        targets.addFindTarget(UUID(), level: 0) { focused.append("page") }
        targets.addFindTarget(UUID(), level: 0) { focused.append("second table") }
        targets.addFindTarget(sheet, level: 1) { focused.append("sheet") }
        targets.find(level: 0)
        targets.find(level: 1)
        #expect(focused == ["page", "sheet"])
        targets.removeFindTarget(sheet)
        #expect(targets.canFind(level: 0) && !targets.canFind(level: 1))
    }
}

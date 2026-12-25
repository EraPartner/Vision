import Foundation

/// One edited row's way back and forth: the fields that differ, with their values on each side.
struct TransactionChange: Equatable, Sendable {
    let id: TransactionID
    let undo: TransactionPatch
    let redo: TransactionPatch

    /// `nil` when the edit changed nothing, or something a PATCH cannot put back.
    init?(from before: TransactionRow, to after: TransactionRow) {
        guard before.id == after.id, let undo = TransactionPatch.difference(from: after, to: before),
            let redo = TransactionPatch.difference(from: before, to: after), redo != TransactionPatch()
        else { return nil }
        id = before.id
        self.undo = undo
        self.redo = redo
    }
}

extension TransactionPatch {
    /// The patch that turns `old`'s editable fields into `new`'s; `nil` when it would have to
    /// clear the currency, which a PATCH cannot.
    static func difference(from old: TransactionRow, to new: TransactionRow) -> TransactionPatch? {
        var patch = TransactionPatch()
        if old.day != new.day { patch.transactionDate = new.day }
        if old.accountId != new.accountId { patch.accountId = .some(new.accountId) }
        if old.recipientId != new.recipientId { patch.recipientId = .some(new.recipientId) }
        if old.memo != new.memo { patch.memo = .some(new.memo) }
        if old.amount != new.amount { patch.amount = new.amount }
        if old.currency != new.currency {
            guard let currency = new.currency else { return nil }
            patch.currency = currency
        }
        if old.categoryId != new.categoryId { patch.categoryId = .some(new.categoryId) }
        if old.comment != new.comment { patch.comment = .some(new.comment) }
        if old.isActive != new.isActive { patch.isActive = new.isActive }
        let slugs = new.tags.map(\.slug)
        if Set(old.tags.map(\.slug)) != Set(slugs) { patch.tags = slugs }
        return patch
    }

    /// `row` still has every value this patch would write.
    func holds(in row: TransactionRow) -> Bool {
        (transactionDate == nil || transactionDate == row.day)
            && (accountId == nil || accountId == .some(row.accountId))
            && (recipientId == nil || recipientId == .some(row.recipientId))
            && (memo == nil || memo == .some(row.memo))
            && (amount == nil || amount == row.amount)
            && (currency == nil || currency == row.currency)
            && (categoryId == nil || categoryId == .some(row.categoryId))
            && (comment == nil || comment == .some(row.comment))
            && (isActive == nil || isActive == row.isActive)
            && (tags == nil || tags.map(Set.init) == Set(row.tags.map(\.slug)))
    }

    /// The same change as a bulk update, when that can carry it.
    var bulkFields: BulkUpdateFields? {
        var rest = self
        rest.categoryId = nil
        rest.recipientId = nil
        rest.isActive = nil
        guard rest == TransactionPatch(), recipientId != .some(nil) else { return nil }
        return BulkUpdateFields(categoryId: categoryId, recipientId: recipientId ?? nil, isActive: isActive)
    }
}

/// What an addition made: its transactions and the files that came with them.
struct AddedTransactions: Sendable {
    let rows: [TransactionRow]
    let files: Set<AttachmentID>
}

extension TransactionsModel {
    /// Puts an edit of loaded rows in Edit › Undo. Steps keep only ids and values, so they
    /// outlive the list they were made in.
    func recordUndo(_ name: NativeTextKey, _ changes: [TransactionChange]) {
        guard !changes.isEmpty else { return }
        notices.recordUndo(
            NativeUndoStep(name: name) { [weak self] in
                await self?.apply(changes, undoing: true) ?? false
            } redo: { [weak self] in
                await self?.apply(changes, undoing: false) ?? false
            })
    }

    /// Records a bulk edit from the rows before it and the rows as they are now.
    func recordBulkUndo(_ name: NativeTextKey, before: [TransactionRow]) async {
        guard !before.isEmpty, let after = try? await service.transactions(withIds: before.map(\.id)) else { return }
        let current = Dictionary(after.map { ($0.id, TransactionRow($0)) }, uniquingKeysWith: { first, _ in first })
        recordUndo(name, before.compactMap { row in current[row.id].flatMap { TransactionChange(from: row, to: $0) } })
    }

    /// Puts new transactions in Edit › Undo: Undo deletes them, Redo adds the one in `body` again.
    ///
    /// - Parameters:
    ///   - files: what Redo puts on the transaction again.
    ///   - stored: the attachments the addition itself made, which Undo may delete with it.
    func recordCreation(
        _ name: NativeTextKey, _ rows: [TransactionRow], files: [ReceiptFile] = [], stored: Set<AttachmentID> = [],
        again body: OpenAPI.TransactionCreate? = nil
    ) {
        let creation = NativeCreation(AddedTransactions(rows: rows, files: stored))
        let undo: @MainActor () async -> Bool = { [weak self] in await self?.remove(creation) ?? false }
        guard let body else {
            notices.recordUndo(NativeUndoStep(name: name, undo: undo))
            return
        }
        notices.recordUndo(
            NativeUndoStep(name: name, undo: undo) { [weak self] in
                await self?.create(body, files: files, into: creation) ?? false
            })
    }

    /// Adds a transaction for a shortcut. Edit › Undo takes it back, and the page on screen shows
    /// it. `false` when the same one is already there and `allowsDuplicate` is off.
    public func add(_ transaction: ShortcutTransaction, allowsDuplicate: Bool) async throws -> Bool {
        let row: TransactionRow
        do {
            row = TransactionRow(
                try await service.createTransaction(transaction.body(allowsDuplicate: allowsDuplicate)))
        } catch {
            if !allowsDuplicate, case .client(let failure) = APIError.wrapping(error), failure.code == .conflict {
                return false
            }
            throw error
        }
        recordCreation(.undoAddTransaction, [row], again: transaction.body(allowsDuplicate: true))
        await showChange([row.id])
        return true
    }

    /// Deletes what an addition made. A row that was edited, split or given a file since stays.
    private func remove(_ creation: NativeCreation<AddedTransactions>) async -> Bool {
        let ids = creation.made.rows.map(\.id)
        do {
            guard try await isUntouched(creation.made) else {
                post(.error, "undo.failed", detail: strings.t(.undoChangedSince))
                return false
            }
            if ids.count == 1, let id = ids.first {
                try await service.deleteTransaction(id: id)
            } else {
                _ = try await bulkService.bulkDelete(.ids(ids.sorted()))
            }
        } catch {
            post(.error, "undo.failed", detail: errorText(error))
            return false
        }
        if let selectedId, ids.contains(selectedId) {
            self.selectedId = nil
            inspector = nil
        }
        if let rowEditor, ids.contains(rowEditor.id) { self.rowEditor = nil }
        for id in ids { removeRow(id) }
        post(.success, "transactions.deleted")
        await showChange(ids)
        return true
    }

    private func isUntouched(_ added: AddedTransactions) async throws -> Bool {
        let rows = added.rows
        let found = try await service.transactions(withIds: rows.map(\.id))
        let current = Dictionary(found.map { ($0.id, TransactionRow($0)) }, uniquingKeysWith: { first, _ in first })
        for row in rows {
            guard let now = current[row.id], TransactionPatch.difference(from: row, to: now) == TransactionPatch(),
                now.transferPeerId == row.transferPeerId,
                try await attachmentService.attachments(transactionId: row.id).allSatisfy({ added.files.contains($0.id) }),
                try await splitsService.splits(transactionId: row.id).isEmpty
            else { return false }
        }
        return true
    }

    private func create(
        _ body: OpenAPI.TransactionCreate, files: [ReceiptFile], into creation: NativeCreation<AddedTransactions>
    ) async -> Bool {
        do {
            let row = TransactionRow(try await service.createTransaction(body))
            post(.success, "transactions.created")
            creation.made = AddedTransactions(rows: [row], files: await attach(files, to: row.id))
            await showChange([row.id])
            return true
        } catch {
            post(.error, "undo.failed", detail: errorText(error))
            return false
        }
    }

    /// The rows a bulk edit changes, for its undo: ids mode only, where all of them are loaded.
    var bulkRowsBefore: [TransactionRow] {
        guard selection.mode == .ids else { return [] }
        let chosen = (rows ?? []).filter { selection.contains($0.id) }
        return chosen.count == selection.ids.count ? chosen : []
    }

    /// Writes one side of the changes. Every row must still hold the other side's values: an
    /// edit made in between, here or by an import, is never overwritten.
    private func apply(_ changes: [TransactionChange], undoing: Bool) async -> Bool {
        do {
            let found = try await service.transactions(withIds: changes.map(\.id))
            let current = Dictionary(
                found.map { ($0.id, TransactionRow($0)) }, uniquingKeysWith: { first, _ in first })
            guard changes.allSatisfy({ change in
                current[change.id].map { (undoing ? change.redo : change.undo).holds(in: $0) } ?? false
            }) else {
                post(.error, "undo.failed", detail: strings.t(.undoChangedSince))
                return false
            }
            if changes.count == 1, let change = changes.first {
                guard await update(change.id, patch: undoing ? change.undo : change.redo) else { return false }
            } else {
                try await writeAll(changes, undoing: undoing)
                post(.success, "transactions.updated")
            }
        } catch {
            post(.error, "undo.failed", detail: errorText(error))
            return false
        }
        await showChange(changes.map(\.id))
        return true
    }

    /// Rows that get the same values go in one bulk request.
    private func writeAll(_ changes: [TransactionChange], undoing: Bool) async throws {
        var groups: [(patch: TransactionPatch, ids: [TransactionID])] = []
        for change in changes {
            let patch = undoing ? change.undo : change.redo
            if let index = groups.firstIndex(where: { $0.patch == patch }) {
                groups[index].ids.append(change.id)
            } else {
                groups.append((patch, [change.id]))
            }
        }
        for group in groups {
            if let fields = group.patch.bulkFields {
                _ = try await bulkService.bulkUpdate(.ids(group.ids.sorted()), fields: fields)
            } else {
                for id in group.ids { _ = try await service.updateTransaction(id: id, patch: group.patch) }
            }
        }
    }

    /// The page on screen shows the change: this list in place or read again, another page
    /// through the shell's data-changed path.
    private func showChange(_ ids: [TransactionID]) async {
        if let shell, !shell.destination.isSameScreen(as: .transactions(.init())) {
            await shell.portfolioDataDidMutate()
            return
        }
        if ids.count > 1 || ids.contains(where: { row($0) == nil }) { await reload() }
        await refreshAfterCategoryChange()
    }
}

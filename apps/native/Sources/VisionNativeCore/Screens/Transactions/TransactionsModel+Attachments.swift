import Foundation

extension TransactionsModel {
    /// Pictures and PDFs dropped on a row of the list go on that transaction. Edit › Undo takes
    /// them off again. A file the open transaction already has is not added twice.
    public func attach(_ uploads: [AttachmentUpload], toRow row: TransactionRow) async {
        let open = inspector.flatMap { $0.id == row.id ? $0.attachments : nil }
        let files = uploads.filter { open?.holds($0) != true }.map(ReceiptFile.init)
        guard !files.isEmpty else { return }
        let creation = NativeCreation(await attach(files, to: row.id, failure: "txPage.attachFailed"))
        guard !creation.made.isEmpty else { return }
        post(.success, "txPage.attached", ["name": row.recipient(labels)])
        notices.recordUndo(
            NativeUndoStep(name: .undoAttachFile) { [weak self] in
                await self?.detach(creation, from: row.id) ?? false
            } redo: { [weak self] in
                guard let self else { return false }
                creation.made = await attach(files, to: row.id, failure: "txPage.attachFailed")
                await reloadAttachments(of: row.id)
                return !creation.made.isEmpty
            })
        await reloadAttachments(of: row.id)
    }

    /// The files that cannot go on a transaction: another type, or unreadable.
    public func refuseAttachments() { post(.error, "addTxn.receipt.refused") }

    private func detach(_ creation: NativeCreation<Set<AttachmentID>>, from id: TransactionID) async -> Bool {
        do {
            // One that was deleted by hand since is gone already.
            let present = Set(try await attachmentService.attachments(transactionId: id).map(\.id))
            for file in creation.made.intersection(present) { try await attachmentService.deleteAttachment(id: file) }
        } catch {
            post(.error, "undo.failed", detail: error.localizedDescription)
            await reloadAttachments(of: id)
            return false
        }
        await reloadAttachments(of: id)
        return true
    }

    private func reloadAttachments(of id: TransactionID) async {
        guard let inspector, inspector.id == id else { return }
        await inspector.attachments.load(force: true)
    }
}

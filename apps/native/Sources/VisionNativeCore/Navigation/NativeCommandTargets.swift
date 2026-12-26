public import Foundation

/// What the page on screen offers the menu bar. A view registers while it is shown.
@MainActor public final class NativeCommandTargets: Sendable {
    private struct FindTarget {
        let id: UUID
        let level: Int
        let focus: @MainActor () -> Void
    }

    private struct AttachmentTarget {
        let id: UUID
        let level: Int
        let attach: @MainActor ([AttachmentUpload]) -> Void
    }

    private var findTargets: [FindTarget] = []
    private var attachmentTargets: [AttachmentTarget] = []

    public init() {}

    /// Edit › Find (⌘F) has a search field to put the cursor in, on the page or in the dialog
    /// that covers it.
    ///
    /// - Parameter level: how many dialogs are open.
    public func canFind(level: Int) -> Bool { findTargets.contains { $0.level == level } }

    /// - Parameter level: how many dialogs were open when the field appeared, its own included.
    public func addFindTarget(_ id: UUID, level: Int, focus: @escaping @MainActor () -> Void) {
        removeFindTarget(id)
        findTargets.append(FindTarget(id: id, level: level, focus: focus))
    }

    public func removeFindTarget(_ id: UUID) {
        findTargets.removeAll { $0.id == id }
    }

    /// The first field on this level, which is the topmost one of a page.
    public func find(level: Int) {
        findTargets.first { $0.level == level }?.focus()
    }

    /// Edit › Paste and File › Import from iPhone have an open transaction to put a picture or a
    /// PDF on.
    ///
    /// - Parameter level: how many dialogs are open.
    public func canAttach(level: Int) -> Bool { attachmentTargets.contains { $0.level == level } }

    /// - Parameter level: how many dialogs were open when the files appeared, their own included.
    public func addAttachmentTarget(
        _ id: UUID, level: Int, attach: @escaping @MainActor ([AttachmentUpload]) -> Void
    ) {
        removeAttachmentTarget(id)
        attachmentTargets.append(AttachmentTarget(id: id, level: level, attach: attach))
    }

    public func removeAttachmentTarget(_ id: UUID) {
        attachmentTargets.removeAll { $0.id == id }
    }

    public func attach(_ files: [AttachmentUpload], level: Int) {
        attachmentTargets.last { $0.level == level }?.attach(files)
    }
}

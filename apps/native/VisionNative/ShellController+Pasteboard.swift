import AppKit
import VisionNativeCore
import VisionNativeUI

/// Pictures and PDFs that reach the window through AppKit: Edit › Paste while no text field has
/// the focus, and File › Import from iPhone or iPad. The open transaction takes them; with none
/// open they start a new one, which reads its amount, date and payee from them.
///
/// The window passes both on to its delegate when none of its views answers.
extension ShellController: NSMenuItemValidation, @MainActor NSServicesMenuRequestor {
    private var attachmentLevel: Int { VisionModalRegistry.shared.openCount }

    private var takesAttachments: Bool {
        menuContext.isReady && !AppLock.shared.isLocked
            && (attachmentLevel == 0 || shellModel.commands.canAttach(level: attachmentLevel))
    }

    @objc func paste(_ sender: NSMenuItem?) {
        attachFiles(on: .general)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard menuItem.action == #selector(paste(_:)) else { return true }
        return takesAttachments && AttachmentIntake.hasFiles(on: .general)
    }

    /// Asked by macOS before it lists the devices nearby.
    @objc(validRequestorForSendType:returnType:)
    // lint:allow dead-declaration AppKit calls it, as part of its Services protocol
    func validRequestor(
        forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?
    ) -> Any? {  // lint:allow explicit-any NSResponder's own signature
        guard sendType == nil, let returnType, AttachmentIntake.pasteboardTypes.contains(returnType),
            takesAttachments
        else { return nil }
        return self
    }

    /// The photo or scan arrived.
    // lint:allow dead-declaration AppKit calls it, as part of its Services protocol
    func readSelection(from pasteboard: NSPasteboard) -> Bool {
        attachFiles(on: pasteboard)
    }

    @discardableResult private func attachFiles(on pasteboard: NSPasteboard) -> Bool {
        guard takesAttachments else { return false }
        let files = AttachmentIntake.files(on: pasteboard, name: strings.t(.txPagePastedFile))
        guard !files.isEmpty else { return false }
        if shellModel.commands.canAttach(level: attachmentLevel) {
            shellModel.commands.attach(files, level: attachmentLevel)
        } else {
            shellModel.newTransaction(from: files)
        }
        return true
    }
}

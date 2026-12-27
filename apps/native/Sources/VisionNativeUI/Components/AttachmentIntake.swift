public import AppKit
import CoreTransferable
import ImageIO
import SwiftUI
public import UniformTypeIdentifiers
public import VisionNativeCore

/// Pictures and PDFs on their way to a transaction: from the Open panel, a drop, the pasteboard
/// or an iPhone.
public enum AttachmentIntake: Sendable {
    /// What a transaction takes; other picture types are stored as JPEG.
    nonisolated static let acceptedTypes: [UTType] = [.image, .pdf]
    private nonisolated static let storedTypes: [UTType] = [.png, .jpeg, .gif, .webP, .pdf]
    /// One byte over the upload limit is enough for the backend to refuse the file, so a huge
    /// one is not read whole first.
    private nonisolated static let readLimit = 10 * 1024 * 1024 + 1

    /// The chosen files' bytes and types, read off the main actor under their security scope.
    /// A file that is no picture or PDF, or that cannot be read, is left out.
    @concurrent public nonisolated static func readAll(_ urls: [URL]) async -> [AttachmentUpload] {
        urls.compactMap(read)
    }

    nonisolated static func read(_ url: URL) -> AttachmentUpload? {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: readLimit) ?? Data(),
            let type = UTType(filenameExtension: url.pathExtension)
        else { return nil }
        return upload(data, name: url.lastPathComponent, type: type)
    }

    /// The bytes as the backend stores them. HEIC, TIFF and other pictures become JPEG, which it
    /// and every browser can show.
    public nonisolated static func upload(_ data: Data, name: String, type: UTType) -> AttachmentUpload? {
        guard acceptedTypes.contains(where: type.conforms(to:)) else { return nil }
        if let stored = storedTypes.first(where: type.conforms(to:)) {
            return AttachmentUpload(
                name: name, contentType: stored.preferredMIMEType ?? "application/octet-stream", data: data)
        }
        guard let jpeg = jpegData(data) else { return nil }
        let base = (name as NSString).deletingPathExtension
        return AttachmentUpload(name: base + ".jpg", contentType: "image/jpeg", data: jpeg)
    }

    /// The picture upright and as large as it was; a scan or photo stays readable.
    private nonisolated static func jpegData(_ data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0
        else { return nil }
        let output = NSMutableData()
        guard
            let destination = CGImageDestinationCreateWithData(
                output, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        // The source's own properties go along, its orientation included.
        CGImageDestinationAddImageFromSource(
            destination, source, 0, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }

    /// The file on disk, for Quick Look, in a folder of its own.
    static func temporaryCopy(_ file: AttachmentUpload) -> URL? {
        // Without the copy there is no preview, which is all this is for.
        DiagnosticLog.shared.attempt("attachment preview copy") { try HandedOutFiles.write(file.data, name: file.name) }
    }

    // MARK: Pasteboard

    /// The pasteboard types a picture or a PDF arrives in: a screenshot, a copied image, a scan.
    public static let pasteboardTypes: [NSPasteboard.PasteboardType] =
        [.pdf, .png, NSPasteboard.PasteboardType(UTType.jpeg.identifier), .tiff]

    private static let fileOptions: [NSPasteboard.ReadingOptionKey: Any] = [  // lint:allow explicit-any AppKit's own option type
        .urlReadingFileURLsOnly: true,
        .urlReadingContentsConformToTypes: acceptedTypes.map(\.identifier),
    ]

    /// The pasteboard has a picture or a PDF, as a file or as itself.
    public static func hasFiles(on pasteboard: NSPasteboard) -> Bool {
        pasteboard.canReadObject(forClasses: [NSURL.self], options: fileOptions)
            || pasteboard.availableType(from: pasteboardTypes) != nil
    }

    /// The pasteboard's pictures and PDFs: copied files, or the one picture or scan it holds.
    ///
    /// - Parameter name: the file name, without its extension, for bytes that have none.
    public static func files(on pasteboard: NSPasteboard, name: String) -> [AttachmentUpload] {
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: fileOptions) as? [URL] ?? []
        if !urls.isEmpty { return urls.compactMap(read) }
        guard let type = pasteboard.availableType(from: pasteboardTypes), let data = pasteboard.data(forType: type),
            let content = UTType(type.rawValue)
        else { return [] }
        let file = name + "." + (content.preferredFilenameExtension ?? "png")
        return upload(data, name: file, type: content).map { [$0] } ?? []
    }
}

/// One dropped picture or PDF. `file` is `nil` when it could not be read or is something else;
/// `address` then says where it is, when the drag said so.
nonisolated struct AttachmentDrop: Transferable {
    let file: AttachmentUpload?
    var address: URL?

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .pdf) { AttachmentDrop(file: AttachmentIntake.read($0.file)) }
        FileRepresentation(importedContentType: .image) { AttachmentDrop(file: AttachmentIntake.read($0.file)) }
        // A file from an app that offers its address only.
        ProxyRepresentation(importing: { (url: URL) in
            AttachmentDrop(file: url.isFileURL ? AttachmentIntake.read(url) : nil, address: url)
        })
    }
}

extension View {
    /// Edit › Paste and File › Import from iPhone put their pictures and PDFs here while this
    /// view is on screen.
    func attachmentTarget(_ attach: @escaping @MainActor ([AttachmentUpload]) -> Void) -> some View {
        modifier(AttachmentTargetModifier(attach: attach))
    }
}

private struct AttachmentTargetModifier: ViewModifier {
    let attach: @MainActor ([AttachmentUpload]) -> Void
    @State private var id = UUID()
    @Environment(\.nativeCommandTargets) private var targets

    func body(content: Content) -> some View {
        content
            // A dialog counts itself as open right after its content appears, so ask a turn later.
            .task {
                guard !Task.isCancelled else { return }
                targets?.addAttachmentTarget(id, level: VisionModalRegistry.shared.openCount, attach: attach)
            }
            .onDisappear { targets?.removeAttachmentTarget(id) }
    }
}

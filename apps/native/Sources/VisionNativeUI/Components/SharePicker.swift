import AppKit
import SwiftUI
import VisionNativeCore

/// The system share menu (Mail, Messages, AirDrop, Notes…) for files made on the spot, which a
/// `ShareLink` cannot wait for.
@MainActor @Observable final class SharePicker {
    /// The view the menu points at.
    @ObservationIgnored fileprivate weak var anchor: NSView?

    /// - Parameter files: files on disk; they stay there while another app reads them.
    func present(_ files: [URL]) {
        guard !files.isEmpty, let anchor, anchor.window != nil else { return }
        NSSharingServicePicker(items: files)
            .show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
    }

    /// Writes `data` to a file called `name` and shares that file.
    func present(_ data: Data, name: String) throws {
        present([try HandedOutFiles.write(data, name: name)])
    }
}

extension View {
    /// The share menu of `picker` opens from this view.
    func shareAnchor(_ picker: SharePicker) -> some View {
        background(ShareAnchor(picker: picker).accessibilityHidden(true))
    }
}

private struct ShareAnchor: NSViewRepresentable {
    let picker: SharePicker

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        picker.anchor = view
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { picker.anchor = view }
}

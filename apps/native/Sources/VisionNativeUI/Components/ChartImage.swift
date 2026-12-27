import AppKit
import SwiftUI
import UniformTypeIdentifiers
import VisionNativeCore

extension EnvironmentValues {
    /// The chart is drawn once for a picture: no entrance and no pointer state.
    @Entry var chartIsStill = false
}

extension View {
    /// A right click on this chart copies, saves or shares it as a picture, with its title.
    @ViewBuilder func chartImageActions(title: String, isEnabled: Bool = true) -> some View {
        if isEnabled { ChartImageActions(chart: self, title: title) } else { self }
    }
}

private struct ChartImageActions<Chart: View>: View {
    let chart: Chart
    let title: String
    @State private var size: CGSize = .zero
    @State private var share = SharePicker()
    @Environment(\.visionTheme) private var theme
    @Environment(\.visionStrings) private var strings
    @Environment(\.locale) private var locale

    var body: some View {
        chart
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .shareAnchor(share)
            .contextMenu {
                if let strings {
                    Button(strings.t(.chartCopyImage), systemImage: "doc.on.doc") { copy() }
                    Button(strings.t(.chartSaveImage), systemImage: "square.and.arrow.down") { save() }
                    Button(strings.t(.chartShareImage), systemImage: "square.and.arrow.up") {
                        if let data = image()?.png {
                            DiagnosticLog.shared.attempt("share a chart") { try share.present(data, name: fileName) }
                        }
                    }
                }
            }
    }

    private var fileName: String {
        title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-") + ".png"
    }

    /// The chart as it stands in the page, on the card's colour, at Retina size.
    private func image() -> (png: Data, image: NSImage)? {
        guard size.width > 0, size.height > 0 else { return nil }
        let renderer = ImageRenderer(
            content: VStack(alignment: .leading, spacing: 12) {
                Text(title).font(.visionDisplayHeadline).foregroundStyle(theme.foreground)
                chart.frame(width: size.width, height: size.height)
            }
            .padding(20)
            .background(theme.card)
            .environment(\.chartIsStill, true)
            .environment(\.visionTheme, theme)
            .environment(\.visionStrings, strings)
            .environment(\.locale, locale)
            .environment(\.colorScheme, theme.colorScheme))
        renderer.scale = 2
        guard let picture = renderer.cgImage,
            let png = NSBitmapImageRep(cgImage: picture).representation(using: .png, properties: [:])
        else { return nil }
        return (png, NSImage(cgImage: picture, size: NSSize(width: picture.width / 2, height: picture.height / 2)))
    }

    private func copy() {
        guard let (png, image) = image() else { return }
        let item = NSPasteboardItem()
        item.setData(png, forType: .png)
        if let tiff = image.tiffRepresentation { item.setData(tiff, forType: .tiff) }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }

    private func save() {
        guard let png = image()?.png else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = fileName
        let finish = { (response: NSApplication.ModalResponse) in
            guard response == .OK, let url = panel.url else { return }
            do { try png.write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
        }
        if let window = NSApp.keyWindow {
            panel.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(panel.runModal())
        }
    }
}

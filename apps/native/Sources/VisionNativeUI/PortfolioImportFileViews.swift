import SwiftUI
import UniformTypeIdentifiers
import VisionNativeCore

/// Statement bytes are read for the current import only; session checkpoints keep metadata.
struct PortfolioImportFileDropzone: View {
    let multiple: Bool
    var file: PortfolioImportFile? = nil
    let strings: any Localizing
    var isDisabled = false
    var maximumFiles = 100
    let onFiles: ([PortfolioImportFile]) async -> Void
    let onUnreadable: () -> Void
    var onTooMany: (() -> Void)? = nil
    var remove: (() -> Void)? = nil
    @State private var picker = false
    @State private var targeted = false
    @State private var reading = false
    @Environment(\.visionTheme) private var theme
    private var contentTypes: [UTType] {
        [.commaSeparatedText] + ["xlsx", "xls"].compactMap { UTType(filenameExtension: $0) }
    }
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: file == nil ? "doc.badge.plus" : "doc")
                .font(.system(size: 28)).foregroundStyle(file == nil ? theme.secondaryLabel : theme.primary)
                .accessibilityHidden(true)
            if let file {
                Text(verbatim: file.filename).font(.visionBody.weight(.medium)).lineLimit(1).truncationMode(.middle)
                Text("\(Int((Double(file.data.count) / 1024).rounded())) \(strings.t(.commonKb))")
                    .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                if let remove {
                    Button(strings.t(.importPageRemove), systemImage: "trash", role: .destructive, action: remove)
                        .buttonStyle(.vision(.ghost, size: .sm))
                }
            } else {
                Text(strings.t(multiple ? "portfolioImport.session.files" : "portfolioImport.dropzone"))
                    .font(.visionBody.weight(.medium))
                Text(strings.t(.importPageDropzoneOr)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
            }
            if reading { ProgressView().controlSize(.small) }
        }
            .modifier(ImportDropSurface(targeted: targeted))
            .onTapGesture { if !isDisabled && !reading { picker = true } }
            .focusable().onKeyPress(keys: [.return, .space]) { _ in
                guard !isDisabled && !reading else { return .ignored }
                picker = true
                return .handled
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel(strings.t(multiple ? "portfolioImport.session.files" : "portfolioImport.chooseFile"))
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if !isDisabled && !reading { picker = true } }
            .dropDestination(for: URL.self) { urls, _ in
                guard !isDisabled && !reading, !urls.isEmpty, urls.allSatisfy(\.isFileURL) else { return false }
                EventTask.start { await read(multiple ? urls : Array(urls.prefix(1))) }
                return true
            } isTargeted: {
                targeted = $0
            }
            .fileImporter(isPresented: $picker, allowedContentTypes: contentTypes, allowsMultipleSelection: multiple) {
                result in
                if case .success(let urls) = result { EventTask.start { await read(urls) } }
            }
            .disabled(isDisabled || reading)
    }
    private func read(_ urls: [URL]) async {
        guard !isDisabled, !reading else { return }
        guard urls.count <= maximumFiles else {
            if let onTooMany { onTooMany() } else { onUnreadable() }
            return
        }
        reading = true
        defer { reading = false }
        var files: [PortfolioImportFile] = []
        for url in urls {
            guard ["csv", "xlsx", "xls"].contains(url.pathExtension.lowercased()) else {
                onUnreadable()
                continue
            }
            guard let file = await PortfolioImportFile.read(url) else {
                onUnreadable()
                continue
            }
            files.append(file)
        }
        if !files.isEmpty { await onFiles(files) }
    }
}

struct PortfolioImportProgressView: View {
    let progress: ImportProgress
    let strings: any Localizing
    @Environment(\.visionTheme) private var theme
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if progress.phase == .complete {
                    Image(systemName: "checkmark.circle").foregroundStyle(theme.success)
                } else if progress.phase == .error {
                    Image(systemName: "xmark.circle").foregroundStyle(theme.destructive)
                } else {
                    ProgressView().controlSize(.small)
                }
                Text(progress.labelKey.map { strings.t($0) } ?? progress.phase.rawValue.capitalized)
                Spacer()
                Text("\(Int(progress.percent))%").monospacedDigit()
            }
            ProgressView(value: progress.fraction)
                .accessibilityValue("\(Int(progress.percent))%")
        }.accessibilityElement(children: .combine).padding(.vertical, 8)
    }
}

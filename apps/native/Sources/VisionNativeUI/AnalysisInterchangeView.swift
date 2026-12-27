public import SwiftUI
import UniformTypeIdentifiers
public import VisionNativeCore

public struct AnalysisInterchangeView: View, Sendable {
    let model: AnalysisWorkspaceModel
    let shell: NativeShellModel
    @State private var csvPicker = false
    @State private var workbookPicker = false
    @State private var localError: String?
    @State private var joinColumns: [String: String] = [:]
    @State private var previews: Set<String> = []
    @Environment(\.visionTheme) private var theme
    public init(model: AnalysisWorkspaceModel, shell: NativeShellModel) {
        self.model = model
        self.shell = shell
    }
    private var strings: any Localizing { shell.strings }
    private var attachments: [AnalysisAttachment] {
        (model.scenarioModel["attachments"]?.arrayValue ?? []).compactMap { try? AnalysisAttachment(raw: $0) }
    }
    private var columns: [AnalysisColumn] { model.displayedResult?.effectiveColumns ?? [] }
    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.displayedResult != nil && !model.canExport {
                Text(strings.t(.analysisExportNeedsRun)).foregroundStyle(theme.secondaryLabel)
            }
            HStack {
                Button(strings.t(.analysisExtWorkbookExport), systemImage: "tablecells") {
                    EventTask.start { await model.export(format: .xlsx) }
                }
                .disabled(!model.canExport)
                Button(strings.t(.analysisExtWorkbookImport), systemImage: "square.and.arrow.up") {
                    openPicker(workbook: true)
                }
                .fileImporter(
                    isPresented: $workbookPicker, allowedContentTypes: [UTType(filenameExtension: "xlsx") ?? .data],
                    allowsMultipleSelection: false
                ) {
                    selected($0, format: .xlsx)
                }
                Button(strings.t(.analysisExportCsv), systemImage: "square.and.arrow.down") {
                    EventTask.start { await model.export(format: .csv) }
                }
                .disabled(!model.canExport)
                Button(strings.t(.analysisAttachScenarioCsv), systemImage: "paperclip") {
                    openPicker(workbook: false)
                }
                .fileImporter(
                    isPresented: $csvPicker, allowedContentTypes: [.commaSeparatedText], allowsMultipleSelection: false
                ) {
                    selected($0, format: .csv)
                }
                if model.isInterchangeBusy { ProgressView().controlSize(.small) }
            }.buttonStyle(.visionOutline).controlSize(.small).disabled(model.isInterchangeBusy)
            Text(strings.t(.analysisExtWorkbookScope)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
            Text(strings.t(.analysisCsvSafety)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
            if let error = localError ?? model.interchangeError {
                Text(strings.t(error)).foregroundStyle(theme.destructive).textSelection(.enabled)
            }
            ForEach(attachments) { attachment in attachmentView(attachment) }
        }
    }
    private func openPicker(workbook: Bool) {
        guard (model.scenarioModel["attachments"]?.arrayValue?.count ?? 0) < 5 else {
            localError = strings.t(.analysisExtWorkbookLimit)
            return
        }
        localError = nil
        if workbook { workbookPicker = true } else { csvPicker = true }
    }
    private func selected(_ selection: Result<[URL], any Error>, format: AnalysisInterchangeFormat) {
        guard case .success(let urls) = selection, let url = urls.first else { return }
        EventTask.start {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try await Task.detached { try Data(contentsOf: url, options: .mappedIfSafe) }.value
                guard data.count <= (format == .csv ? 1_000_000 : 10_000_000) else {
                    localError = strings.t(.analysisExtWorkbookLimit)
                    return
                }
                localError = nil
                await model.importAttachment(file: .init(name: url.lastPathComponent, data: data), format: format)
            } catch { localError = error.localizedDescription }
        }
    }
    private func attachmentView(_ attachment: AnalysisAttachment) -> some View {
        let joined = (model.scenarioModel["joins"]?.arrayValue ?? []).first { $0["inputId"] == .string(attachment.id) }
        let resultColumn =
            joinColumns[attachment.id + ":result"] ?? joined?["resultColumn"]?.stringValue ?? columns.first?.id ?? ""
        let inputColumn =
            joinColumns[attachment.id + ":input"] ?? joined?["inputColumn"]?.stringValue ?? attachment.columns.first?.id
            ?? ""
        return AnalysisPanel {
            HStack(alignment: .top) {
                Text("\(attachment.fileName) · \(attachment.rows.count) \(strings.t(.analysisRows))").font(.headline)
                Spacer()
                Button(role: .destructive) {
                    model.removeAttachment(id: attachment.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.vision(.ghost, size: .iconSm))
                .accessibilityLabel(strings.t(.analysisRemoveScenario))
            }
            DisclosureGroup(
                strings.t(.analysisExtWorkbookPreview),
                isExpanded: Binding(
                    get: { previews.contains(attachment.id) },
                    set: {
                        if $0 { previews.insert(attachment.id) } else { previews.remove(attachment.id) }
                    })
            ) {
                ScrollView(.horizontal) {
                    Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                        GridRow {
                            ForEach(attachment.columns) { Text("\($0.label) (\($0.type))") }
                        }.fontWeight(.medium)
                        ForEach(Array(attachment.rows.prefix(5).enumerated()), id: \.offset) { _, row in
                            GridRow {
                                ForEach(attachment.columns) { column in
                                    Text(
                                        verbatim: AnalysisPresentation.format(
                                            value: row[column.id], type: column.type, id: column.id,
                                            numberFormat: shell.settings.numberFormat.rawValue, mode: .raw))
                                }
                            }
                        }
                    }.font(.visionCaption).monospacedDigit().textSelection(.enabled).padding(.top, 8)
                }
            }
            HStack(alignment: .top, spacing: 12) {
                joinSelect(
                    "analysis.interchange.resultField", selection: resultColumn, options: resultOptions,
                    set: { joinColumns[attachment.id + ":result"] = $0 })
                joinSelect(
                    "analysis.interchange.importedField", selection: inputColumn,
                    options: attachment.columns.map { VisionSelectOption(value: $0.id, title: $0.label) },
                    set: { joinColumns[attachment.id + ":input"] = $0 })
            }
            Text(strings.t(.analysisInterchangeMatchHint)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
            Button(strings.t(joined != nil ? "analysis.updateScenarioJoin" : "analysis.addScenarioJoin")) {
                var joins = model.scenarioModel["joins"]?.arrayValue ?? []
                joins.removeAll { $0["inputId"] == .string(attachment.id) }
                joins.append(
                    .object([
                        "inputId": .string(attachment.id), "resultColumn": .string(resultColumn),
                        "inputColumn": .string(inputColumn),
                    ]))
                model.scenarioModel["joins"] = .array(joins)
            }.buttonStyle(.visionOutline).disabled(resultColumn.isEmpty || inputColumn.isEmpty)
        }
    }
    private var resultOptions: [VisionSelectOption<String>] {
        var options: [VisionSelectOption<String>] = []
        if columns.isEmpty { options.append(VisionSelectOption(value: "", title: "—")) }
        for column in columns { options.append(VisionSelectOption(value: column.id, title: column.label ?? column.id)) }
        return options
    }
    private func joinSelect(
        _ key: String, selection: String, options: [VisionSelectOption<String>], set: @escaping (String) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(strings.t(key)).font(.visionCallout)
            nonisolated(unsafe) let apply = set  // lint:allow nonisolated-unsafe the select answers on the main actor; only the @Sendable Binding setter reads it
            VisionSelect(
                selection: Binding(get: { selection }, set: { apply($0) }), options: options,
                accessibilityLabel: strings.t(key), expands: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

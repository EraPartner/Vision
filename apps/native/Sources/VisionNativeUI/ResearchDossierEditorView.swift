import SwiftUI
import VisionNativeCore

struct ResearchDossierEditorView: View {
    let model: ResearchDossiersModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var heading: String {
        let title = model.draft?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? strings.t(.dossiersNew) : title
    }
    var body: some View {
        ResearchCard {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(heading)
                        .font(.researchCardTitle).lineLimit(2).accessibilityAddTraits(.isHeader)
                    if model.hasUnsavedChanges {
                        Text(strings.t(.dossiersUnsaved))
                            .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let detail = model.detail, model.selectedId != nil {
                        Text(
                            strings.t(.dossiersWorkspace, of: detail.workspace.rawValue) + " · "
                                + strings.t(.dossiersVersion, ["version": String(detail.version)])
                        )
                        .foregroundStyle(theme.secondaryLabel)
                    }
                }
                Spacer()
                if model.selectedId != nil {
                    Menu {
                        Button(strings.t(.dossiersExportOne), systemImage: "arrow.down.doc") {
                            EventTask.start { await model.exportOne() }
                        }
                        Divider()
                        Button(strings.t(.dossiersDelete), systemImage: "trash", role: .destructive) {
                            model.requestDelete()
                        }.disabled(model.busy)
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .menuStyle(.button).buttonStyle(.vision(.outline, size: .icon)).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel(strings.t(.dossiersEditorMenu))
                }
                Button(strings.t(.dossiersSave), systemImage: "square.and.arrow.down") { EventTask.start { await model.save() } }
                    .buttonStyle(.visionPrimary).disabled(model.busy)
            }
            VisionResponsiveColumns(weights: [3, 2], spacing: 16, loneChildSpans: false) {
                ResearchDossierField(label: strings.t(.dossiersFieldTitle)) {
                    TextField("", text: text(\.title)).textFieldStyle(.vision).accessibilityLabel(
                        strings.t(.dossiersFieldTitle)
                    )
                }
                ResearchDossierField(label: strings.t(.dossiersFieldWorkspace)) {
                    VisionSelect(
                        selection: choice(\.workspace, fallback: .research),
                        options: ResearchDossierContent.workspaces.map {
                            VisionSelectOption(value: $0, title: strings.t(.dossiersWorkspace, of: $0.rawValue))
                        }, accessibilityLabel: strings.t(.dossiersFieldWorkspace), expands: true)
                }
            }
            area("dossiers.field.question", \.question)
            area("dossiers.field.thesis", \.userThesis)
            Divider()
            VisionResponsiveColumns(weights: [1, 1], spacing: 16, loneChildSpans: false) {
                lines("dossiers.field.assumptions", \.assumptions, .assumptions)
                lines("dossiers.field.openQuestions", \.openQuestions, .openQuestions)
            }
            Divider()
            area("dossiers.field.conclusion", \.conclusion, height: 120)
            ResearchDossierField(label: strings.t(.dossiersFieldReviewDate)) {
                VisionDateField(
                    day: PlannedDay(ymd: model.draft?.reviewDate, calendar: PlannedDates.local), placeholder: strings.t(.dossiersFieldReviewDate),
                    allowClear: true,
                    settings: shell.settings, strings: strings, calendar: PlannedDates.local
                ) { model.draft?.reviewDate = $0?.ymd }.submitScope()
            }.frame(maxWidth: 280)
        }
    }
    private func choice<Value>(_ path: WritableKeyPath<ResearchDossierContent, Value>, fallback: Value) -> Binding<Value> {
        Binding(get: { model.draft?[keyPath: path] ?? fallback }, set: { model.draft?[keyPath: path] = $0 })
    }
    private func text(_ path: WritableKeyPath<ResearchDossierContent, String>) -> Binding<String> {
        Binding(get: { model.draft?[keyPath: path] ?? "" }, set: { model.draft?[keyPath: path] = $0 })
    }
    private func area(_ key: String, _ path: WritableKeyPath<ResearchDossierContent, String>,
        height: CGFloat = VisionControlMetrics.textAreaMinHeight)
        -> some View
    {
        ResearchDossierField(label: strings.t(key)) {
            ResearchDossierTextArea(text: text(path), label: strings.t(key), height: height)
        }
    }
    private func lines(
        _ key: String, _ path: WritableKeyPath<ResearchDossierContent, [String]>, _ field: ResearchDossierLinesField
    ) -> some View {
        ResearchDossierField(label: strings.t(key)) {
            ResearchDossierTextArea(
                text: Binding(
                    get: { model.draft?[keyPath: path].joined(separator: "\n") ?? "" },
                    set: {
                        model.setLines(field, raw: $0)
                    }), label: strings.t(key), height: 80)
        }
    }
}

struct ResearchDossierField<Content: View>: View {
    let label: String
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.visionCaption.weight(.medium))
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
struct ResearchDossierTextArea: View {
    @Binding var text: String
    let label: String
    /// `Textarea`: `min-h-20`; `rows={5}` on the conclusion.
    var height: CGFloat = VisionControlMetrics.textAreaMinHeight
    @FocusState private var focused: Bool
    var body: some View {
        TextEditor(text: $text).focused($focused).visionTextEditor(isFocused: focused, minHeight: height)
            .frame(height: height).accessibilityLabel(label)
    }
}

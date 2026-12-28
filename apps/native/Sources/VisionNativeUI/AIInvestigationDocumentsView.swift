import SwiftUI
import VisionNativeCore

struct AIInvestigationDocumentsView: View {
    let model: AIInvestigationModel
    let shell: NativeShellModel
    @State private var isExpanded = false
    @State private var pendingDelete: AIResearchDocument?
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var calendar: Calendar { Calendar(identifier: .gregorian) }
    private var summary: String {
        let count = strings.t(.aiResearchDocumentCount, ["count": String(model.documents.count)])
        guard !model.dateFrom.isEmpty || !model.dateTo.isEmpty else { return count }
        return count + " · " + (model.dateFrom.isEmpty ? "…" : model.dateFrom) + " – "
            + (model.dateTo.isEmpty ? "…" : model.dateTo)
    }
    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Button(strings.t(.aiResearchAddDocument), systemImage: "paperclip") {
                        EventTask.start { await model.uploadPickedDocument() }
                    }.disabled(model.busy)
                    Text(strings.t(.aiResearchDocumentCount, ["count": String(model.documents.count)]))
                        .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                }
                if !model.documents.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(model.documents, id: \.id) { document in
                            documentRow(document)
                            Divider()
                        }
                    }
                }
                Text(
                    strings.t(
                        "aiResearch.effectivePreferences",
                        [
                            "currency": model.resolvedCurrency.rawValue,
                            "benchmark": model.resolvedBenchmark ?? strings.t(.aiResearchNoBenchmark),
                        ])
                )
                .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                HStack(alignment: .top, spacing: 16) {
                    dateField(
                        "aiResearch.dateFrom", value: Binding(get: { model.dateFrom }, set: { model.dateFrom = $0 }))
                    dateField("aiResearch.dateTo", value: Binding(get: { model.dateTo }, set: { model.dateTo = $0 }))
                }
            }.padding(.top, 12)
        } label: {
            // `DisclosureSummary className="flex flex-wrap items-baseline gap-x-2"`: the title and
            // its footnote summary on one line, wrapping only when the row is too narrow.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 8) { evidenceTitle; evidenceSummary }
                VStack(alignment: .leading, spacing: 4) { evidenceTitle; evidenceSummary }
            }
        }
        .padding(.vertical, 10)
        .visionAlert(
            title: strings.t(.aiResearchDeleteDocument),
            message: { strings.t(.aiResearchDeleteDocumentConfirm, ["name": $0.title]) },
            item: $pendingDelete
        ) { document in
            VisionDialogAction(strings.t(.commonCancel), role: .cancel) { pendingDelete = nil }
            VisionDialogAction(strings.t(.commonDelete), role: .destructive) {
                pendingDelete = nil
                EventTask.start { await model.deleteDocumentConfirmed(document.id) }
            }
        }
    }
    private func documentRow(_ document: AIResearchDocument) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "doc.text").foregroundStyle(theme.secondaryLabel).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(document.title).font(.visionCallout)
                Text(strings.t(.aiResearchDocumentStatus, of: document.extractionStatus.rawValue)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                if document.isCutOff {
                    Text(strings.t(.aiResearchDocumentCutOff)).font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                }
            }
            Spacer(minLength: 12)
            Button {
                pendingDelete = document
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.vision(.ghost, size: .iconSm)).foregroundStyle(theme.destructive)
            .accessibilityLabel(strings.t(.aiResearchDeleteDocument) + ": " + document.title)
        }.padding(.vertical, 10)
    }
    private var evidenceTitle: some View {
        Text(strings.t(.aiResearchEvidenceOptions)).font(.visionCallout.weight(.medium))
    }
    private var evidenceSummary: some View {
        Text(summary).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
    }
    private func dateField(_ key: String, value: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(strings.t(key)).font(.visionCaption)
            VisionDateField(
                day: PlannedDay(ymd: value.wrappedValue, calendar: calendar), placeholder: strings.t(key),
                allowClear: true,
                settings: shell.settings, strings: strings, calendar: calendar,
                onChange: { value.wrappedValue = $0?.ymd ?? "" }
            )
            .accessibilityLabel(strings.t(key))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

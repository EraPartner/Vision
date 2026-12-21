import SwiftUI
import VisionNativeCore

struct ResearchDossierLinksView: View {
    let model: ResearchDossiersModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    var body: some View {
        ResearchCard(title: strings.t(.dossiersLinks)) {
            Text(strings.t(.dossiersLinksHint)).font(.visionCallout).foregroundStyle(theme.secondaryLabel)
            ForEach(model.detail?.linkDetails.filter { $0.status == .deleted } ?? []) { item in
                ResearchDossierMessage(
                    text: strings.t(.dossiersDeletedLink, ["label": item.labelSnapshot, "id": item.historicalId]),
                    kind: .info
                ) {}
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    categories.frame(minWidth: 180)
                    investments.frame(minWidth: 180)
                    analyses.frame(minWidth: 180)
                }
                VStack(alignment: .leading, spacing: 12) {
                    categories
                    investments
                    analyses
                }
            }
        }
    }
    private var categories: some View {
        ResearchDossierLinkPicker(
            label: strings.t(.dossiersLinkCategories), items: model.categories,
            selected: model.draft?.links.categoryIds ?? [],
            hasError: model.pickerErrors["categories"] != nil, shell: shell
        ) {
            model.toggleLink(category: $0)
        }
    }
    private var investments: some View {
        ResearchDossierLinkPicker(
            label: strings.t(.dossiersLinkInvestments), items: model.investments,
            selected: model.draft?.links.investmentIds ?? [],
            hasError: model.pickerErrors["investments"] != nil, shell: shell
        ) {
            model.toggleLink(investment: $0)
        }
    }
    private var analyses: some View {
        ResearchDossierLinkPicker(
            label: strings.t(.dossiersLinkAnalyses), items: model.analyses,
            selected: model.draft?.links.savedAnalysisIds ?? [], hasError: model.pickerErrors["analyses"] != nil,
            shell: shell
        ) {
            model.toggleLink(analysis: $0)
        }
    }
}

struct ResearchDossierLinkPicker<ID: Hashable & Sendable>: View {
    let label: String
    let items: [ResearchDossierPickerItem<ID>]
    let selected: [ID]
    let hasError: Bool
    let shell: NativeShellModel
    let toggle: (ID) -> Void
    @State private var query = ""
    @State private var isExpanded = false
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    private var visible: [ResearchDossierPickerItem<ID>] {
        let filter = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(with: .current)
        return items.filter { $0.label.lowercased(with: .current).contains(filter) }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if hasError { Text(strings.t(.dossiersLinksError)).font(.visionCaption).foregroundStyle(theme.destructive) }
            DisclosureGroup(isExpanded: $isExpanded) {
                VStack(alignment: .leading, spacing: 10) {
                    if items.count > 8 {
                        TextField(strings.t(.dossiersSearchLinks, ["type": label]), text: $query)
                            .textFieldStyle(.vision).accessibilityLabel(
                                strings.t(.dossiersSearchLinks, ["type": label]))
                    }
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(visible) { item in
                                Toggle(
                                    item.label,
                                    isOn: Binding(get: { selected.contains(item.id) }, set: { _ in toggle(item.id) })
                                )
                                .toggleStyle(.visionCheckbox).frame(maxWidth: .infinity, alignment: .leading)
                            }
                            if !hasError && visible.isEmpty {
                                Text(strings.t(.dossiersNoMatchingLinks)).font(.visionCaption).foregroundStyle(
                                    theme.secondaryLabel)
                            }
                        }.padding(.vertical, 5)
                    }.frame(maxHeight: 224)
                }.padding(.top, 8)
            } label: {
                HStack(spacing: 6) {
                    Text(label).font(.visionCallout.weight(.medium))
                    Text(strings.t(.dossiersLinksSelected, ["count": String(selected.count)])).font(.visionCaption)
                        .foregroundStyle(theme.secondaryLabel)
                }
            }.padding(12).background(theme.foreground.opacity(0.025), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md))
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ResearchDossierHistoryView: View {
    let model: ResearchDossiersModel
    let shell: NativeShellModel
    @Environment(\.visionTheme) private var theme
    private var strings: any Localizing { shell.strings }
    var body: some View {
        ResearchCard(title: strings.t(.dossiersHistory)) {
            if model.historyLoading { ProgressView().accessibilityLabel(strings.t(.commonLoading)) }
            if model.historyError != nil {
                ResearchDossierMessage(text: strings.t(.dossiersHistoryError), kind: .error) {}
            }
            ForEach(model.history) { version in
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(
                            strings.t(.dossiersVersion, ["version": String(version.version)]) + " · "
                                + timestamp(version.createdAt)
                        )
                        .font(.visionCallout.weight(.medium))
                        Text(
                            version.snapshot.conclusion.isEmpty
                                ? strings.t(.dossiersNoConclusion) : version.snapshot.conclusion
                        )
                        .font(.visionCaption).foregroundStyle(theme.secondaryLabel)
                    }
                    Spacer()
                    Button(strings.t(.dossiersRestore), systemImage: "arrow.counterclockwise") {
                        model.requestRestore(version.version)
                    }
                    .buttonStyle(.vision(.outline, size: .sm))
                    .disabled(model.busy || version.version == model.detail?.version)
                }.padding(.vertical, 6)
                if version.version != model.history.last?.version { Divider() }
            }
        }
    }
    private func timestamp(_ text: String) -> String {
        guard let date = VisionFormat.parseTimestamp(text) else { return text }
        // Version history uses host locale/timezone, independently of the app date setting.
        let locale = Locale.current
        let timeZone = TimeZone.current
        let formatter = FormatterCache.shared("dossierHistory|\(locale.identifier)|\(timeZone.identifier)") {
            () -> DateFormatter in
            let made = DateFormatter()
            made.locale = locale
            made.timeZone = timeZone
            made.setLocalizedDateFormatFromTemplate("yMdjms")
            return made
        }
        return formatter.string(from: date)
    }
}

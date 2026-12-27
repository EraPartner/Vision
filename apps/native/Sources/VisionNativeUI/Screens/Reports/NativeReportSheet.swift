public import SwiftUI
public import VisionNativeCore

/// Shared native equivalent of features/reports/ExportDialog.tsx.
public struct NativeReportSheet: View, Sendable {
    @Bindable private var model: NativeReportModel
    private let strings: any Localizing
    @Environment(\.visionTheme) private var theme
    public init(model: NativeReportModel, strings: any Localizing) {
        self.model = model
        self.strings = strings
    }
    /// `ExportDialog.tsx`: `DialogContent max-w-lg` with stacked `gap-5` sections, each led
    /// by a `type-headline` label, option rows on a list surface, and a right-aligned footer.
    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VisionDialogHeader(
                title: strings.t(.exportTitle), description: strings.t(.exportDescription),
                closeLabel: strings.t(.commonClose), onClose: { if !model.isSubmitting { model.close() } }
            )
            .padding([.horizontal, .top], 24).padding(.bottom, 20)
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 8) {
                        sectionLabel(strings.t(.exportReportType))
                        // ExportDialog's `SegmentedControl`, not the system accent-coloured picker.
                        VisionSegmentedControl(
                            selection: Binding(get: { model.type }, set: { value in model.setType(value) }),
                            values: NativeReportType.allCases, title: { strings.t($0.labelKey) }
                        )
                        .accessibilityLabel(strings.t(.exportReportType))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    periodSection
                    sectionsSection
                    HStack(spacing: 12) {
                        sectionLabel(strings.t(.exportCurrency))
                        Spacer(minLength: 0)
                        Picker(strings.t(.exportCurrency), selection: $model.currency) {
                            ForEach(NativeReportForm.currencies, id: \.self) { currency in
                                Text(currency.rawValue).tag(currency)
                            }
                        }.labelsHidden().frame(width: 128)
                    }
                    if let exclusions = model.exclusions,
                        !exclusions.excludedCategoryIds.isEmpty || !exclusions.excludedRecipientIds.isEmpty
                    {
                        Text(
                            strings.t(
                                "export.exclusionsSummary",
                                [
                                    "categories": String(exclusions.excludedCategoryIds.count),
                                    "recipients": String(exclusions.excludedRecipientIds.count),
                                ])
                        ).font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.padding(.horizontal, 24).padding(.bottom, 4).frame(maxWidth: .infinity, alignment: .leading)
            }
            VisionDialogFooter {
                Button(strings.t(.commonCancel)) { model.close() }
                    .buttonStyle(.visionOutline).keyboardShortcut(.cancelAction).disabled(model.isSubmitting)
                Button {
                    EventTask.start { await model.submit() }
                } label: {
                    HStack(spacing: 6) {
                        if model.isSubmitting {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: "arrow.down.doc").accessibilityHidden(true)
                        }
                        Text(model.isSubmitting ? strings.t(.exportDownloading) : strings.t(.exportDownload))
                    }
                }.buttonStyle(.visionPrimary).keyboardShortcut(.defaultAction).disabled(!model.canSubmit)
            }.padding(24)
        }.visionDialogFrame(width: 512, height: 660)
            .onDisappear { model.didDisappear() }
    }
    private func sectionLabel(_ text: String) -> some View {
        Text(text).font(.headline).foregroundStyle(theme.foreground).accessibilityAddTraits(.isHeader)
    }
    /// The web `List` surface the radio and checkbox rows sit on.
    private func optionList<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .frame(maxWidth: .infinity, alignment: .leading)
            .visionCardBackground()
    }
    private var periodSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionLabel(strings.t(.exportPeriod))
            optionList {
                Picker(strings.t(.exportPeriod), selection: $model.periodPreset) {
                    ForEach(NativeReportPeriodPreset.allCases) { preset in
                        Text(strings.t(preset.labelKey)).tag(preset)
                    }
                }.pickerStyle(.radioGroup).labelsHidden().padding(.horizontal, 16).padding(.vertical, 12)
            }
            if model.periodPreset == .year {
                HStack(spacing: 12) {
                    Text(strings.t(.exportPeriodYearLabel)).font(.visionCallout.weight(.medium))
                    TextField(strings.t(.exportPeriodYearLabel), text: $model.customYear)
                        .textFieldStyle(.vision).frame(width: 112)
                        .accessibilityLabel(strings.t(.exportPeriodYearLabel))
                        .onSubmit { EventTask.start { await model.submit() } }
                }.padding(.top, 4)
                if model.customYearInvalid {
                    Text(strings.t(.exportPeriodYearInvalid, ["max": String(model.maxYear)]))
                        .font(.visionFootnote).foregroundStyle(theme.destructive)
                }
            }
            if model.periodPreset == .custom {
                HStack(alignment: .top, spacing: 12) {
                    NativeReportDateField(title: strings.t(.exportPeriodFrom), value: $model.customFrom)
                    NativeReportDateField(title: strings.t(.exportPeriodTo), value: $model.customTo)
                }.padding(.top, 4)
                if model.customRangeInvalid {
                    Text(strings.t(.exportPeriodInvalidRange)).font(.visionFootnote).foregroundStyle(theme.destructive)
                }
            }
        }
    }
    private var sectionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                sectionLabel(strings.t(.exportSections))
                Spacer(minLength: 0)
                NativeReportAllSectionsCheckbox(
                    title: strings.t(.exportSectionsAll), all: model.allSectionsSelected,
                    some: model.someSectionsSelected,
                    change: { model.setAllSections(!model.allSectionsSelected) }
                ).fixedSize()
            }
            optionList {
                ForEach(Array(model.sections.enumerated()), id: \.element.id) { index, section in
                    if index > 0 { Divider() }
                    Toggle(
                        strings.t(section.labelKey),
                        isOn: Binding(
                            get: { model.selectedSections.contains(section.id) },
                            set: { model.setSection(section.id, selected: $0) })
                    )
                    .toggleStyle(.visionCheckbox).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                }
            }
        }
    }
}

private struct NativeReportDateField: View {
    let title: String
    @Binding var value: String
    private var selection: Binding<Date> {
        Binding(
            get: {
                let pieces = value.split(separator: "-").compactMap { Int($0) }
                guard pieces.count == 3 else { return Date() }
                return PlannedDates.local.date(from: DateComponents(year: pieces[0], month: pieces[1], day: pieces[2]))
                    ?? Date()
            }, set: { value = NativeReportForm.day($0, calendar: PlannedDates.local) })
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.visionCallout.weight(.medium))
            DatePicker(title, selection: selection, displayedComponents: .date).datePickerStyle(.compact)
                .labelsHidden()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

import SwiftUI
import VisionNativeCore

extension TaxProfileSheet {
    var sourcesStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            intro("incomeSources")
            Text(strings.t(.taxProfileSectionIncomeSourcesNote)).font(.visionFootnote).foregroundStyle(
                theme.secondaryLabel)
            HStack {
                Text(strings.t(.taxProfileSectionIncomeSourcesCategoriesLabel)).font(.headline)
                Spacer()
                Text("\(selectedCategoryIds.count) \(strings.t(.taxProfileSectionIncomeSourcesSelected))").font(
                    .visionFootnote)
                if !selectedCategoryIds.isEmpty {
                    Button(strings.t(.commonClear)) { model.edit { $0.set(["taxIncomeCategoryIds"], .array([])) } }
                        .buttonStyle(.vision(.ghost, size: .xs))
                }
            }
            TextField(strings.t(.taxProfileSectionIncomeSourcesSearchPlaceholder), text: $model.categorySearch)
                .textFieldStyle(.vision)
            if model.categoriesLoading { ProgressView() }
            if let error = model.categoriesError {
                Text(verbatim: error).foregroundStyle(theme.destructive)
                Button(strings.t(.commonRetry)) { EventTask.start { await model.loadCategories() } }
                    .buttonStyle(.visionOutline)
            }
            if model.categories.isEmpty && !model.categoriesLoading {
                Text(strings.t(.taxProfileSectionIncomeSourcesEmpty)).foregroundStyle(theme.secondaryLabel)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(
                        model.categories.filter {
                            model.categorySearch.isEmpty
                                || $0.path.joined(separator: " / ").localizedCaseInsensitiveContains(
                                    model.categorySearch)
                        }, id: \.id
                    ) { category in
                        Toggle(
                            category.path.joined(separator: " / "),
                            isOn: Binding(
                                get: { selectedCategoryIds.contains(category.id) },
                                set: { enabled in
                                    var ids = selectedCategoryIds
                                    if enabled { ids.append(category.id) } else { ids.removeAll { $0 == category.id } }
                                    model.edit {
                                        $0.set(["taxIncomeCategoryIds"], .array(ids.map { .number(Decimal($0.rawValue)) }))
                                    }
                                })
                        ).toggleStyle(.visionCheckbox)
                    }
                }.padding(.vertical, 8)
            }.frame(height: 260)
        }
    }
    var selectedCategoryIds: [CategoryID] {
        (draft.get(["taxIncomeCategoryIds"])?.arrayValue ?? []).compactMap {
            $0.decimalValue.map { CategoryID(NSDecimalNumber(decimal: $0).intValue) }
        }
    }
    // Split into small groups: one ViewBuilder block with about twenty children crashed the
    // debug build (SIGSEGV copying a Toggle in the parameter-pack buildBlock).
    var exemptionsStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            Group { dependentsGroup }
            Divider()
            Group { otherDeductionsHeader }
            Group { savingsDeductions }
            Group { householdDeductions }
        }
    }
    @ViewBuilder private var dependentsGroup: some View {
        intro("exemptions")
        dependentCount("tax.profile.field.children", key: "children", maximum: 5)
        if dependent("children") > 0 {
            dependentCount(
                "tax.profile.field.childrenDisabled", key: "childrenDisabled", maximum: dependent("children"),
                optionalBadge: true)
        }
        dependentCount("tax.profile.field.others", key: "otherPersons", maximum: 3, optionalBadge: true)
        if dependent("otherPersons") > 0 {
            dependentCount(
                "tax.profile.field.othersDisabled", key: "otherPersonsDisabled", maximum: dependent("otherPersons"),
                optionalBadge: true)
        }
    }
    @ViewBuilder private var otherDeductionsHeader: some View {
        Text(strings.t(.taxProfileSectionOtherDeductionsTitle)).font(.headline)
        partnerPicker
    }
    @ViewBuilder private var savingsDeductions: some View {
        deduction("personalPensionContributions", eligibility: "pensionEligible")
        choice(
            "tax.profile.pensionScheme.title", path: partnerPath + ["reductions", "pensionScheme"],
            values: ["1050", "1350"], prefix: "tax.profile.pensionScheme.",
            labels: ["1050": "tax.profile.pensionScheme.standard", "1350": "tax.profile.pensionScheme.alternative"])
        deduction("employeeGroupInsuranceContributions", eligibility: "employeeGroupInsuranceEligible")
        deduction("lifeInsurancePremiums", eligibility: "lifeInsuranceEligible")
        deduction("charitableDonations", eligibility: "charitableDonationsEligible")
    }
    @ViewBuilder private var householdDeductions: some View {
        deduction("childcareCosts", eligibility: "childcareEligible")
        number(
            "tax.profile.field.childcareEligibleDays", path: partnerPath + ["reductions", "childcareEligibleDays"],
            integer: true)
        deduction("domesticHelpCosts", eligibility: "domesticHelpEligible")
        number(
            "tax.profile.field.serviceVoucherSpend", path: partnerPath + ["reductions", "serviceVoucherSpend"],
            optional: true, clampMinimum: 0)
        toggle(
            "tax.profile.flag.serviceVoucherEligible", path: partnerPath + ["reductions", "serviceVoucherEligible"])
        toggle("tax.profile.field.isolatedParent.label", path: partnerPath + ["isIsolatedParent"])
        Text(strings.t(.taxProfileFieldIsolatedParentDesc)).font(.visionFootnote).foregroundStyle(
            theme.secondaryLabel)
    }
    func deduction(_ fieldName: String, eligibility: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            number("tax.profile.field.\(fieldName)", path: partnerPath + ["reductions", fieldName])
            toggle("tax.profile.flag.\(eligibility)", path: partnerPath + ["reductions", eligibility], fallback: false)
        }
    }
    func dependent(_ key: String) -> Int {
        draft.get(["dependents", key])?.decimalValue.map { NSDecimalNumber(decimal: $0).intValue } ?? 0
    }
    func dependentCount(_ label: String, key: String, maximum: Int, optionalBadge: Bool = false) -> some View {
        field(label, optionalBadge: optionalBadge) {
            VisionSelect(
                selection: Binding(
                    get: { dependent(key) },
                    set: { value in
                        model.edit { $0.setDependent(key, count: value) }
                    }),
                options: Array(Set(Array(0...max(0, maximum)) + [dependent(key)])).sorted().map { count in
                    VisionSelectOption(value: count, title: count == 0 ? strings.t(.commonNone) : String(count))
                },
                accessibilityLabel: strings.t(label), expands: true)
        }
    }
}

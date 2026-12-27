import SwiftUI
import VisionNativeCore

extension TaxProfileSheet {
    var incomeStep: some View {
        VStack(alignment: .leading, spacing: 18) {
            intro("income")
            partnerPicker
            Text(strings.t(.taxHouseholdActivitiesTitle, ["partner": label(model.partner)])).font(.headline)
            let activities = draft.get(partnerPath + ["activities"])?.arrayValue ?? []
            ForEach(TaxProfileRow.rows(activities)) { row in
                activityRow(row.index, row.value, removable: model.partner == .b || activities.count > 1)
            }
            Button(strings.t(.taxHouseholdActivityAdd)) { model.edit { $0.addActivity(partner: model.partner) } }
                .buttonStyle(.visionOutline)
            Divider()
            Text(strings.t(.taxProfileSectionProfessionalExpensesTitle)).font(.headline)
            ForEach(draft.expenseCategories(model.partner), id: \.self) { category in
                expenseChoice(category)
            }
            number(
                "tax.profile.field.otherTaxableIncome", path: partnerPath + ["otherTaxableIncome"], optionalBadge: true)
            number("tax.profile.field.alimonyPaid", path: partnerPath + ["alimonyPaid"])
            number("tax.profile.field.unionDues", path: partnerPath + ["unionDues"])
            number(
                "tax.household.field.birthYear", path: partnerPath + ["birthYear"], integer: true, optional: true,
                bounds: 1900...2200, optionalBadge: true)
            toggle(
                "tax.household.field.disability", path: partnerPath + ["isDisabled"],
                variables: ["partner": label(model.partner)])
        }
    }
    func activityRow(_ index: Int, _ activity: TaxValue, removable: Bool) -> some View {
        let path = partnerPath + ["activities", String(index)]
        let kind = TaxActivityKind(activity["kind"]) ?? .employee
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(strings.t(.taxHouseholdActivityKindLabel, ["n": String(index + 1)]))
                    .foregroundStyle(theme.foreground)
                VisionSelect(
                    selection: Binding(
                        get: { kind },
                        set: { value in
                            model.edit { $0.setActivityKind(partner: model.partner, index: index, kind: value) }
                        }),
                    options: TaxActivityKind.allCases.map { kind in
                        VisionSelectOption(
                            value: kind, title: strings.t("tax.household.activity.kind.\(kind.rawValue)"))
                    },
                    accessibilityLabel: strings.t(.taxHouseholdActivityKindLabel, ["n": String(index + 1)]))
                if removable {
                    Button {
                        model.edit { $0.removeActivity(partner: model.partner, index: index) }
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.vision(.ghost, size: .iconSm))
                    .accessibilityLabel(strings.t(.taxHouseholdActivityRemove, ["n": String(index + 1)]))
                }
            }
            Text(strings.t("tax.household.activity.kind.\(kind.rawValue).desc")).font(.visionFootnote).foregroundStyle(
                theme.secondaryLabel)
            if kind == .pension {
                choice(
                    "tax.household.activity.pensionKind", path: path + ["pensionKind"],
                    values: ["other", "statutory_from_legal_age", "survivor_or_transition"],
                    prefix: "tax.household.activity.pensionKind.",
                    labels: ["": "tax.household.activity.pensionKind.none"])
                Text(strings.t(.taxHouseholdActivityPensionKindDesc)).font(.visionFootnote).foregroundStyle(
                    theme.secondaryLabel)
                if let pensionKind = activity["pensionKind"]?.stringValue {
                    Text(strings.t("tax.household.activity.pensionKind.\(pensionKind).desc")).font(.visionFootnote)
                        .foregroundStyle(theme.secondaryLabel)
                }
            }
            number(
                kind == .netProfessionalAmount
                    ? "tax.household.activity.netIncome" : "tax.profile.field.grossAnnualIncome",
                path: path + [kind.incomeField])
            if kind.paysOwnContributions {
                number(
                    "tax.household.activity.socialContributions", path: path + ["socialContributionsPaid"],
                    optional: true, optionalBadge: true)
            }
            HStack(alignment: .top) {
                date("tax.household.activity.startDate", path: path + ["startDate"], optionalBadge: true)
                date("tax.household.activity.endDate", path: path + ["endDate"], optionalBadge: true)
            }
        }.padding(12).background(theme.muted.opacity(0.4), in: RoundedRectangle(cornerRadius: DesignTokens.Radius.md))
    }
    /// The method with an amount of the user's own; the other is the lump sum.
    private static let actualExpenses = "actual"
    func expenseChoice(_ category: String) -> some View {
        let path = partnerPath + ["professionalExpenses", category]
        let method = draft.get(path + ["method"])?.stringValue ?? "lump_sum"
        return VStack(alignment: .leading, spacing: 10) {
            if draft.expenseCategories(model.partner).count > 1 {
                Text(strings.t("tax.household.expenseCategory.\(category)")).font(.visionCallout.weight(.medium))
            }
            VisionSegmentedControl(
                selection: Binding(
                    get: { method },
                    set: { value in
                        model.edit {
                            $0.set(path + ["method"], .string(value))
                            if $0.get(path + ["actualAmount"]) == nil { $0.set(path + ["actualAmount"], .number(0)) }
                        }
                    }),
                options: [
                    VisionSegmentOption(value: "lump_sum", title: strings.t(.taxProfileProfExpLumpLabel)),
                    VisionSegmentOption(value: Self.actualExpenses, title: strings.t(.taxProfileProfExpActualLabel)),
                ]
            ).accessibilityLabel(strings.t(.taxProfileSectionProfessionalExpensesTitle))
            Text(strings.t(method == Self.actualExpenses ? "tax.profile.profExp.actual.desc" : "tax.profile.profExp.lump.desc"))
                .font(.visionFootnote).foregroundStyle(theme.secondaryLabel)
            if method == Self.actualExpenses {
                number("tax.profile.field.actualProfessionalExpenses", path: path + ["actualAmount"])
            }
        }
    }
}

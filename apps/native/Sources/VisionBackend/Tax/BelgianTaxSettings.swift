import Foundation

/// `settings.ts`, `profileDefaults.ts`, `overview.ts` and `recordedIncomeAttribution.ts`: the
/// stored tax settings read into a household, and the overview a tax year's screen shows.
enum HouseholdTaxSettings {
    static let householdKey = "belgian_tax_household_v2"
    static let snapshotsKey = "belgian_tax_household_snapshots_v2"
    static let snapshotMetaKey = "belgian_tax_profile_snapshot_meta_v1"

    private static func object(_ pairs: [(String, WireValue)]) -> WireValue { .object(WireObject(pairs)) }

    /// `DEFAULT_BELGIAN_TAX_PROFILE`.
    static let defaultProfile: WireObject = {
        let zero = WireValue.number(0)
        let no = WireValue.bool(false)
        return WireObject([
            ("profileConfigured", no), ("employmentType", .string("employee")), ("grossAnnualIncome", zero),
            ("professionalExpenseMethod", .string("lump_sum")), ("actualProfessionalExpenses", zero),
            ("communalSurchargePercent", .number(7)), ("region", .string("flanders")), ("dependentChildren", zero),
            ("dependentChildrenUnder3", zero), ("dependentChildrenDisabled", zero), ("dependentOtherPersons", zero),
            ("dependentOtherPersonsDisabled", zero), ("isDisabled", no), ("isSpouseDisabled", no),
            ("isIsolatedParent", no), ("cadastralIncome", zero), ("additionalResidences", .array([])),
            ("otherTaxableIncome", zero), ("alimonyPaid", zero), ("personalPensionContributions", zero),
            ("pensionScheme", .string("1050")), ("pensionEligible", no), ("lifeInsurancePremiums", zero),
            ("lifeInsuranceEligible", no), ("mortgageInterestPaid", zero), ("mortgageCapitalRepaid", zero),
            ("mortgageIsPrimaryResidence", no), ("charitableDonations", zero), ("charitableDonationsEligible", no),
            ("childcareCosts", zero), ("childcareEligibleDays", zero), ("childcareEligible", no),
            ("employeeGroupInsuranceContributions", zero), ("employeeGroupInsuranceEligible", no), ("unionDues", zero),
            ("medicalExpenses", zero), ("domesticHelpCosts", zero), ("domesticHelpEligible", no),
            ("serviceVoucherCount", zero), ("serviceVoucherEligible", no), ("filingStatus", .string("single")),
            ("spouseProfessionalIncome", zero), ("annualDividendIncome", zero), ("annualSavingsInterest", zero),
            ("taxIncomeCategoryIds", .array([])), ("taxYear", .number(BelgianTaxTable.latestYear)),
        ])
    }()

    /// `hasMeaningfulBelgianTaxData(profile)`.
    static func hasMeaningfulData(_ profile: WireObject) -> Bool {
        if profile["profileConfigured"] == .bool(true) { return true }
        let keys = [
            "grossAnnualIncome", "otherTaxableIncome", "cadastralIncome", "dependentChildren", "dependentOtherPersons",
            "actualProfessionalExpenses",
        ]
        return keys.contains { (profile[$0] ?? .null).wireNumber > 0 }
    }

    /// `{ ...base, ...overrides }`.
    private static func merged(_ base: WireObject, _ overrides: WireObject) -> WireObject {
        var result = base
        for (key, value) in overrides.entries { result[key] = value }
        return result
    }

    private static func issues(_ failure: ValidationFailure) -> WireValue {
        .array(
            failure.issues.map { issue in
                let path = issue.path.map(\.text).joined(separator: ".")
                return .string((path.isEmpty ? "(root)" : path) + ": " + issue.message)
            })
    }

    /// `defaultHousehold(defaults)`.
    static func defaultHousehold(_ defaults: WireObject) throws -> WireObject {
        var household = try HouseholdMigration.upgrade(defaults)
        household["migratedFrom"] = nil
        return household
    }

    /// `StoredBelgianTaxSettings`.
    struct Stored {
        var defaults: WireObject
        var profile: WireObject
        var hasProfile: Bool
        var snapshotsV1: WireValue?
        var householdV2: WireValue?
        var snapshotsV2: WireValue?
    }

    /// `LoadedHouseholdSettings`.
    struct Loaded {
        var household: WireObject
        var snapshots: WireObject
        var writeHousehold = false
        var writeSnapshots = false
        var warnings: [WireObject] = []

        var storedValueInvalid: Bool { warnings.contains { $0["kind"] == .string("invalid_stored") } }

        var jsonValue: WireValue {
            .object(
                WireObject([
                    ("household", .object(household)), ("snapshots", .object(snapshots)),
                    ("writeHousehold", .bool(writeHousehold)), ("writeSnapshots", .bool(writeSnapshots)),
                    ("storedValueInvalid", .bool(storedValueInvalid)), ("warnings", .array(warnings.map(WireValue.object))),
                ]))
        }
    }

    private static func present(_ value: WireValue?) -> WireValue? { value == .null ? nil : value }

    private static func normalizedSnapshots(_ value: WireValue?, _ defaults: WireObject) -> WireObject {
        var result = WireObject()
        guard let snapshots = value?.objectValue else { return result }
        for (key, snapshot) in snapshots.entries {
            let year = NumberText.fromString(key)
            guard year.isFinite, year.rounded(.down) == year, let snapshot = snapshot.objectValue else { continue }
            var profile = merged(defaults, HouseholdMigration.withoutNullFields(snapshot))
            profile["taxYear"] = .number(year)
            result[NumberText.text(year)] = .object(profile)
        }
        return result
    }

    /// `loadHouseholdSettings(stored)`.
    static func load(_ stored: Stored) throws -> Loaded {
        let profile = merged(stored.defaults, HouseholdMigration.withoutNullFields(stored.profile))
        func upgradeProfile() throws -> WireObject {
            try stored.hasProfile ? HouseholdMigration.upgrade(profile) : defaultHousehold(profile)
        }
        func warning(_ key: String, _ kind: String, _ failure: ValidationFailure, stored: WireValue? = nil) -> WireObject {
            var warning = WireObject([("key", .string(key)), ("kind", .string(kind)), ("issues", issues(failure))])
            warning["stored"] = stored
            return warning
        }
        var loaded = Loaded(household: WireObject(), snapshots: WireObject())
        if let storedHousehold = present(stored.householdV2) {
            switch SettingSchemas.belgianTaxHouseholdV2.parse(storedHousehold) {
            case .success(let value): loaded.household = value?.objectValue ?? WireObject()
            case .failure(let failure):
                loaded.warnings.append(warning(householdKey, "invalid_stored", failure, stored: storedHousehold))
                loaded.household = try upgradeProfile()
            }
        } else {
            loaded.household = try upgradeProfile()
            loaded.writeHousehold = stored.hasProfile
            if loaded.writeHousehold,
                case .failure(let failure) = SettingSchemas.belgianTaxHouseholdV2.parse(.object(loaded.household))
            {
                loaded.warnings.append(warning(householdKey, "invalid_upgrade", failure))
                loaded.writeHousehold = false
            }
        }
        func upgradeSnapshots() throws -> WireObject {
            try HouseholdMigration.upgradeSnapshots(normalizedSnapshots(stored.snapshotsV1, stored.defaults))
        }
        if let storedSnapshots = present(stored.snapshotsV2) {
            switch SettingSchemas.belgianTaxHouseholdSnapshotsV2.parse(storedSnapshots) {
            case .success(let value): loaded.snapshots = value?.objectValue ?? WireObject()
            case .failure(let failure):
                loaded.warnings.append(warning(snapshotsKey, "invalid_stored", failure, stored: storedSnapshots))
                loaded.snapshots = try upgradeSnapshots()
            }
        } else {
            loaded.snapshots = try upgradeSnapshots()
            loaded.writeSnapshots = present(stored.snapshotsV1) != nil
            if loaded.writeSnapshots,
                case .failure(let failure) = SettingSchemas.belgianTaxHouseholdSnapshotsV2.parse(.object(loaded.snapshots))
            {
                loaded.warnings.append(warning(snapshotsKey, "invalid_upgrade", failure))
                loaded.writeSnapshots = false
            }
        }
        return loaded
    }

    /// `filesJointly` on a household's JSON.
    static func filesJointly(_ household: WireObject) -> Bool { HouseholdAssessment.filesJointly(TaxHousehold(household)) }

    /// The settings `overview` reads.
    static let overviewKeys = [
        "belgian_tax_profile", "belgian_tax_profile_snapshots_v1", householdKey, snapshotsKey, snapshotMetaKey,
    ]

    /// `buildTaxOverview(settings, expected, requestedYear)`.
    static func overview(settings: WireObject, expected: WireObject, requestedYear: Double?) throws -> WireValue {
        func record(_ value: WireValue?) -> WireObject { value?.objectValue ?? WireObject() }
        let storedProfile = settings["belgian_tax_profile"]
        var profile = merged(defaultProfile, record(storedProfile))
        profile["profileConfigured"] = .bool(hasMeaningfulData(profile))
        let loaded = try load(
            Stored(
                defaults: defaultProfile, profile: profile, hasProfile: present(storedProfile) != nil,
                snapshotsV1: settings["belgian_tax_profile_snapshots_v1"], householdV2: settings[householdKey],
                snapshotsV2: settings[snapshotsKey]))
        var live = loaded.household
        if !live.flag("profileConfigured"),
            hasMeaningfulData(try HouseholdMigration.project(live, jointFiling: filesJointly))
        {
            live["profileConfigured"] = .bool(true)
        }
        let year = requestedYear.map(WireValue.number) ?? live["taxYear"]
        let yearKey = year?.wireString ?? "undefined"
        var household = live
        if year != live["taxYear"] {
            if let snapshot = present(loaded.snapshots[yearKey]) {
                household = snapshot.objectValue ?? WireObject()
            } else {
                household["taxYear"] = year
            }
        }
        let snapshotMetas = record(settings[snapshotMetaKey])
        let metadata = record(snapshotMetas[yearKey])
        let frozenCalculation = present(metadata["frozenCalculation"])
        let frozenResult = present(metadata["frozenHouseholdResult"])
        var computed: HouseholdTaxResult?
        let model = TaxHousehold(household)
        func current() throws -> HouseholdTaxResult {
            if let computed { return computed }
            let result = try HouseholdTax.compute(model)
            computed = result
            return result
        }
        let calculation = try frozenCalculation ?? BelgianTaxCalculation(try current(), model).jsonValue
        let result = try frozenResult ?? (try current()).jsonValue
        var overview = WireObject()
        overview["year"] = year
        overview["liveYear"] = live["taxYear"]
        overview["isHistorical"] = .bool(year != live["taxYear"])
        overview["hasSnapshot"] = .bool(loaded.snapshots.has(yearKey))
        overview["hasProfile"] = live["profileConfigured"]
        overview["household"] = .object(household)
        overview["liveHousehold"] = .object(live)
        overview["householdSnapshots"] = .object(loaded.snapshots)
        overview["snapshotMetas"] = .object(snapshotMetas)
        overview["metadata"] = .object(metadata)
        overview["calculation"] = calculation
        overview["result"] = result
        overview["calculationSource"] = .string(frozenCalculation != nil ? "frozen" : "computed")
        overview["householdResultSource"] = .string(frozenResult != nil ? "frozen" : "computed")
        overview["householdMigrationNeeded"] = .bool(loaded.writeHousehold)
        overview["snapshotsMigrationNeeded"] = .bool(loaded.writeSnapshots)
        overview["storedValueInvalid"] = .bool(loaded.storedValueInvalid)
        overview["warnings"] = .array(
            loaded.warnings.map { warning in
                var copy = warning
                copy["stored"] = nil
                return .object(copy)
            })
        overview["records"] = .array(
            [householdKey, snapshotsKey, snapshotMetaKey].map { key in
                object([
                    ("key", .string(key)), ("value", settings[key] ?? .null),
                    ("expected", present(expected[key]) ?? object([("exists", .bool(false))])),
                ])
            })
        return .object(overview)
    }
}

/// `recordedIncomeAttribution.ts`: recorded income split between the partners by account owner.
enum RecordedIncomeAttribution {
    // lint:allow double-money the TypeScript helper rounds a JavaScript number to cents
    private static func cents(_ value: Double) -> Double { NumberText.round(value * 100) / 100 }

    /// `householdHasPartnerB(household)`.
    static func hasPartnerB(_ household: WireObject?) -> Bool {
        household?.objects("partners").contains { $0["id"] == .string("B") } ?? false
    }

    /// `partnerBShare(byOwner, hasPartnerB)`: the partner's own amount and half of the joint one.
    static func partnerBShare(_ byOwner: WireObject?, hasPartnerB: Bool) -> Double {
        guard hasPartnerB, let byOwner else { return 0 }
        return cents((byOwner.number("partner") ?? 0) + (byOwner.number("joint") ?? 0) / 2)
    }

    /// `attributeToPartners(total, byOwner, hasPartnerB)`.
    static func attribute(_ total: Double, _ byOwner: WireObject?, hasPartnerB: Bool) -> (a: Double, b: Double) {
        let share = partnerBShare(byOwner, hasPartnerB: hasPartnerB)
        return share == 0 ? (total, 0) : (cents(total - share), share)
    }

    private static let netAmountKind = WireValue.string(HouseholdActivityKind.netProfessionalAmount.rawValue)

    private static func grossActivity(_ activities: [WireObject]) -> Int? {
        activities.firstIndex { $0["kind"] != netAmountKind }
    }

    /// `activities` with `amount` as their whole income, spread as the entered income is: a second
    /// job or a side business is part of the recorded income, not on top of it. Without entered
    /// amounts the first gross activity receives all of it; nil when there is none.
    private static func activities(_ activities: [WireObject], income amount: Double) -> [WireObject]? {
        func field(_ index: Int) -> String {
            activities[index]["kind"] == netAmountKind ? "netProfessionalIncome" : "grossIncome"
        }
        guard let main = grossActivity(activities) else { return nil }
        let entered = activities.indices.map { TaxMath.max(HouseholdMigration.finite(activities[$0][field($0)]), 0) }
        let total = TaxMath.sum(entered) { $0 }
        var next = activities
        var rest = amount
        for index in activities.indices where index != main {
            let share = total > 0 ? cents(amount * entered[index] / total) : 0
            next[index][field(index)] = .number(share)
            rest -= share
        }
        next[main]["grossIncome"] = .number(activities.count > 1 ? cents(rest) : amount)
        return next
    }

    /// `household` with `amount` as the whole income of partner `id`; nil when that partner has no
    /// activity with a gross figure.
    private static func household(_ household: WireObject, partner id: String, income amount: Double) -> WireObject? {
        var partners = household.objects("partners")
        guard let index = partners.firstIndex(where: { $0["id"] == .string(id) }),
            let spread = activities(partners[index].objects("activities"), income: TaxMath.max(0, amount))
        else { return nil }
        partners[index]["activities"] = .array(spread.map(WireValue.object))
        var next = household
        next["partners"] = .array(partners.map(WireValue.object))
        return next
    }

    /// `household` with the whole recorded income on partner A. A partner without a gross activity
    /// gets one, as the version 1 profile had.
    static func household(_ household: WireObject, partnerA amount: Double) throws -> WireObject {
        try self.household(household, partner: "A", income: amount)
            ?? HouseholdMigration.apply(
                patch: WireObject([("grossAnnualIncome", .number(TaxMath.max(0, amount)))]), to: household,
                jointFiling: HouseholdTaxSettings.filesJointly)
    }

    /// `householdWithRecordedIncome(household, total, partnerB)`.
    static func household(_ household: WireObject, total: Double, partnerB: Double) throws -> WireObject? {
        guard let next = self.household(household, partner: "B", income: partnerB) else { return nil }
        return try self.household(next, partnerA: cents(total - partnerB))
    }

    /// `householdForRecordedIncome(household, total, byOwner)`.
    static func household(_ household: WireObject?, total: Double, byOwner: WireObject?) throws -> WireObject? {
        let hasAmounts = (byOwner?.number("partner") ?? 0) != 0 || (byOwner?.number("joint") ?? 0) != 0
        guard let household, hasAmounts, hasPartnerB(household) else { return nil }
        return try self.household(household, total: total, partnerB: partnerBShare(byOwner, hasPartnerB: true))
    }
}

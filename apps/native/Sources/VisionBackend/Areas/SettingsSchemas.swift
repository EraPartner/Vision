import Foundation

/// The per-key value schemas, defaults and known keys of `routes/settings.ts` and
/// `routes/belgianTaxSettingsSchemas.ts`, with zod's messages and issue order. Every object is
/// loose: settings blobs carry frontend-owned fields that must be stored, not stripped.
enum SettingSchemas {
    // MARK: - belgian_tax_profile (v1)

    private static let profileMoneyFields = [
        "grossAnnualIncome", "actualProfessionalExpenses", "cadastralIncome", "otherTaxableIncome", "alimonyPaid",
        "personalPensionContributions", "lifeInsurancePremiums", "mortgageInterestPaid", "mortgageCapitalRepaid",
        "charitableDonations", "childcareCosts", "employeeGroupInsuranceContributions", "unionDues",
        "medicalExpenses", "domesticHelpCosts", "spouseProfessionalIncome", "annualDividendIncome",
        "annualSavingsInterest", "serviceVoucherSpend",
    ]
    private static let profileCountFields = [
        "dependentChildren", "dependentChildrenUnder3", "dependentChildrenDisabled", "dependentOtherPersons",
        "dependentOtherPersonsDisabled", "childcareEligibleDays", "serviceVoucherCount",
    ]

    private static let money = ValidationSchema.number(min: 0, max: 1e12)
    private static let count = ValidationSchema.number(min: 0, max: 1000, int: true)
    private static let year = ValidationSchema.number(min: 1900, max: 2200, int: true)
    private static let centimes = ValidationSchema.number(min: 0, max: 100_000)

    static let belgianTaxProfile: ValidationSchema = {
        var shape: [(String, ValidationSchema)] = [("communalSurchargePercent", ValidationSchema.number(min: 0, max: 9).nullish)]
        for field in profileMoneyFields { shape.append((field, money.nullish)) }
        for field in profileCountFields { shape.append((field, count.nullish)) }
        let residence = ValidationSchema.looseObject([("cadastralIncome", money.nullish), ("centimesOverride", centimes.nullish)])
        shape += [
            ("taxYear", year.nullish),
            ("mortgageStartYear", year.nullish),
            ("cadastralCentimesOverride", centimes.nullish),
            ("selfEmployedIncomeKind", ValidationSchema.enumeration(["profits", "fees"]).nullish),
            ("additionalResidences", ValidationSchema.array(residence).nullish),
        ]
        return .looseObject(shape)
    }()

    // MARK: - theme, dashboard, rebalance plans, brokerage cash categories

    /// `/^([01]\d|2[0-3]):[0-5]\d$/` with the message "must be HH:MM".
    private static let hhmm = ValidationSchema.checked(.string, [.format("must be HH:MM") { isHHMM($0) }])

    static func isHHMM(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        guard bytes.count == 5, bytes[2] == UInt8(ascii: ":") else { return false }
        func digit(_ index: Int) -> Int? { (48...57).contains(bytes[index]) ? Int(bytes[index] - 48) : nil }
        guard let h1 = digit(0), let h2 = digit(1), let m1 = digit(3), digit(4) != nil else { return false }
        return (h1 <= 1 || (h1 == 2 && h2 <= 3)) && m1 <= 5
    }

    private static let themeSettings = ValidationSchema.looseObject([
        ("variant", ValidationSchema.enumeration(["default", "dracula", "solarized", "nord", "high-contrast"]).optional),
        ("mode", ValidationSchema.enumeration(["light", "dark", "system", "schedule"]).optional),
        ("schedule", ValidationSchema.looseObject([("lightFrom", hhmm.optional), ("darkFrom", hhmm.optional)]).optional),
    ])

    /// `intArrayField`: an array of ids, coerced to numbers by `validateIntArray`.
    private static func intArrayField(_ field: String) -> ValidationSchema {
        ValidationSchema.transform(.unknown) { value, issues in
            guard case .array(let items)? = value else {
                issues.append(ValidationIssue(message: "\(field) must be an array"))
                return nil
            }
            var ids: [WireValue] = []
            for item in items {
                guard let id = RequestID.valid(item) else {
                    issues.append(ValidationIssue(message: "\(field) contains invalid value: \(item.wireString)"))
                    return nil
                }
                ids.append(.number(id))
            }
            return .array(ids)
        }.optional
    }

    private static let dashboardSettings = ValidationSchema.looseObject([
        ("excludedCategoryIds", intArrayField("excludedCategoryIds")),
        ("excludedRecipientIds", intArrayField("excludedRecipientIds")),
        ("excludeHiddenCategories", ValidationSchema.boolean.optional),
        ("exclusionScope", ValidationSchema.enumeration(["everywhere", "dashboard", "statistics"]).optional),
    ])

    private static let rebalancePlan = ValidationSchema.looseObject([
        ("id", ValidationSchema.string(min: 1, max: 100)),
        (
            "name",
            ValidationSchema.string(max: 80).check(
                .refine("name must not be blank") { value in
                    guard let text = value?.stringValue else { return true }
                    return !TextWhitespace.trim(text).isEmpty
                })
        ),
        (
            "targetWeights",
            ValidationSchema.record(key: .string, value: .unknown, partial: false).check(.superRefine { targetWeightIssues($0) })
        ),
        (
            "cashCap",
            ValidationSchema.unknown.check(
                .refine("cashCap must be a non-negative number") { value in
                    let number = value?.wireNumber ?? .nan
                    return number.isFinite && number >= 0
                }
            ).optional
        ),
    ])

    /// The `targetWeights` superRefine: at least one sleeve, each `Number()`-coercible to a
    /// finite non-negative weight (the first bad one ends the check), and a positive sum.
    private static func targetWeightIssues(_ value: WireValue?) -> [ValidationIssue] {
        guard let weights = value?.objectValue else { return [] }
        let entries = weights.entries
        if entries.isEmpty { return [ValidationIssue(message: "targetWeights must have at least one sleeve")] }
        var sum = 0.0
        for (sleeve, weight) in entries {
            let number = weight.wireNumber
            if !number.isFinite || number < 0 {
                return [ValidationIssue(path: [.key(sleeve)], message: "must be a non-negative number")]
            }
            sum += number
        }
        return sum > 0 ? [] : [ValidationIssue(message: "targetWeights must include at least one positive weight")]
    }

    private static let nullableCategoryId = ValidationSchema.number(min: 1, max: 2_147_483_647, int: true).nullable

    private static let brokerageCashCategoryIds = ValidationSchema.strictObject([
        ("dividend", nullableCategoryId), ("interest", nullableCategoryId), ("fee", nullableCategoryId),
        ("tax", nullableCategoryId),
    ])

    /// Any plain JSON object (null, an array or a scalar is rejected; every key passes).
    private static let jsonObject = ValidationSchema.looseObject([])

    private static let snapshotMetaEntry = ValidationSchema.looseObject([
        ("frozenCalculation", jsonObject.optional),
        ("frozenHouseholdResult", jsonObject.optional),
    ]).check(
        .superRefine { value in
            guard let calculation = value?.objectValue?["frozenCalculation"]?.objectValue,
                calculation.has("federalPITTotal")
            else { return [] }
            return [
                ValidationIssue(
                    path: [.key("frozenCalculation"), .key("federalPITTotal")],
                    message: "legacy field is no longer accepted; use federalPITBeforeExemption")
            ]
        })

    // MARK: - Belgian tax household (ADR-200)

    private static let region = ValidationSchema.enumeration(["flanders", "wallonia", "brussels"])
    private static let partnerId = ValidationSchema.enumeration(["A", "B"])
    private static let activityPattern = "/^act_[A-Za-z0-9_-]{1,64}$/"
    private static let activityId = ValidationSchema.checked(
        .string, [.format("Invalid string: must match pattern \(activityPattern)") { isActivityId($0) }])

    static func isActivityId(_ text: String) -> Bool {
        guard text.hasPrefix("act_") else { return false }
        let rest = text.unicodeScalars.dropFirst(4)
        return (1...64).contains(rest.count)
            && rest.allSatisfy { scalar in
                switch scalar {
                case "A"..."Z", "a"..."z", "0"..."9", "_", "-": return true
                default: return false
                }
            }
    }

    private static let activitySchema = ValidationSchema.looseObject([
        ("id", activityId),
        (
            "kind",
            ValidationSchema.enumeration([
                "employee", "civil_servant", "director", "self_employed_profits", "self_employed_fees",
                "helping_spouse", "pension", "other_professional", "net_professional_amount",
            ])
        ),
        ("label", ValidationSchema.string(max: 200).optional),
        ("grossIncome", money),
        ("netProfessionalIncome", money.optional),
        ("pensionKind", ValidationSchema.enumeration(["statutory_from_legal_age", "survivor_or_transition", "other"]).optional),
        ("startDate", ValidationSchema.isoDate.optional),
        ("endDate", ValidationSchema.isoDate.optional),
        ("selfEmployedOccupation", ValidationSchema.enumeration(["main", "secondary"]).optional),
        ("socialContributionsPaid", money.optional),
        ("withholdingTax", money.optional),
        ("prepayments", money.optional),
        ("sourceRefs", ValidationSchema.array(ValidationSchema.string(max: 200), max: 100).optional),
    ])

    private static let reductionsSchema = ValidationSchema.looseObject([
        ("personalPensionContributions", money),
        ("pensionScheme", ValidationSchema.enumeration(["1050", "1350"]).optional),
        ("pensionEligible", ValidationSchema.boolean.optional),
        ("lifeInsurancePremiums", money),
        ("lifeInsuranceEligible", ValidationSchema.boolean.optional),
        ("employeeGroupInsuranceContributions", money.optional),
        ("employeeGroupInsuranceEligible", ValidationSchema.boolean.optional),
        ("charitableDonations", money),
        ("charitableDonationsEligible", ValidationSchema.boolean.optional),
        ("childcareCosts", money),
        ("childcareEligibleDays", count.optional),
        ("childcareEligible", ValidationSchema.boolean.optional),
        ("domesticHelpCosts", money.optional),
        ("domesticHelpEligible", ValidationSchema.boolean.optional),
        ("serviceVoucherCount", count.optional),
        ("serviceVoucherSpend", money.optional),
        ("serviceVoucherEligible", ValidationSchema.boolean.optional),
        ("medicalExpenses", money),
    ])

    private static let partnerSchema = ValidationSchema.looseObject([
        ("id", partnerId),
        ("displayName", ValidationSchema.string(max: 80).optional),
        ("birthYear", year.optional),
        ("isDisabled", ValidationSchema.boolean),
        ("isIsolatedParent", ValidationSchema.boolean.optional),
        ("activities", ValidationSchema.array(activitySchema, max: 20)),
        (
            "professionalExpenses",
            ValidationSchema.record(
                key: .enumeration(["remuneration", "profits", "director", "fees", "helping_spouse", "none"]),
                value: .looseObject([
                    ("method", ValidationSchema.enumeration(["lump_sum", "actual"])), ("actualAmount", money),
                ]),
                partial: true)
        ),
        ("unionDues", money),
        ("otherTaxableIncome", money),
        ("alimonyPaid", money),
        ("treatyExemptProfessionalIncome", money.optional),
        ("reductions", reductionsSchema),
        ("annualDividendIncome", money.optional),
        ("annualSavingsInterest", money.optional),
    ])

    private static let eventSchema = ValidationSchema.looseObject([
        ("id", ValidationSchema.string(min: 1, max: 64)),
        (
            "kind",
            ValidationSchema.enumeration([
                "marriage", "legal_cohabitation", "legal_cohabitation_ended", "factual_cohabitation_start",
                "factual_separation", "divorce", "death",
            ])
        ),
        ("date", ValidationSchema.isoDate),
        ("partnerId", partnerId.optional),
    ])

    private static let homeSchema = ValidationSchema.looseObject([
        ("cadastralIncome", money),
        ("cadastralCentimesOverride", centimes.optional),
        (
            "additionalResidences",
            ValidationSchema.array(
                .looseObject([
                    ("label", ValidationSchema.string(max: 200).optional),
                    ("cadastralIncome", money),
                    ("region", region.optional),
                    ("isOwnHome", ValidationSchema.boolean.optional),
                    ("centimesOverride", centimes.optional),
                ]),
                max: 50
            ).optional
        ),
        ("mortgageInterestPaid", money),
        ("mortgageCapitalRepaid", money.optional),
        ("mortgageStartYear", year.optional),
        ("mortgageRegion", region.optional),
        ("mortgageIsPrimaryResidence", ValidationSchema.boolean.optional),
        ("mortgageCreditPartnerId", partnerId.optional),
        ("mortgageSharePartnerB", ValidationSchema.number(min: 0, max: 100).optional),
        ("firstQualifyingYear", year.optional),
        ("woonbonusChildrenAtLoanStart", count.optional),
    ])

    static let belgianTaxHouseholdV2 = ValidationSchema.looseObject([
        ("version", ValidationSchema.literal(.number(2))),
        ("taxYear", year),
        ("profileConfigured", ValidationSchema.boolean),
        ("region", region),
        ("communalSurchargePercent", ValidationSchema.number(min: 0, max: 9)),
        ("partners", ValidationSchema.array(partnerSchema, min: 1, max: 2)),
        (
            "relationship",
            ValidationSchema.looseObject([
                ("events", ValidationSchema.array(eventSchema, max: 50)),
                ("deathYearElection", ValidationSchema.enumeration(["joint", "separate"]).optional),
                ("legacyAssumedJoint", ValidationSchema.boolean.optional),
            ])
        ),
        (
            "dependents",
            ValidationSchema.looseObject([
                ("children", count),
                ("childrenUnder3", count.optional),
                ("childrenDisabled", count.optional),
                ("otherPersons", count),
                ("otherPersonsDisabled", count.optional),
                ("claimantPartnerId", partnerId.optional),
            ])
        ),
        ("home", homeSchema),
        ("taxIncomeCategoryIds", ValidationSchema.array(ValidationSchema.number(min: 1, int: true), max: 1000).optional),
        (
            "migratedFrom",
            ValidationSchema.looseObject([
                ("fromVersion", ValidationSchema.literal(.number(1))),
                (
                    "unmappedFields",
                    ValidationSchema.array(
                        .looseObject([
                            ("field", ValidationSchema.string(max: 100)), ("note", ValidationSchema.string(max: 100)),
                            ("value", ValidationSchema.unknown.optional),
                        ]),
                        max: 200)
                ),
            ]).optional
        ),
    ]).check(.superRefine { householdIssues($0) })

    /// The household superRefine: unique partner ids with an A, unique activity ids, kind-bound
    /// activity fields, and partner references that name a partner.
    private static func householdIssues(_ value: WireValue?) -> [ValidationIssue] {
        guard let household = value?.objectValue else { return [] }
        var issues: [ValidationIssue] = []
        let partners: [WireObject] = arrayOfObjects(household["partners"])
        let ids = partners.compactMap { $0["id"]?.stringValue }
        if Set(ids).count != ids.count {
            issues.append(ValidationIssue(path: [.key("partners")], message: "partner ids must be unique"))
        }
        if !ids.contains("A") {
            issues.append(ValidationIssue(path: [.key("partners")], message: "partner A is required"))
        }
        var activityIds = Set<String>()
        for (pi, partner) in partners.enumerated() {
            for (ai, activity) in arrayOfObjects(partner["activities"]).enumerated() {
                let path: [ValidationIssue.PathElement] = [.key("partners"), .index(pi), .key("activities"), .index(ai)]
                let id = activity["id"]?.stringValue ?? ""
                if activityIds.contains(id) {
                    issues.append(ValidationIssue(path: path + [.key("id")], message: "activity ids must be unique"))
                }
                activityIds.insert(id)
                let kind = activity["kind"]?.stringValue
                if activity.has("netProfessionalIncome"), kind != "net_professional_amount" {
                    issues.append(
                        ValidationIssue(
                            path: path + [.key("netProfessionalIncome")],
                            message: "netProfessionalIncome is only allowed on net_professional_amount"))
                }
                if activity.has("pensionKind"), kind != "pension" {
                    issues.append(
                        ValidationIssue(path: path + [.key("pensionKind")], message: "pensionKind is only allowed on pension"))
                }
            }
        }
        let known = Set(ids)
        let events = arrayOfObjects(household["relationship"]?.objectValue?["events"])
        for (ei, event) in events.enumerated() {
            let path: [ValidationIssue.PathElement] = [.key("relationship"), .key("events"), .index(ei), .key("partnerId")]
            let partner = event["partnerId"]?.stringValue
            if let partner, !known.contains(partner) {
                issues.append(ValidationIssue(path: path, message: "unknown partner"))
            }
            // lint:allow string-literal-compare the event kind as the settings document stores it
            if event["kind"]?.stringValue == "death", !event.has("partnerId") {
                issues.append(ValidationIssue(path: path, message: "a death event names the deceased partner"))
            }
        }
        if let claimant = household["dependents"]?.objectValue?["claimantPartnerId"]?.stringValue,
            !known.contains(claimant)
        {
            issues.append(ValidationIssue(path: [.key("dependents"), .key("claimantPartnerId")], message: "unknown partner"))
        }
        if let mortgagePartner = household["home"]?.objectValue?["mortgageCreditPartnerId"]?.stringValue,
            !known.contains(mortgagePartner)
        {
            issues.append(ValidationIssue(path: [.key("home"), .key("mortgageCreditPartnerId")], message: "unknown partner"))
        }
        return issues
    }

    private static func arrayOfObjects(_ value: WireValue?) -> [WireObject] {
        guard case .array(let items)? = value else { return [] }
        return items.compactMap(\.objectValue)
    }

    /// Year-keyed household snapshots: four-digit keys, each equal to its household's `taxYear`.
    static let belgianTaxHouseholdSnapshotsV2 = ValidationSchema.record(
        key: .checked(
            .string,
            [
                .format("keys must be four-digit income years") { key in
                    key.utf8.count == 4 && key.utf8.allSatisfy { (48...57).contains($0) }
                }
            ]),
        value: belgianTaxHouseholdV2, partial: false
    ).check(
        .superRefine { value in
            guard let snapshots = value?.objectValue else { return [] }
            var issues: [ValidationIssue] = []
            for (key, household) in snapshots.entries {
                let taxYear = household.objectValue?["taxYear"]
                if taxYear != .number(NumberText.fromString(key)) {
                    issues.append(
                        ValidationIssue(path: [.key(key), .key("taxYear")], message: "must equal the snapshot key \(key)"))
                }
            }
            return issues
        })

    // MARK: - The key maps

    /// `SETTING_SCHEMAS`.
    static let schemas: [String: ValidationSchema] = [
        "dashboard_settings": dashboardSettings,
        "theme_settings": themeSettings,
        "cost_basis_method": .enumeration(["weighted_avg", "fifo", "lifo"]),
        "includeTransfers": .boolean,
        "brokerage_cash_category_ids": brokerageCashCategoryIds,
        "onboarding_complete": .boolean,
        "app_settings": jsonObject,
        "backup_settings": jsonObject,
        "services_settings": jsonObject,
        "widget_visibility": jsonObject,
        "rebalance_plans": ValidationSchema.array(rebalancePlan, max: 50),
        "belgian_tax_profile": belgianTaxProfile,
        "belgian_tax_profile_snapshots_v1": .record(key: .string, value: belgianTaxProfile, partial: false),
        "belgian_tax_profile_snapshot_meta_v1": .record(key: .string, value: snapshotMetaEntry, partial: false),
        "belgian_tax_household_v2": belgianTaxHouseholdV2,
        "belgian_tax_household_snapshots_v2": belgianTaxHouseholdSnapshotsV2,
        "dismissed_recurring_patterns": .array(.unknown),
        "portfolio_tax_adjustments_v1": .record(key: .string, value: jsonObject, partial: false),
        "portfolio_tax_classifications_v1": .record(key: .string, value: jsonObject, partial: false),
        "fx_full_history_repair_done": .boolean,
    ]

    private static func object(_ pairs: [(String, WireValue)]) -> WireValue { .object(WireObject(pairs)) }

    /// `SETTING_DEFAULTS`: what a GET of an absent key answers.
    static let defaults: [String: WireValue] = [
        "onboarding_complete": .bool(false),
        "dismissed_recurring_patterns": .array([]),
        "app_settings": object([
            ("defaultCurrency", .string("EUR")), ("dateFormat", .string("DD/MM/YYYY")), ("numberFormat", .string("eu")),
            ("defaultPageSize", .number(50)), ("startOfWeek", .string("monday")), ("showDecimalPlaces", .number(2)),
            ("language", .string("en")), ("autoClearPlannedOnMatch", .bool(true)),
            ("costBasisMethod", .string("weighted_avg")), ("adminMode", .bool(false)),
            ("visualEffects", .string("standard")), ("autoAdaptDisplay", .bool(true)), ("fullEffects", .string("auto")),
            ("startupSection", .string("budgeting")), ("colorblindGainLoss", .bool(false)),
        ]),
        "dashboard_settings": object([
            ("excludedCategoryIds", .array([])), ("excludedRecipientIds", .array([])),
            ("excludeHiddenCategories", .bool(true)), ("exclusionScope", .string("everywhere")),
        ]),
        "theme_settings": object([
            ("mode", .string("system")),
            ("schedule", object([("lightFrom", .string("07:00")), ("darkFrom", .string("20:00"))])),
            ("variant", .string("default")),
        ]),
        "backup_settings": object([("backupDir", .string("")), ("backupOnQuit", .bool(false))]),
        "services_settings": object([("keepServicesOnQuit", .bool(false))]),
        "widget_visibility": object([]),
        "cost_basis_method": .string("weighted_avg"),
        "rebalance_plans": .array([]),
        "includeTransfers": .bool(false),
        "brokerage_cash_category_ids": object([
            ("dividend", .null), ("interest", .null), ("fee", .null), ("tax", .null),
        ]),
    ]

    /// `KNOWN_SETTING_KEYS`, and the sorted list its 400 names.
    static let knownKeys = Set(schemas.keys).union(defaults.keys)
    static let knownKeysText = knownKeys.sorted().joined(separator: ", ")
}

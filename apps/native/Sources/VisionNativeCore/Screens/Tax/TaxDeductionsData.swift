public import Foundation

public struct TaxDeductionSuggestion: Decodable, Equatable, Sendable, Identifiable {
    public let id: String
    public let titleKey: String
    public let descriptionKey: String
    public let descriptionParams: [String: Decimal]?
    public let estimate: Decimal?
    public let noteKey: String?
}

public struct TaxDeductionCandidates: Codable, Equatable, Sendable {
    public let year: Int
    public let from: String
    public let to: String
    public let currency: CurrencyCode
    public let byDeductionType: [TaxDeductionGroup]
    /// The outflows without a stored exchange rate, which no total contains; absent without any.
    public let unconvertedCount: Int?
    public let unconvertedCurrencies: [CurrencyCode]?

    public init(
        year: Int, from: String, to: String, currency: CurrencyCode, byDeductionType: [TaxDeductionGroup],
        unconvertedCount: Int? = nil, unconvertedCurrencies: [CurrencyCode]? = nil
    ) {
        self.year = year
        self.from = from
        self.to = to
        self.currency = currency
        self.byDeductionType = byDeductionType
        self.unconvertedCount = unconvertedCount
        self.unconvertedCurrencies = unconvertedCurrencies
    }
}

public struct TaxDeductionGroup: Codable, Equatable, Sendable, Identifiable {
    public var id: String { deductionType }
    public let deductionType: String
    public let total: Decimal
    public let byOwner: [String: Decimal]?
    public let partnerShares: [String: Decimal]?
    public let categoryCount: Int
    public let categories: [Category]

    public init(
        deductionType: String, total: Decimal, byOwner: [String: Decimal]? = nil,
        partnerShares: [String: Decimal]? = nil, categoryCount: Int, categories: [Category]
    ) {
        self.deductionType = deductionType
        self.total = total
        self.byOwner = byOwner
        self.partnerShares = partnerShares
        self.categoryCount = categoryCount
        self.categories = categories
    }
    public struct Category: Codable, Equatable, Sendable {
        public let category: String
        public let total: Decimal
        public let count: Int

        public init(category: String, total: Decimal, count: Int) {
            self.category = category
            self.total = total
            self.count = count
        }
    }
    public var mapping: TaxDeductionMapping? { TaxDeductionMapping.forType(deductionType) }
}

/// Field placement is a structural profile edit; rates, caps and owner shares stay in TypeScript.
public struct TaxDeductionMapping: Equatable, Sendable {
    public let amountField: String
    public let eligibilityField: String?
    // lint:allow string-literal-compare a field of the tax profile
    public var isHome: Bool { amountField == "mortgageInterestPaid" }
    // lint:allow string-literal-compare a field of the tax profile
    public var isPartnerField: Bool { amountField == "alimonyPaid" || amountField == "unionDues" }
    private enum DeductionType: String {
        case pensionSavings, lifeInsurance, groupInsurance, charitableDonations, childcare, alimony, unionDues
        case mortgageInterest
    }

    public static func forType(_ type: String) -> Self? {
        switch DeductionType(rawValue: type) {
        case .pensionSavings: .init(amountField: "personalPensionContributions", eligibilityField: "pensionEligible")
        case .lifeInsurance: .init(amountField: "lifeInsurancePremiums", eligibilityField: "lifeInsuranceEligible")
        case .groupInsurance:
            .init(
                amountField: "employeeGroupInsuranceContributions", eligibilityField: "employeeGroupInsuranceEligible")
        case .charitableDonations:
            .init(amountField: "charitableDonations", eligibilityField: "charitableDonationsEligible")
        case .childcare: .init(amountField: "childcareCosts", eligibilityField: "childcareEligible")
        case .alimony: .init(amountField: "alimonyPaid", eligibilityField: nil)
        case .unionDues: .init(amountField: "unionDues", eligibilityField: nil)
        case .mortgageInterest: .init(amountField: "mortgageInterestPaid", eligibilityField: nil)
        case nil: nil
        }
    }
    public func currentValue(in household: TaxValue, partner id: TaxPartnerID = .a) -> Decimal {
        if isHome { return household["home"]?[amountField]?.decimalValue ?? 0 }
        let partner = household["partners"]?.arrayValue?.first { TaxPartnerID($0["id"]) == id }
        return (isPartnerField ? partner?[amountField] : partner?["reductions"]?[amountField])?.decimalValue ?? 0
    }
}

public struct TaxDeductionApplication: Equatable, Sendable {
    public let year: Int
    public let group: TaxDeductionGroup
    public init(year: Int, group: TaxDeductionGroup) {
        self.year = year
        self.group = group
    }

    public func applying(to household: TaxValue) throws -> TaxValue {
        guard let mapping = group.mapping, group.total > 0, household.objectValue != nil else {
            throw DomainError.defect("Invalid deduction candidate")
        }
        var draft = TaxProfileDraft(value: household)
        if mapping.isHome {
            draft.set(["home", mapping.amountField], .number(group.total))
            return draft.value
        }
        let twoPartners = draft.partners.contains { TaxPartnerID($0["id"]) == .b }
        if twoPartners {
            guard let shares = group.partnerShares, let a = shares[TaxPartnerID.a.rawValue],
                let b = shares[TaxPartnerID.b.rawValue], a >= 0, b >= 0,
                a + b == group.total
            else {
                throw DomainError.defect("Deduction candidate needs backend partner attribution")
            }
        }
        for partner in draft.partners {
            guard let id = TaxPartnerID(partner["id"]) else { throw DomainError.defect("Invalid tax partner") }
            let amount = twoPartners ? (group.partnerShares?[id.rawValue] ?? 0) : group.total
            let path = draft.partnerPath(id) + (mapping.isPartnerField ? [] : ["reductions"])
            draft.set(path + [mapping.amountField], .number(amount))
            if let eligible = mapping.eligibilityField, amount > 0 { draft.set(path + [eligible], .bool(true)) }
        }
        return draft.value
    }

    /// Candidates edit the live profile even while a historical year is being viewed.
    /// Read the original whole setting so unknown fields survive the conditional replacement.
    public func patch(overview: OpenAPI.BelgianTaxOverview) throws -> TaxSettingsPatch {
        guard year == overview.liveYear, !overview.storedValueInvalid else {
            throw DomainError.defect("Deduction candidate does not match the live profile")
        }
        let canonical = try TaxValue(encoding: overview.liveHousehold)
        var household = canonical
        if let raw = overview.records.first(where: { $0.key == TaxYearMutation.householdKey })?.value, raw != .null {
            let stored = try TaxValue(encoding: raw)
            guard stored.objectValue != nil else {
                throw DomainError.defect("Unreadable stored household settings")
            }
            household = TaxValue.merge(stored, canonical: canonical)
        }
        return try TaxSettingsPatch(
            settings: [TaxYearMutation.householdKey: applying(to: household)], records: overview.records)
    }
}

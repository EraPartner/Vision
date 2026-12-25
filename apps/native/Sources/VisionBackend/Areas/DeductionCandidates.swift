import Foundation
import VisionNativeCore

/// `services/tax/deductionClassifier.ts`: the explicit name-token classifier over user-defined
/// categories. Precision over recall: ambiguous words (bare GIFT, MAINTENANCE, UNION, MORTGAGE,
/// INSURANCE) do not match, and the rules run in order with the first match winning
/// (groupInsurance before pensionSavings and lifeInsurance).
enum DeductionClassifier {
    /// `tokenize`: NFD-decomposed, combining diacritics stripped, upper-cased, split on every
    /// character that is not an ASCII letter or digit.
    static func tokenize(_ value: String) -> [String] {
        var tokens: [String] = []
        var word = ""
        for scalar in value.decomposedStringWithCanonicalMapping.uppercased().unicodeScalars {
            if (0x0300...0x036F).contains(scalar.value) { continue }
            let isToken = (65...90).contains(scalar.value) || (48...57).contains(scalar.value)
            if isToken {
                word.unicodeScalars.append(scalar)
            } else if !word.isEmpty {
                tokens.append(word)
                word = ""
            }
        }
        if !word.isEmpty { tokens.append(word) }
        return tokens
    }

    /// `hasWord`: any token is exactly one of `words`.
    static func hasWord(_ tokens: [String], _ words: [String]) -> Bool {
        tokens.contains { words.contains($0) }
    }

    /// `hasPhrase`: `phrase` appears as consecutive tokens.
    static func hasPhrase(_ tokens: [String], _ phrase: [String]) -> Bool {
        guard !phrase.isEmpty, tokens.count >= phrase.count else { return false }
        for start in 0...(tokens.count - phrase.count) {
            if Array(tokens[start..<(start + phrase.count)]) == phrase { return true }
        }
        return false
    }

    /// `hasAnyPhrase`.
    static func hasAnyPhrase(_ all: [String], _ phrases: [[String]]) -> Bool {
        phrases.contains { hasPhrase(all, $0) }
    }

    /// `classifyDeduction`: one of the deduction-type keys, or nil for a category the
    /// classifier deliberately does not recognize.
    static func classify(general: String, detail: String) -> String? {
        let generalTokens = tokenize(general)
        let detailTokens = tokenize(detail)
        if generalTokens.isEmpty, detailTokens.isEmpty { return nil }
        let all = generalTokens + detailTokens

        let groupInsurance = ["GROEPSVERZEKERING", "GROEPSVERZEKERINGEN"]
        let group = ["GROUP", "GROEP"]
        let pension = ["PENSION", "PENSIOEN"]
        let insurance = ["INSURANCE", "VERZEKERING", "VERZEKERINGEN"]
        let savings = ["SAVING", "SAVINGS", "SPAREN"]
        let life = ["LIFE", "LEVEN"]
        let lifeInsurance = ["LEVENSVERZEKERING", "LEVENSVERZEKERINGEN"]
        let charity = [
            "DONATION", "DONATIONS", "DONATIE", "DONATIES", "CHARITY", "CHARITIES",
            "LIEFDADIGHEID", "GIFTEN",
        ]
        let charityPhrases = [["GOEDE", "DOEL"], ["GOEDE", "DOELEN"], ["CHARITABLE", "GIFT"], ["CHARITABLE", "GIFTS"]]
        let childcare = ["CHILDCARE", "DAYCARE", "KINDEROPVANG", "CRECHE", "KINDERDAGVERBLIJF"]
        let childcarePhrases = [["CHILD", "CARE"], ["DAY", "CARE"]]
        let alimony = ["ALIMONY", "ONDERHOUDSGELD", "ALIMENTATIE"]
        let alimonyPhrases = [["SPOUSAL", "MAINTENANCE"]]
        let union = ["VAKBOND", "VAKBONDSBIJDRAGE", "VAKBONDSBIJDRAGEN"]
        let unionPhrases = [["UNION", "DUES"], ["TRADE", "UNION"]]
        let mortgage = ["MORTGAGE", "HYPOTHEEK"]
        let interest = ["INTEREST", "RENTE", "INTREST", "INTRESTEN"]
        let mortgageInterest = ["HYPOTHEEKRENTE"]

        // groupInsurance first: an employer scheme like "GROUP LIFE INSURANCE" is the more
        // specific second-pillar type.
        if hasWord(all, groupInsurance)
            || (hasWord(all, group)
                && (hasWord(all, pension) || (hasWord(all, insurance) && hasWord(all, life))))
        { return "groupInsurance" }
        if hasWord(all, ["PENSIOENSPAREN"])
            || (hasWord(all, pension) && hasWord(all, savings))
        { return "pensionSavings" }
        if hasWord(all, lifeInsurance) || (hasWord(all, insurance) && hasWord(all, life)) {
            return "lifeInsurance"
        }
        if hasWord(all, charity) || hasAnyPhrase(all, charityPhrases) { return "charitableDonations" }
        if hasWord(all, childcare) || hasAnyPhrase(all, childcarePhrases) { return "childcare" }
        if hasWord(all, alimony) || hasAnyPhrase(all, alimonyPhrases) { return "alimony" }
        if hasWord(all, union) || hasAnyPhrase(all, unionPhrases) { return "unionDues" }
        if hasWord(all, mortgageInterest) || (hasWord(all, mortgage) && hasWord(all, interest)) {
            return "mortgageInterest"
        }
        return nil
    }
}

/// `services/tax/deductionCandidatesService.ts` and its route
/// (`GET /api/info/deduction-candidates`): the year's active outflow transactions, each
/// category classified by `DeductionClassifier`, rolled up per deduction type with the
/// contributing categories nested and the totals split by account owner (and, as the
/// two-partner attribution `attributeToPartners(total, byOwner, true)` answers them, by
/// partner). The route degrades gracefully: any failure answers the empty candidate list,
/// while a malformed `year` still 400s (it is validated before the try).
enum DeductionCandidates {
    /// One contributing category: its running total, transaction count and per-owner split.
    struct CategoryTotal {
        var deductionType: String
        var total: PrecisionDecimal = PrecisionDecimal.zero
        var count: Int = 0
        var byOwner: [String: PrecisionDecimal] = [:]

        init(deductionType: String) { self.deductionType = deductionType }
    }

    /// One rolled-up deduction type.
    struct TypeTotal {
        let type: String
        var total: PrecisionDecimal = PrecisionDecimal.zero
        var byOwner: [String: PrecisionDecimal] = [:]
        var categories: [(name: String, total: PrecisionDecimal, count: Int)] = []
    }

    /// `assertOptionalYear`: absent or empty is nil (the caller defaults to the current year),
    /// anything else must `parseInt` to an integer whose text is the trimmed input, within
    /// 1970..3000 — `2025abc` and `2025.0` are 400s, not silent guesses.
    static func optionalYear(_ request: InProcessRequest) throws -> Int? {
        let values = request.queryItems.filter { $0.name == yearKey }.map { $0.value ?? "" }
        let text: String
        switch values.count {
        case 0: return nil
        case 1: text = values[0]
        // `looseText` of Express's array joins with commas, and `parseInt` stops at the comma.
        default: text = values.joined(separator: ",")
        }
        if text.isEmpty { return nil }
        guard let parsed = IntegralDouble.parse(text), parsed.isFinite,
            parsed >= 1970, parsed <= 3000, parsed.rounded(.towardZero) == parsed,
            let year = Int(exactly: parsed)
        else { throw BackendHTTPError.validation("year must be an integer between 1970 and 3000") }
        if String(year) != text.trimmingCharacters(in: .whitespaces) {
            throw BackendHTTPError.validation("year must be an integer between 1970 and 3000")
        }
        return year
    }

    /// The account owners that are not `me` (`accounts.owner`).
    static let sharedOwners: Set<String> = ["partner", "joint"]

    /// `assertOptionalYear`'s `year` query key.
    private static let yearKey = "year"

    /// `toOwner`: partner and joint pass through, anything else is `me`.
    static func owner(_ value: String?) -> String {
        if let value, sharedOwners.contains(value) { return value }
        return "me"
    }

    /// `parseCategoryName` of `@vision/shared-utils`: the first colon splits general from
    /// detail, both trimmed.
    static func parseCategoryName(_ text: String) -> (general: String, detail: String) {
        guard let index = text.firstIndex(of: ":") else {
            return (text.trimmingCharacters(in: .whitespaces), "")
        }
        return (
            String(text[..<index]).trimmingCharacters(in: .whitespaces),
            String(text[text.index(after: index)...]).trimmingCharacters(in: .whitespaces)
        )
    }

    /// The route: the validated (or defaulted) year, with the service's graceful degradation.
    /// The typed read (ADR-276): the year the screen chose; the request parse stays for the
    /// parity envelope.
    static func deductionCandidates(_ session: BackendSession, year: Int) throws -> HandlerResult {
        guard (1970...3000).contains(year) else {
            throw BackendHTTPError.validation("year must be an integer between 1970 and 3000")
        }
        do {
            return HandlerResult(data: try compute(session, year: year))
        } catch {
            return HandlerResult(data: emptyAnswer(year))
        }
    }

    static func deductionCandidates(
        _ session: BackendSession, request: InProcessRequest
    ) throws -> HandlerResult {
        var year = 0
        if let explicit = try optionalYear(request) {
            year = explicit
        } else if let current = Int(session.today().prefix(4)) {
            year = current
        } else {
            throw BackendHTTPError.validation("year must be an integer between 1970 and 3000")
        }
        do {
            return HandlerResult(data: try compute(session, year: year))
        } catch {
            return HandlerResult(data: emptyAnswer(year))
        }
    }

    /// The degraded answer: the route's own empty candidate list.
    static func emptyAnswer(_ year: Int) -> JSONValue {
        .object([
            "year": .int(year),
            "from": .string("\(year)-01-01"),
            "to": .string("\(year)-12-31"),
            "currency": .string("EUR"),
            "byDeductionType": .array([]),
        ])
    }

    /// `computeDeductionCandidates`.
    static func compute(_ session: BackendSession, year: Int) throws -> JSONValue {
        let from = "\(year)-01-01"
        let to = "\(year)-12-31"

        // The enriched page `getAll` builds for the service's call: the shared joins, the
        // effective category id and the category-name projection, `t.date DESC, t.id DESC`
        // order, the 100 000-row page.
        let rows = try session.rows(
            """
            select "t"."amount", "t"."currency", to_char("t"."date", 'YYYY-MM-DD') as "day", "t"."account_id",
                   coalesce("t"."category_id", "r"."default_category_id", "pr"."default_category_id") as "effective_category_id",
                   CASE WHEN "c"."id" IS NOT NULL THEN "c"."path_name"
                        WHEN "rc"."id" IS NOT NULL THEN "rc"."path_name"
                        WHEN "pc"."id" IS NOT NULL THEN "pc"."path_name"
                        ELSE NULL END as "category_name"
            from "transactions" as "t"
            left join "recipients" as "r" on "t"."recipient_id" = "r"."id"
            left join "recipients" as "pr" on "r"."primary_recipient_id" = "pr"."id"
            left join "categories" as "c" on "t"."category_id" = "c"."id"
            left join "categories" as "rc" on "r"."default_category_id" = "rc"."id"
            left join "categories" as "pc" on "pr"."default_category_id" = "pc"."id"
            where "t"."is_active" = 1 and "t"."date" >= ? and "t"."date" <= ?
            order by "t"."date" desc, "t"."id" desc
            limit 100000 offset 0
            """,
            [.text(from), .text(to)])

        struct Row: Sendable {
            let amount: PrecisionDecimal
            let currency: String
            let day: String
            let account: Int?
            let effectiveCategory: Int?
            let categoryName: String?
        }
        let source: [Row] = try rows.map { row in
            Row(
                amount: try PrecisionDecimal.from(try row.text("amount")),
                currency: AccountsArea.storedCurrencyCode(try row.optionalText("currency")),
                day: try row.text("day"),
                account: (try? row.optionalInt64("account_id")).flatMap { Int(exactly: $0) },
                effectiveCategory: (try? row.optionalInt64("effective_category_id")).flatMap { Int(exactly: $0) },
                categoryName: try? row.optionalText("category_name"))
        }

        var pathsById: [Int: [String]] = [:]
        if source.contains(where: { $0.effectiveCategory != nil }) {
            for node in try session.rows(CategoryNode.select).map(CategoryNode.init) {
                pathsById[node.id.rawValue] = node.path
            }
        }
        var ownerById: [Int: String] = [:]
        if source.contains(where: { $0.account != nil }) {
            for row in try session.rows("select \"id\", \"owner\" from \"accounts\"") {
                ownerById[try row.integerId("id")] = owner(try? row.optionalText("owner"))
            }
        }

        // Pass 1: group the outflows by raw category name, classifying each category once.
        // A category without a name is skipped; a category the classifier does not recognize
        // contributes nothing (the safe default).
        var categoryOrder: [String] = []
        var byCategory: [String: CategoryTotal] = [:]
        /// What the classification reads: a category's stored path, or else its name.
        enum Classified: Hashable {
            case path(of: Int)
            case name(String)
        }
        var classifications: [Classified: String?] = [:]
        func deductionType(_ row: Row, named categoryName: String) -> String? {
            let path = row.effectiveCategory.flatMap { pathsById[$0] }
            let key: Classified =
                if let category = row.effectiveCategory, path != nil { .path(of: category) } else { .name(categoryName) }
            // An unrecognized category is remembered too (consolidated-95 #46).
            if let known = classifications[key] { return known }
            let general: String
            let detail: String
            if let path {
                general = path.first ?? ""
                detail = path.dropFirst().joined(separator: " ")
            } else {
                let parsed = parseCategoryName(categoryName)
                general = parsed.general
                detail = parsed.detail
            }
            let type = DeductionClassifier.classify(general: general, detail: detail)
            classifications[key] = .some(type)
            return type
        }
        // Every outflow counts in euros at the rate of its own day; one without a stored rate
        // stays out and is named (A02-5). Swift only: Bun adds the amounts of all currencies.
        let converter = try AggregationsArea.RateConverter(
            session, target: "EUR", currencies: Array(Set(source.map { $0.currency })))
        var unconverted = (count: 0, currencies: Set<String>())
        for row in source {
            guard row.amount.gte(.zero) == false else { continue }
            guard let categoryName = row.categoryName else { continue }
            guard let deductionType = deductionType(row, named: categoryName) else { continue }
            var spend = row.amount.lt(.zero) ? PrecisionDecimal.zero.minus(row.amount) : row.amount
            if row.currency != converter.target {
                guard let euros = converter.convert(spend.toNumber, from: row.currency, on: row.day) else {
                    unconverted.count += 1
                    unconverted.currencies.insert(row.currency)
                    continue
                }
                spend = PortfolioSummaryResponse.decimal(euros)
            }
            let accountOwner = row.account.flatMap { ownerById[$0] } ?? "me"
            if byCategory[categoryName] == nil {
                categoryOrder.append(categoryName)
                byCategory[categoryName] = CategoryTotal(deductionType: deductionType)
            }
            guard var entry = byCategory[categoryName] else { continue }
            entry.total = entry.total.plus(spend)
            entry.byOwner[accountOwner] = (entry.byOwner[accountOwner] ?? PrecisionDecimal.zero).plus(spend)
            entry.count += 1
            byCategory[categoryName] = entry
        }

        // Pass 2: roll the categories up per deduction type, keeping the contributors nested.
        // Both maps keep first-seen order, which the stable sorts below preserve for ties.
        var typeOrder: [String] = []
        var byType: [String: TypeTotal] = [:]
        for name in categoryOrder {
            guard let entry = byCategory[name] else { continue }
            if byType[entry.deductionType] == nil {
                typeOrder.append(entry.deductionType)
                byType[entry.deductionType] = TypeTotal(type: entry.deductionType)
            }
            guard var agg = byType[entry.deductionType] else { continue }
            agg.total = agg.total.plus(entry.total)
            for owner in ["me", "partner", "joint"] {
                agg.byOwner[owner] = (agg.byOwner[owner] ?? PrecisionDecimal.zero)
                    .plus(entry.byOwner[owner] ?? PrecisionDecimal.zero)
            }
            agg.categories.append((name, entry.total, entry.count))
            byType[entry.deductionType] = agg
        }

        var groups: [(index: Int, json: JSONValue, total: Double)] = []
        for (index, type) in typeOrder.enumerated() {
            guard let agg = byType[type] else { continue }
            let partner = DecimalMoney.roundToCents(agg.byOwner["partner"] ?? PrecisionDecimal.zero)
            let joint = DecimalMoney.roundToCents(agg.byOwner["joint"] ?? PrecisionDecimal.zero)
            let total = DecimalMoney.roundToCents(agg.total)
            let me = total.minus(partner).minus(joint)
            let totalNumber = total.toNumber
            // `roundOwnerTotals`: me takes the rounding remainder.
            let byOwner = JSONValue.object([
                "me": WireValue.number(me.toNumber).envelopeValue,
                "partner": WireValue.number(partner.toNumber).envelopeValue,
                "joint": WireValue.number(joint.toNumber).envelopeValue,
            ])
            // `attributeToPartners(total, byOwner, true)`.
            let shares = RecordedIncomeAttribution.attribute(
                totalNumber,
                WireObject([
                    ("me", .number(me.toNumber)),
                    ("partner", .number(partner.toNumber)),
                    ("joint", .number(joint.toNumber)),
                ]),
                hasPartnerB: true)
            let categories = agg.categories
                .enumerated()
                .map { entry in
                    (
                        entry.offset,
                        JSONValue.object([
                            "category": .string(entry.element.name),
                            "total": WireValue.number(DecimalMoney.roundToCents(entry.element.total).toNumber)
                                .envelopeValue,
                            "count": .int(entry.element.count),
                        ]),
                        DecimalMoney.roundToCents(entry.element.total).toNumber
                    )
                }
                .sorted { a, b in a.2 != b.2 ? a.2 > b.2 : a.0 < b.0 }
                .map { $0.1 }
            groups.append((
                index,
                JSONValue.object([
                    "deductionType": .string(type),
                    "total": WireValue.number(totalNumber).envelopeValue,
                    "byOwner": byOwner,
                    "categoryCount": .int(categories.count),
                    "categories": .array(categories),
                    "partnerShares": JSONValue.object([
                        "A": WireValue.number(shares.a).envelopeValue,
                        "B": WireValue.number(shares.b).envelopeValue,
                    ]),
                ]),
                totalNumber
            ))
        }
        // `toDecimal(b.total).comparedTo(a.total)`: total descending, stable for ties.
        let byDeductionType = groups.sorted { a, b in a.total != b.total ? a.total > b.total : a.index < b.index }
            .map { $0.json }

        var answer: [String: JSONValue] = [
            "year": .int(year),
            "from": .string(from),
            "to": .string(to),
            "currency": .string("EUR"),
            "byDeductionType": .array(byDeductionType),
        ]
        if unconverted.count > 0 {
            answer["unconvertedCount"] = .int(unconverted.count)
            answer["unconvertedCurrencies"] = .array(unconverted.currencies.sorted().map(JSONValue.string))
        }
        return .object(answer)
    }
}

import Foundation
import VisionNativeCore

/// The three report types.
enum ReportKind: String, Sendable, CaseIterable {
    case financial, portfolio, tax

    var title: NativeTextKey {
        switch self {
        case .financial: return .reportTitleFinancial
        case .portfolio: return .reportTitlePortfolio
        case .tax: return .reportTitleTax
        }
    }

    var subtitle: NativeTextKey {
        switch self {
        case .financial: return .reportAboutFinancial
        case .portfolio: return .reportAboutPortfolio
        case .tax: return .reportAboutTax
        }
    }

    /// The section ids in canonical order (`sectionCatalog.ts`); every one is a default.
    var sections: [String] {
        switch self {
        case .financial:
            return [
                "executiveSummary", "cashflowTrend", "categoryBreakdown", "topRecipients", "bankBalances", "rollingAverages",
                "plannedOutlook",
            ]
        case .portfolio:
            return [
                "portfolioExecutiveSummary", "portfolioAllocation", "topHoldings", "performanceTrend", "assetClassDetail",
                "dividendIncome",
            ]
        case .tax:
            return [
                "taxExecutiveSummary", "taxTypeBreakdown", "taxByAssetClass", "taxMonthlyTrend", "topInvestmentsByCost",
                "feeBreakdown", "belgianRulesSummary",
            ]
        }
    }

    /// The renderer of a section id, when this report type has one.
    func renderer(_ id: String) -> ((WireValue?, ReportContext) -> NativeReportChapter)? {
        switch (self, id) {
        case (.financial, "executiveSummary"): return ReportFinancialSections.executiveSummary
        case (.financial, "cashflowTrend"): return ReportFinancialSections.cashflowTrend
        case (.financial, "categoryBreakdown"): return ReportFinancialSections.categoryBreakdown
        case (.financial, "topRecipients"): return ReportFinancialSections.topRecipients
        case (.financial, "bankBalances"): return ReportFinancialSections.bankBalances
        case (.financial, "rollingAverages"): return ReportFinancialSections.rollingAverages
        case (.financial, "plannedOutlook"): return ReportFinancialSections.plannedOutlook
        case (.portfolio, "portfolioExecutiveSummary"): return ReportPortfolioSections.executiveSummary
        case (.portfolio, "portfolioAllocation"): return ReportPortfolioSections.allocation
        case (.portfolio, "topHoldings"): return ReportPortfolioSections.topHoldings
        case (.portfolio, "performanceTrend"): return ReportPortfolioSections.performanceTrend
        case (.portfolio, "assetClassDetail"): return ReportPortfolioSections.assetClassDetail
        case (.portfolio, "dividendIncome"): return ReportPortfolioSections.dividendIncome
        case (.tax, "taxExecutiveSummary"): return ReportTaxSections.executiveSummary
        case (.tax, "taxTypeBreakdown"): return ReportTaxSections.typeBreakdown
        case (.tax, "taxByAssetClass"): return ReportTaxSections.byAssetClass
        case (.tax, "taxMonthlyTrend"): return ReportTaxSections.monthlyTrend
        case (.tax, "topInvestmentsByCost"): return ReportTaxSections.topInvestmentsByCost
        case (.tax, "feeBreakdown"): return ReportTaxSections.feeBreakdown
        case (.tax, "belgianRulesSummary"): return ReportTaxSections.belgianRules
        default: return nil
        }
    }
}

/// Puts a report together from data already fetched: its cover, its chapters and its file name.
enum ReportDocument {
    /// The ids that will be rendered: the requested sections (or all of the type's when none
    /// is requested) that the type has, in the order asked, repeats included.
    static func selectedSections(_ kind: ReportKind, _ sections: [String]) -> [String] {
        (sections.isEmpty ? kind.sections : sections).filter { kind.renderer($0) != nil }
    }

    static func chapters(_ kind: ReportKind, sections: [String], data: WireValue?, context: ReportContext) -> [NativeReportChapter] {
        let selected = selectedSections(kind, sections).compactMap { kind.renderer($0) }
        if selected.isEmpty {
            return [
                NativeReportChapter(
                    id: nil, title: .words(.reportEmptySectionsTitle), subtitle: .words(.reportEmptySections), blocks: [])
            ]
        }
        return selected.map { $0(data, context) }
    }

    static func periodText(_ context: ReportContext) -> NativeReportText {
        switch context.period {
        case .yearToDate:
            let year = context.zone.parts(at: ReportFinancialSections.instant(milliseconds: context.nowMs)).year
            return .words(.reportPeriodYtd, ["year": .verbatim(String(year))])
        case .rolling(let months): return ReportFormat.counted(.reportPeriodLastMonth, .reportPeriodLastMonths, months)
        case .custom(let from, let to):
            let utc = TimeZone(secondsFromGMT: 0) ?? .current
            return .list(
                [from, to].map { ReportFormat.date(.string($0), zone: utc, style: .short) }, separator: " – ")
        case .year(let year): return ReportFormat.year(year)
        case .allTime: return .words(.reportPeriodAll)
        }
    }

    /// `HSL_COMPONENT_RE`: hue, saturation% and lightness%, the only shape a theme token may take.
    static func isHSLComponents(_ text: String) -> Bool {
        let scalars = Array(text.unicodeScalars)
        var index = 0
        func digit() -> Bool { index < scalars.count && scalars[index].value >= 0x30 && scalars[index].value <= 0x39 }
        func number() -> Bool {
            var count = 0
            while count < 3, digit() {
                index += 1
                count += 1
            }
            if count == 0 { return false }
            if index + 1 < scalars.count, scalars[index] == ".", scalars[index + 1].value >= 0x30, scalars[index + 1].value <= 0x39 {
                index += 1
                while digit() { index += 1 }
            }
            return true
        }
        func space() -> Bool {
            let start = index
            while index < scalars.count, TextWhitespace.contains(scalars[index]) { index += 1 }
            return index > start
        }
        func percent() -> Bool {
            guard index < scalars.count, scalars[index] == "%" else { return false }
            index += 1
            return true
        }
        return number() && space() && number() && percent() && space() && number() && percent() && index == scalars.count
    }

    /// The theme's colours over the defaults of its mode. A colour that is not an HSL triple is
    /// left out.
    static func palette(_ theme: WireValue?) -> NativeReportPalette {
        var colors: [NativeReportInk: String] = [:]
        for ink in NativeReportInk.allCases {
            if case .string(let text)? = theme[ink.rawValue] { colors[ink] = TextWhitespace.trim(text) }
        }
        return NativeReportPalette(isDark: theme["mode"] == .string("dark"), theme: colors)
    }

    /// What the cover and the file name are made from.
    struct Request {
        var kind: ReportKind
        var context: ReportContext
        /// The theme tokens of the request body.
        var theme: WireValue?
        /// The instant the report is generated at.
        var generatedAtMs: Int
        /// When the newest price was stored, as ISO 8601 text.
        var pricesAsOf: String?
        var excludedCategoryCount = 0
        var excludedRecipientCount = 0
    }

    static func cover(_ request: Request) -> NativeReportCover {
        let zone = request.context.zone
        let generated = Double(request.generatedAtMs)
        func fact(_ label: NativeTextKey, _ value: NativeReportText) -> NativeReportCover.Fact { .init(label: .words(label), value: value) }
        var facts = [
            fact(.reportCoverPeriod, periodText(request.context)), fact(.reportCoverCurrency, .verbatim(request.context.currency)),
            fact(.reportCoverGenerated, .day(ReportFormat.day(generated, zone: zone.zone), .weekday)),
        ]
        if let pricesAsOf = request.pricesAsOf, !pricesAsOf.isEmpty {
            var text = NativeReportText.none
            if let time = XLSXWorkbook.isoTime(pricesAsOf), time.isFinite {
                text = .day(ReportFormat.day(time, zone: zone.zone), .long)
                let age = ((generated - time) / 86_400_000).rounded(.down)
                if age > 1 { text = .words(.reportCoverPricesAge, ["date": text, "count": .count(age)]) }
            }
            facts.append(fact(.reportCoverPrices, text))
        } else if request.kind != .financial {
            facts.append(fact(.reportCoverPrices, .words(.reportCoverNoPrices)))
        }
        var filters: [NativeReportText] = []
        if request.excludedCategoryCount > 0 {
            filters.append(
                ReportFormat.counted(
                    .reportCoverCategoryExcluded, .reportCoverCategoriesExcluded, Double(request.excludedCategoryCount)))
        }
        if request.excludedRecipientCount > 0 {
            filters.append(
                ReportFormat.counted(.reportCoverPayeeExcluded, .reportCoverPayeesExcluded, Double(request.excludedRecipientCount)))
        }
        if !filters.isEmpty { facts.append(fact(.reportCoverFilters, .list(filters, separator: ", "))) }
        return NativeReportCover(
            title: .words(request.kind.title), subtitle: .words(request.kind.subtitle), facts: facts,
            year: ReportFormat.day(generated, zone: zone.zone).year)
    }

    static func assemble(_ request: Request, chapters: [NativeReportChapter]) -> NativeReportDocument {
        let day = request.context.zone.day(at: ReportFinancialSections.instant(milliseconds: request.generatedAtMs))
        return NativeReportDocument(
            filename: "vision-\(request.kind.rawValue)-\(day).pdf", palette: palette(request.theme), cover: cover(request),
            chapters: chapters)
    }
}

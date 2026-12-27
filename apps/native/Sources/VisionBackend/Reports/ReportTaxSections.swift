import Foundation
import VisionNativeCore

/// The tax report's sections, from the data `fetchTaxData` returns.
enum ReportTaxSections {
    private typealias F = ReportFormat
    private typealias B = ReportBlocks
    private typealias Cell = NativeReportCell

    /// `value ?? 0` as a number.
    private static func amount(_ value: WireValue?) -> Double { value.isNullish ? 0 : value.n }
    private static func year(_ data: WireValue?) -> NativeReportText { data["taxYear"].isNullish ? .none : F.year(data["taxYear"].n) }

    static func executiveSummary(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "taxExecutiveSummary"
        let currency = context.currency
        let tob = amount(data["tobTotal"])
        let withholding = amount(data["dividendWHTTotal"])
        let sell = amount(data["sellTaxTotal"])
        let fees = amount(data["feesTotal"])
        let other = amount(data["otherTaxTotal"])
        let dividends = amount(data["dividendsReceived"])
        let grossBase: Double? = data["grossDividendBase"].isNullish ? nil : data["grossDividendBase"].n
        let netResult: Double? = data["netDividendResult"].isNullish ? nil : data["netDividendResult"].n
        let unknownConvention = amount(data["unknownDividendConventionCount"])
        let taxes = tob + withholding + sell + other
        let costs = taxes + fees
        let effectiveRate: Double? = grossBase.flatMap { $0 > 0 ? withholding / $0 * 100 : nil }
        let unconverted = data["unconvertedCurrencies"].items
        let unconvertedCount = data["unconvertedCount"].n.isNaN ? 0 : data["unconvertedCount"].n
        // Transactions left out for a missing rate are not "no transactions": the page shows
        // the incomplete-totals warning instead (Astra report 9 #26).
        guard costs > 0 || dividends > 0 || !unconverted.isEmpty else {
            return B.missing(
                id, .reportTaxTitle, .words(.reportTaxSubtitleEmpty, ["year": year(data)]), heading: .reportEmptyTaxData,
                message: .words(.reportEmptyTaxTransactions))
        }
        var blocks: [NativeReportBlock] = []
        func add(_ text: NativeReportText, lead: NativeTextKey? = nil, _ tone: NativeReportTone) {
            blocks.append(.paragraph(NativeReportParagraph(lead: lead.map { .words($0) }, text: text, tone: tone)))
        }
        if let note = periodNote(data["periodNote"]) { add(note, .muted) }
        if data["taxProfile"].isTruthy {
            let profile = data["taxProfile"]
            add(.words(.reportTaxProfile, ["status": status(profile["filingStatus"]), "region": region(profile["region"])]), .muted)
        }
        if !unconverted.isEmpty {
            add(
                F.counted(
                    .reportTaxMissingRateOne, .reportTaxMissingRateOther, unconvertedCount, ["currencies": F.currencies(unconverted)]),
                lead: .reportWarningIncomplete, .warning)
        }
        if unknownConvention > 0 {
            add(
                F.counted(.reportTaxConventionOne, .reportTaxConventionOther, unknownConvention), lead: .reportTaxIncompleteDividends,
                .warning)
        }
        blocks.append(
            .cards(
                [
                    B.card(.reportTaxTotalTaxes, .money(taxes, currency), .negative),
                    B.card(.reportTaxTotalFees, .money(fees, currency), .negative),
                    B.card(.reportTaxTotalCost, .money(costs, currency), .negative),
                    B.card(.reportTaxDividendsRecorded, .money(dividends, currency)),
                ], columns: 4))
        blocks.append(
            .cards(
                [
                    B.card(.reportTaxTob, .money(tob, currency)), B.card(.reportTaxDividendTax, .money(withholding, currency)),
                    B.card(.reportTaxCapitalGains, .money(sell, currency)),
                    B.card(.reportTaxEffectiveRate, effectiveRate.map { B.share($0).text } ?? .words(.reportTaxIncomplete)),
                ], columns: 4))
        func row(_ label: NativeTextKey, _ value: Double) -> [Cell] {
            [Cell(.words(label)), B.money(value, currency, .negative), costs > 0 ? B.share(value / costs * 100) : Cell(.none)]
        }
        blocks.append(
            .table(
                NativeReportTable(
                    columns: [B.text(.reportTaxComponent), B.number(.reportColumnAmount), B.number(.reportTaxShareOfCost)],
                    rows: [
                        row(.reportTaxTob, tob), row(.reportTaxDividendTaxLong, withholding), row(.reportTaxSellTax, sell),
                        row(.reportTaxOtherTaxes, other), row(.reportTaxBrokerFees, fees),
                    ],
                    total: [
                        Cell(.words(.reportTaxNetDividend)),
                        netResult.map { B.money($0, currency, F.tone($0)) } ?? Cell(.words(.reportTaxIncomplete)), Cell(.none),
                    ])))
        return NativeReportChapter(
            id: id, title: .words(.reportTaxTitle), subtitle: .words(.reportTaxSubtitle, ["year": year(data)]), blocks: blocks)
    }

    /// Which years a period runs over, and whose rates it uses.
    private static func periodNote(_ note: WireValue?) -> NativeReportText? {
        guard note.isTruthy else { return nil }
        if case .string(let text)? = note { return .verbatim(text) }
        let years = ["from": F.year(note["from"].n), "to": F.year(note["to"].n), "year": F.year(note["year"].n)]
        if note["months"].isNullish { return .words(.reportTaxSpanCustom, years) }
        return .words(.reportTaxSpanRolling, years.merging(["months": .count(note["months"].n)]) { given, _ in given })
    }

    private static let statuses: [String: NativeTextKey] = [
        "single": .reportTaxSingle, "married": .reportTaxMarried, "married_joint": .reportTaxMarriedJoint,
        "cohabiting": .reportTaxCohabiting,
    ]
    private static let regions: [String: NativeTextKey] = [
        "flanders": .taxProfileRegionFlandersLabel, "wallonia": .taxProfileRegionWalloniaLabel,
        "brussels": .taxProfileRegionBrusselsLabel,
    ]

    private static func status(_ value: WireValue?) -> NativeReportText {
        value.isNullish ? .none : statuses[value.s].map { .words($0) } ?? .verbatim(value.s)
    }

    private static func region(_ value: WireValue?) -> NativeReportText {
        value.isNullish ? .none : regions[value.s].map { .words($0) } ?? .verbatim(value.s)
    }

    static func typeBreakdown(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "taxTypeBreakdown"
        let currency = context.currency
        let all: [(label: NativeTextKey, amount: Double)] = [
            (.reportTaxTob, amount(data["tobTotal"])), (.reportTaxDividendTax, amount(data["dividendWHTTotal"])),
            (.reportTaxSellTax, amount(data["sellTaxTotal"])), (.reportTaxBrokerFees, amount(data["feesTotal"])),
            (.reportTaxOtherTaxes, amount(data["otherTaxTotal"])),
        ]
        let components = F.sorted(all.filter { $0.amount > 0 }) { a, b in F.descending(a.amount, b.amount) }
        if components.isEmpty {
            return B.missing(
                id, .reportTaxTypesTitle, .words(.reportTaxTypesSubtitleEmpty), heading: .reportEmptyTaxData,
                message: .words(.reportEmptyTaxTransactions))
        }
        let total = F.decimalSum(components.map(\.amount))
        return NativeReportChapter(
            id: id, title: .words(.reportTaxTypesTitle),
            subtitle: .words(
                .reportTaxTypesSubtitle, ["amount": .money(total, currency), "count": .count(Double(components.count))]),
            blocks: [
                .bars(components.map { B.bar(.words($0.label), $0.amount, currency) }),
                .table(
                    NativeReportTable(
                        columns: [B.text(.reportTaxTypesType), B.number(.reportColumnAmount), B.number(.reportColumnShare)],
                        rows: components.map {
                            [
                                Cell(.words($0.label)), B.money($0.amount, currency, .negative),
                                total > 0 ? B.share($0.amount / total * 100) : Cell(.none),
                            ]
                        })),
            ])
    }

    /// Taxes and fees beside each other, as columns and as a table with their sum.
    private static func taxesAndFees(
        _ heading: NativeTextKey, _ rows: [(label: NativeReportText, taxes: Double, fees: Double)], _ code: String
    ) -> [NativeReportBlock] {
        [
            .chart(
                NativeReportChart(
                    kind: .columns, labels: rows.map(\.label),
                    series: [
                        .init(label: .words(.reportColumnTaxes), ink: .chart1, values: rows.map(\.taxes)),
                        .init(label: .words(.reportColumnFees), ink: .chart2, values: rows.map(\.fees)),
                    ])),
            .table(
                NativeReportTable(
                    columns: [
                        B.text(heading), B.number(.reportColumnTaxes), B.number(.reportColumnFees), B.number(.reportColumnTotal),
                    ],
                    rows: rows.map {
                        [
                            Cell($0.label), B.money($0.taxes, code, .negative), B.money($0.fees, code, .negative),
                            B.money(F.decimalSum([$0.taxes, $0.fees]), code, .negative),
                        ]
                    })),
        ]
    }

    static func byAssetClass(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "taxByAssetClass"
        let all = data["byAssetClass"].items.map {
            (label: F.assetClass($0["assetClass"].s, isPlural: true), taxes: $0["taxes"].n, fees: $0["fees"].n)
        }
        let classes = F.sorted(all.filter { $0.taxes > 0 || $0.fees > 0 }) { a, b in
            F.descending(F.decimalSum([a.taxes, a.fees]), F.decimalSum([b.taxes, b.fees]))
        }
        if classes.isEmpty {
            return B.missing(
                id, .reportTaxClassesTitle, .words(.reportTaxClassesSubtitleEmpty), heading: .reportEmptyData,
                message: .words(.reportTaxClassesEmpty))
        }
        return NativeReportChapter(
            id: id, title: .words(.reportTaxClassesTitle),
            subtitle: F.counted(.reportTaxClassesSubtitleOne, .reportTaxClassesSubtitleOther, Double(classes.count)),
            blocks: taxesAndFees(.reportColumnAssetClass, classes, context.currency))
    }

    static func monthlyTrend(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "taxMonthlyTrend"
        let byMonth = data["byMonth"].items
        if byMonth.isEmpty {
            return B.missing(
                id, .reportTaxMonthsTitle, .words(.reportTaxMonthsSubtitleEmpty), heading: .reportTaxMonthsEmptyTitle,
                message: .words(.reportEmptyTaxTransactions))
        }
        let sorted = F.sorted(byMonth) { a, b in
            a["year"].n != b["year"].n ? a["year"].n - b["year"].n : a["month"].n - b["month"].n
        }
        let rows = sorted.map { month in
            (
                label: F.month(month), taxes: F.decimalSum([month["tob"].n, month["wht"].n, month["sell"].n, month["other"].n]),
                fees: month["fees"].n
            )
        }
        return NativeReportChapter(
            id: id, title: .words(.reportTaxMonthsTitle),
            subtitle: F.counted(.reportTaxMonthsSubtitleMonth, .reportTaxMonthsSubtitleMonths, Double(rows.count)),
            blocks: taxesAndFees(.reportColumnMonth, rows, context.currency))
    }

    static func topInvestmentsByCost(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "topInvestmentsByCost"
        let currency = context.currency
        let byInvestment = data["byInvestment"].items
        if byInvestment.isEmpty {
            return B.missing(
                id, .reportTaxCostsTitle, .words(.reportTaxCostsSubtitleEmpty), heading: .reportEmptyData,
                message: .words(.reportTaxCostsEmpty))
        }
        let sorted = F.sorted(byInvestment) { a, b in F.descending(a["total"].n, b["total"].n) }.prefix(15)
        return NativeReportChapter(
            id: id, title: .words(.reportTaxCostsTitle),
            subtitle: .words(
                .reportTaxCostsSubtitle, ["shown": .count(Double(sorted.count)), "count": .count(Double(byInvestment.count))]),
            blocks: [
                .table(
                    NativeReportTable(
                        columns: [
                            B.rank, B.text(.reportColumnInvestment), B.text(.reportColumnSymbol),
                            B.Column(.verbatim("TOB"), isNumber: true), B.number(.reportTaxCostsDividendTax),
                            B.number(.reportTaxCostsSellTax), B.number(.reportTaxCostsOther), B.number(.reportColumnFees),
                            B.number(.reportTaxTotalCost),
                        ],
                        rows: sorted.enumerated().map { index, row in
                            [B.rank(index), Cell(.verbatim(row["name"].s)), Cell(F.symbol(row))]
                                + ["tob", "wht", "sell", "other", "fees"].map { B.money(row[$0].n, currency, .negative) }
                                + [Cell(.money(row["total"].n, currency), tone: .negative, look: .strong)]
                        }))
            ])
    }

    static func feeBreakdown(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "feeBreakdown"
        let currency = context.currency
        let all = data["byAssetClass"].items.map { (label: F.assetClass($0["assetClass"].s, isPlural: true), fees: $0["fees"].n) }
        let rows = F.sorted(all.filter { $0.fees > 0 }) { a, b in F.descending(a.fees, b.fees) }
        let totalFees = amount(data["feesTotal"])
        if rows.isEmpty && totalFees == 0 {
            return B.missing(
                id, .reportFeesTitle, .words(.reportFeesSubtitleEmpty), heading: .reportFeesEmptyTitle, message: .words(.reportFeesEmpty))
        }
        func share(_ fees: Double) -> Double {
            guard totalFees > 0, let part = try? PrecisionDecimal(fees), let whole = try? PrecisionDecimal(totalFees),
                let ratio = try? part.dividedBy(whole)
            else { return 0 }
            return ratio.times(PrecisionDecimal(100)).toNumber
        }
        let total = NativeReportText.money(totalFees, currency)
        var blocks: [NativeReportBlock] = [
            .paragraph(NativeReportParagraph(text: .words(.reportFeesNoDetail, ["amount": total]), tone: .muted))
        ]
        if !rows.isEmpty {
            blocks = [
                .bars(rows.prefix(8).map { B.bar($0.label, $0.fees, currency) }),
                .table(
                    NativeReportTable(
                        columns: [B.text(.reportColumnAssetClass), B.number(.reportFeesPaid), B.number(.reportColumnShare)],
                        rows: rows.map { [Cell($0.label), B.money($0.fees, currency, .negative), B.share(share($0.fees))] })),
            ]
        }
        return NativeReportChapter(
            id: id, title: .words(.reportFeesTitle), subtitle: .words(.reportFeesSubtitle, ["amount": total]), blocks: blocks)
    }

    // MARK: - Belgian rules

    private static let tobLabels: [String: NativeTextKey] = [
        "bonds": .reportRulesBonds, "sharesAndOther": .reportRulesShares, "accumulatingFunds": .reportRulesAccumulating,
        "distributingFunds": .reportRulesDistributing,
    ]

    /// The amounts are in EUR whatever the report's currency.
    static func belgianRules(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "belgianRulesSummary"
        let tables = data["taxTables"]
        let incomeTax = data["precomputedPIT"]
        let year = ["year": year(data)]
        if !tables.isTruthy && !incomeTax.isTruthy {
            return B.missing(
                id, .reportRulesTitle, .words(.reportRulesSubtitleEmpty, year), heading: .reportRulesEmptyTitle,
                message: .words(.reportRulesEmpty, year))
        }
        let tobRows = (tables["tob"]?.objectValue?.entries ?? []).map { key, bracket in
            [
                Cell(tobLabels[key].map { .words($0) } ?? .verbatim(key)),
                B.share(bracket["rate"].n * 100, digits: 2), euro(bracket["cap"]),
            ]
        }
        let exemption = tables["dividendExemption"].isNullish ? Cell(.none) : euro(tables["dividendExemption"])
        let rate = tables["dividendWHTRate"].isNullish ? Cell(.none) : B.share(tables["dividendWHTRate"].n * 100)
        var blocks: [NativeReportBlock] = [
            .sideBySide([
                [
                    .caption(.words(.reportRulesDividendTax)),
                    .table(
                        NativeReportTable(
                            columns: [B.text(.reportRulesDividendTax), B.number(.reportColumnRate)], showsHead: false,
                            rows: [
                                [Cell(.words(.reportRulesExemption)), exemption], [Cell(.words(.reportRulesDividendRate)), rate],
                            ])),
                ],
                [
                    .caption(.words(.reportRulesTob)),
                    .table(
                        NativeReportTable(
                            columns: [B.text(.reportRulesInstrument), B.number(.reportColumnRate), B.number(.reportRulesCap)],
                            rows: tobRows)),
                ],
            ])
        ]
        if incomeTax.isTruthy {
            blocks += incomeTaxBlocks(incomeTax, profile: data["taxProfile"])
        } else {
            blocks.append(.paragraph(NativeReportParagraph(text: .words(.reportRulesNoIncomeTax))))
        }
        blocks += householdBlocks(data["precomputedHousehold"], household: data["household"])
        // A year without its own table borrows the latest one; say so instead of presenting it
        // as that year's rules (Astra report 9 #23).
        let subtitle: NativeReportText =
            tables["approximated"].isTruthy
            ? .words(.reportRulesSubtitleBorrowed, year.merging(["from": F.year(tables["approximatedFrom"].n)]) { given, _ in given })
            : .words(.reportRulesSubtitle, year)
        return NativeReportChapter(id: id, title: .words(.reportRulesTitleYear, year), subtitle: subtitle, blocks: blocks)
    }

    private static func euro(_ value: WireValue?, _ tone: NativeReportTone = .plain) -> Cell {
        value.isNullish ? Cell(.none) : B.money(value.n, "EUR", tone)
    }

    private static func partnerName(_ id: WireValue?, _ household: WireValue?) -> NativeReportText {
        let isPartner = id == .some(.string("B"))
        let label = NativeReportText.words(isPartner ? .reportHouseholdPartner : .reportHouseholdYou)
        guard case .string(let name)? = household["partners"].items.first(where: { $0["id"] == id })?["displayName"] else { return label }
        let trimmed = TextWhitespace.trim(name)
        return trimmed.isEmpty ? label : .list([label, .verbatim("(\(trimmed))")], separator: " ")
    }

    private static let modes: [String: NativeTextKey] = [
        "single": .reportHouseholdSingle, "separate": .reportHouseholdSeparate, "joint": .reportHouseholdJoint,
    ]

    static func householdBlocks(_ result: WireValue?, household: WireValue?) -> [NativeReportBlock] {
        let partners = result["partners"].items
        guard result.isTruthy, partners.count >= 2 else { return [] }
        func total(_ key: String) -> NativeReportText { .money(F.decimalSum(partners.map { $0[key].n }), "EUR") }
        let mode: NativeReportText = modes[result["assessmentMode"].s].map { .words($0) } ?? .none
        let assessment: NativeReportText =
            result["legalBasis"].isTruthy
            ? .words(.reportHouseholdAssessmentBasis, ["mode": mode, "basis": .verbatim(result["legalBasis"].s)])
            : .words(.reportHouseholdAssessment, ["mode": mode])
        var blocks: [NativeReportBlock] = [
            .caption(.words(.reportHouseholdTitle)), .paragraph(NativeReportParagraph(text: assessment, tone: .muted)),
            .table(
                NativeReportTable(
                    columns: [
                        B.text(.reportHouseholdPartner), B.number(.reportHouseholdGrossIncome), B.number(.reportIncomeTaxTaxable),
                        B.number(.reportIncomeTaxTax),
                    ],
                    rows: partners.map {
                        [
                            Cell(partnerName($0["partnerId"], household)), euro($0["grossIncome"]), euro($0["taxableIncome"]),
                            euro($0["totalPIT"], .negative),
                        ]
                    },
                    total: [
                        Cell(.words(.reportHouseholdTotal)), Cell(total("grossIncome")), Cell(total("taxableIncome")),
                        Cell(total("totalPIT"), tone: .negative),
                    ])),
        ]
        if result["assessmentMode"] == .some(.string("joint")) {
            let quotient = result["quotient"]
            var text = NativeReportText.words(.reportHouseholdNoQuotient)
            if quotient["applied"].isTruthy && quotient["fromPartnerId"].isTruthy && quotient["toPartnerId"].isTruthy {
                text = .words(
                    .reportHouseholdQuotient,
                    [
                        "amount": .money(quotient["transfer"].n, "EUR"), "from": partnerName(quotient["fromPartnerId"], household),
                        "to": partnerName(quotient["toPartnerId"], household), "benefit": .money(quotient["benefit"].n, "EUR"),
                    ])
            }
            blocks.append(.paragraph(NativeReportParagraph(text: text, tone: .muted)))
        }
        return blocks
    }

    private static func incomeTaxBlocks(_ incomeTax: WireValue?, profile: WireValue?) -> [NativeReportBlock] {
        var blocks: [NativeReportBlock] = [.caption(.words(.reportIncomeTaxTitle))]
        if profile.isTruthy {
            let text = NativeReportText.words(
                .reportIncomeTaxProfile, ["status": status(profile["filingStatus"]), "amount": euro(incomeTax["taxableIncome"]).text])
            blocks.append(.paragraph(NativeReportParagraph(text: text, tone: .muted)))
        }
        let brackets = incomeTax["brackets"].items
        // The app's own estimate has no taxable amount per bracket: no column of dashes then.
        let hasTaxable = brackets.contains { !$0["taxableIncome"].isNullish }
        let rows = brackets.map { bracket in
            [
                bracket["label"].isNullish ? Cell(.none) : Cell(.verbatim(bracket["label"].s)),
                bracket["rate"].isNullish ? Cell(.none) : B.share(bracket["rate"].n),
            ] + (hasTaxable ? [euro(bracket["taxableIncome"])] : []) + [euro(bracket["taxAmount"], .negative)]
        }
        if rows.isEmpty {
            blocks.append(.paragraph(NativeReportParagraph(text: .words(.reportIncomeTaxNoDetail), tone: .muted)))
        } else {
            let total =
                [Cell(.words(.reportIncomeTaxTotal)), Cell(.empty)] + (hasTaxable ? [Cell(.empty)] : [])
                + [euro(incomeTax["totalTax"], .negative)]
            blocks.append(
                .table(
                    NativeReportTable(
                        columns: [B.text(.reportIncomeTaxBracket), B.number(.reportColumnRate)]
                            + (hasTaxable ? [B.number(.reportIncomeTaxTaxable)] : []) + [B.number(.reportIncomeTaxTax)],
                        rows: rows, total: incomeTax["totalTax"].isNullish ? nil : total)))
        }
        return blocks
    }
}

import Foundation
import VisionNativeCore

/// The portfolio report's sections, from the data `fetchPortfolioData` returns.
enum ReportPortfolioSections {
    private typealias F = ReportFormat
    private typealias B = ReportBlocks
    private typealias Cell = NativeReportCell

    static func executiveSummary(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "portfolioExecutiveSummary"
        let currency = context.currency
        let summary = data["executiveSummary"]
        guard summary.isTruthy else {
            return B.missing(
                id, .reportPortfolioTitle, .words(.reportPortfolioSubtitleEmpty), heading: .reportPortfolioEmptyTitle,
                message: .words(.reportPortfolioEmpty))
        }
        let gain = summary["totalGainLoss"].n
        let share = summary["returnPct"].n
        let afterInflation = summary["inflationAdjustedValue"]
        var blocks: [NativeReportBlock] = B.unvaluedNote(data["breakdown"].items)
        blocks += [
            .cards(
                [
                    B.card(.reportPortfolioTotalValue, .money(summary["totalValue"].n, currency)),
                    B.card(.reportPortfolioTotalInvested, .money(summary["totalInvested"].n, currency)),
                    B.card(.reportPortfolioGain, .money(gain, currency), F.tone(gain), detail: B.signed(share, F.tone(gain))),
                    B.card(
                        .reportPortfolioDividends, .money(summary["totalDividends"].n, currency),
                        detail: Cell(.words(.reportPortfolioPeriodTotal))),
                ], columns: 4),
            .cards(
                [
                    B.card(.reportPortfolioReturnShare, B.signed(share).text, F.tone(share)),
                    B.card(
                        .reportPortfolioAfterInflation,
                        afterInflation.isNullish ? .words(.reportPortfolioUnavailable) : .money(afterInflation.n, currency)),
                    B.card(
                        .reportPortfolioHoldings, .count(summary["holdingsCount"].n), detail: Cell(.words(.reportPortfolioActive))),
                ], columns: 3),
        ]
        let holdings = summary["topHoldings"].items
        if !holdings.isEmpty {
            blocks.append(.heading(.words(.reportPortfolioTopHoldings), detail: nil))
            blocks.append(
                .table(
                    NativeReportTable(
                        columns: [
                            B.text(.reportColumnInvestment), B.text(.reportColumnSymbol),
                            B.Column(.words(.reportPortfolioValueIn, ["currency": .verbatim(currency)]), isNumber: true),
                            B.number(.reportColumnUnrealisedGain),
                        ],
                        rows: holdings.map { row in
                            [
                                Cell(.verbatim(row["name"].s)), Cell(F.symbol(row)), B.money(row["currentValue"].n, currency),
                                B.money(row["gainLoss"].n, currency, F.tone(row["gainLoss"].n)),
                            ]
                        })))
        }
        let subtitle: NativeReportText =
            summary["valuationDate"].isTruthy
            ? .words(.reportPortfolioValuedOn, ["date": F.date(summary["valuationDate"], zone: context.localZone)])
            : .words(.reportPortfolioValuedNow)
        return NativeReportChapter(id: id, title: .words(.reportPortfolioTitle), subtitle: subtitle, blocks: blocks)
    }

    /// The buckets from large to small, or nil when there is nothing invested.
    private static func classes(_ data: WireValue?) -> [B.Bucket]? {
        let latest = data["totalsFromHoldings"].isTruthy ? nil : data["snapshots"].items.last
        let breakdown = data["breakdown"].items
        if !latest.isTruthy && breakdown.isEmpty { return nil }
        return F.sorted(B.assetClassBuckets(latest: latest, breakdown: breakdown)) { a, b in b.value - a.value }
    }

    static func allocation(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "portfolioAllocation"
        let currency = context.currency
        guard let classes = classes(data) else {
            return B.missing(
                id, .reportAllocationTitle, .words(.reportAllocationSubtitleEmpty), heading: .reportAllocationEmptyTitle,
                message: .words(.reportAllocationEmpty))
        }
        let total = classes.reduce(0) { $0 + $1.value }
        return NativeReportChapter(
            id: id, title: .words(.reportAllocationTitle), subtitle: .words(.reportAllocationSubtitle),
            blocks: B.unvaluedNote(data["breakdown"].items) + [
                .bars(classes.prefix(8).map { B.bar($0.label, $0.value, currency) }),
                .table(
                    NativeReportTable(
                        columns: [
                            B.text(.reportColumnAssetClass), B.number(.reportColumnValue), B.number(.reportColumnInvested),
                            B.number(.reportColumnAllocation), B.number(.reportColumnUnrealisedGain),
                        ],
                        rows: classes.map { row in
                            let gain = row.value - row.invested
                            return [
                                Cell(row.label), B.money(row.value, currency), B.money(row.invested, currency),
                                B.share(total > 0 ? row.value / total * 100 : 0),
                                B.money(gain, currency, gain >= 0 ? .positive : .negative),
                            ]
                        })),
            ])
    }

    static func topHoldings(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "topHoldings"
        let currency = context.currency
        let breakdown = data["breakdown"].items
        if breakdown.isEmpty {
            return B.missing(
                id, .reportHoldingsTitle, .words(.reportHoldingsSubtitleEmpty), heading: .reportHoldingsEmptyTitle,
                message: .words(.reportHoldingsEmpty))
        }
        let sorted = F.sorted(breakdown) { a, b in F.descending(a["currentValue"].n, b["currentValue"].n) }.prefix(15)
        let totalValue = F.decimalSum(breakdown.map { $0["currentValue"].n })
        return NativeReportChapter(
            id: id, title: .words(.reportHoldingsTitle),
            subtitle: .words(
                .reportHoldingsSubtitle, ["shown": .count(Double(sorted.count)), "count": .count(Double(breakdown.count))]),
            blocks: B.unvaluedNote(breakdown) + [
                .table(
                    NativeReportTable(
                        columns: [
                            B.rank, B.text(.reportColumnInvestment), B.text(.reportColumnSymbol), B.text(.reportColumnType),
                            B.number(.reportColumnInvested), B.number(.reportColumnValue), B.number(.reportColumnGain),
                            B.number(.reportColumnReturn), B.number(.reportColumnShare),
                        ],
                        rows: sorted.enumerated().map { index, row in
                            let value = row["currentValue"].n
                            let gain = row["gainLoss"].n
                            let invested = row["totalInvested"].n
                            let identity = [
                                B.rank(index), Cell(.verbatim(row["name"].s)), Cell(F.symbol(row)),
                                Cell(F.assetClass(row["assetClass"].s), look: .badge),
                            ]
                            if row["valuationUnavailable"].isTruthy {
                                // Without a quote the money put in is still known; without a rate it is not.
                                let unknown = Cell(.words(.reportPortfolioUnavailable))
                                return identity
                                    + [invested > 0 ? B.money(invested, currency) : unknown, unknown, Cell(.none), Cell(.none), Cell(.none)]
                            }
                            if row["gainUnavailable"].isTruthy {
                                let unknown = Cell(.words(.reportPortfolioUnavailable))
                                return identity
                                    + [unknown, B.money(value, currency), unknown, Cell(.none), share(value, of: totalValue)]
                            }
                            return identity + [
                                B.money(invested, currency),
                                B.money(value, currency), B.money(gain, currency, F.tone(gain)),
                                B.signed(row["gainLossPercent"].n, F.tone(gain)), share(value, of: totalValue),
                            ]
                        }))
            ])
    }

    private static func share(_ value: Double, of total: Double) -> Cell {
        Cell(.percent(total > 0 ? value / total * 100 : 0, digits: 1, isSigned: false), tone: .muted)
    }

    static func performanceTrend(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "performanceTrend"
        let currency = context.currency
        let points = data["performanceTrend"]["points"].items
        if points.isEmpty {
            // A currency the history is never kept in: the section names the ones that work.
            let kept = data["historyCurrencies"].items.map { NativeReportText.verbatim($0.s) }
            return B.missing(
                id, .reportTrendTitle, .words(.reportTrendSubtitleEmpty), heading: .reportTrendEmptyTitle,
                message: kept.isEmpty
                    ? .words(.reportTrendEmpty)
                    : .words(
                        kept.count == 1 ? .reportTrendKeptInOne : .reportTrendKeptInOther,
                        ["currencies": .list(kept.count == 1 ? kept : kept.dropLast(), separator: ", "), "last": kept[kept.count - 1]]))
        }
        var blocks: [NativeReportBlock] = [
            .chart(
                NativeReportChart(
                    kind: .lines, labels: points.map(F.month),
                    series: [
                        .init(label: .words(.reportTrendValue), ink: .chart1, values: points.map { $0["value"].n }),
                        .init(label: .words(.reportTrendInvested), ink: .chart2, values: points.map { $0["invested"].n }),
                        .init(
                            label: .words(.reportPortfolioAfterInflation), ink: .chart4,
                            values: points.map { $0["inflationAdjustedValue"].n }),
                    ]))
        ]
        let rows = data["performanceTrend"]["tablePoints"].items.map { point in
            let gain = point["gainLoss"].n
            return [
                Cell(F.month(point)), B.money(point["invested"].n, currency), B.money(point["value"].n, currency),
                B.money(gain, currency, F.tone(gain)), B.signed(point["returnPct"].n, F.tone(gain)),
            ]
        }
        if !rows.isEmpty {
            blocks.append(
                .table(
                    NativeReportTable(
                        columns: [
                            B.text(.reportColumnMonth), B.number(.reportColumnInvested), B.number(.reportColumnValue),
                            B.number(.reportColumnGain), B.number(.reportPortfolioReturnShare),
                        ], rows: rows)))
        }
        return NativeReportChapter(
            id: id, title: .words(.reportTrendTitle),
            subtitle: .words(.reportTrendSubtitle, ["count": .count(Double(points.count))]), blocks: blocks)
    }

    static func assetClassDetail(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "assetClassDetail"
        let currency = context.currency
        guard let classes = classes(data) else {
            return B.missing(
                id, .reportClassesTitle, .words(.reportClassesSubtitleEmpty), heading: .reportEmptyData,
                message: .words(.reportClassesEmpty))
        }
        let total = classes.reduce(0) { $0 + $1.value }
        return NativeReportChapter(
            id: id, title: .words(.reportClassesTitle), subtitle: .words(.reportClassesSubtitle),
            blocks: B.unvaluedNote(data["breakdown"].items) + [
                .chart(
                    NativeReportChart(
                        kind: .columns, labels: classes.map(\.label),
                        series: [
                            .init(label: .words(.reportColumnInvested), ink: .chart2, values: classes.map(\.invested)),
                            .init(label: .words(.reportColumnValue), ink: .chart1, values: classes.map(\.value)),
                        ])),
                .table(
                    NativeReportTable(
                        columns: [
                            B.text(.reportColumnAssetClass), B.number(.reportColumnInvested), B.number(.reportColumnValue),
                            B.number(.reportColumnGain), B.number(.reportColumnReturn), B.number(.reportColumnShare),
                        ],
                        rows: classes.map { row in
                            let gain = row.value - row.invested
                            return [
                                Cell(row.label), B.money(row.invested, currency), B.money(row.value, currency),
                                B.money(gain, currency, F.tone(gain)),
                                B.signed(row.invested > 0 ? gain / row.invested * 100 : 0, F.tone(gain)), share(row.value, of: total),
                            ]
                        })),
            ])
    }

    static func dividendIncome(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "dividendIncome"
        let currency = context.currency
        let dividends = data["dividends"]
        let byMonth = dividends["byMonth"].items
        let byInvestment = dividends["byInvestment"].items
        let unconverted = dividends["unconvertedCount"].isNullish ? 0 : dividends["unconvertedCount"].n
        // In-kind dividends (income received as units) count too: a portfolio with only those
        // is not "no dividends" (Astra report 9 #28).
        let inKind = dividends["inKindIncomeCount"].isNullish ? 0 : dividends["inKindIncomeCount"].n
        if byMonth.isEmpty && byInvestment.isEmpty && unconverted == 0 && inKind == 0 {
            return B.missing(
                id, .reportDividendsTitle, .words(.reportDividendsSubtitleEmpty), heading: .reportDividendsEmptyTitle,
                message: .words(.reportDividendsEmpty))
        }
        var blocks: [NativeReportBlock] = []
        if unconverted > 0 {
            blocks.append(
                .paragraph(
                    NativeReportParagraph(
                        lead: .words(.reportWarningIncomplete),
                        text: F.counted(
                            .reportDividendsMissingRateOne, .reportDividendsMissingRateOther, unconverted,
                            ["currencies": F.currencies(dividends["unconvertedCurrencies"].items)]),
                        tone: .warning)))
        }
        if inKind > 0 {
            blocks.append(
                .paragraph(
                    NativeReportParagraph(
                        text: F.counted(
                            .reportDividendsInKindOne, .reportDividendsInKindOther, inKind,
                            ["amount": .money(dividends["totalInKindIncome"].n, currency)]))))
        }
        if !byMonth.isEmpty {
            blocks.append(
                .chart(
                    NativeReportChart(
                        kind: .columns, labels: byMonth.map(F.month),
                        series: [.init(label: .words(.reportPortfolioDividends), ink: .chart3, values: byMonth.map { $0["amount"].n })])))
        }
        if !byInvestment.isEmpty {
            blocks.append(
                .table(
                    NativeReportTable(
                        columns: [
                            B.text(.reportColumnInvestment), B.text(.reportColumnSymbol), B.text(.reportColumnType),
                            B.number(.reportDividendsTotal),
                        ],
                        rows: byInvestment.prefix(10).map { row in
                            [
                                Cell(.verbatim(row["name"].s)), Cell(F.symbol(row)), Cell(F.assetClass(row["assetClass"].s)),
                                B.money(row["total"].n, currency),
                            ]
                        })))
        }
        return NativeReportChapter(
            id: id, title: .words(.reportDividendsTitle),
            subtitle: F.counted(
                .reportDividendsSubtitleMonth, .reportDividendsSubtitleMonths, Double(byMonth.count),
                ["amount": .money(F.decimalSum(byMonth.map { $0["amount"].n }), currency)]),
            blocks: blocks)
    }
}

import Foundation
import VisionNativeCore

/// A report period (`Period` of `services/reports/dataFetcher.ts`).
enum ReportPeriod: Equatable, Sendable {
    case yearToDate
    case rolling(months: Double)
    case custom(from: String, to: String)
    case year(Double)
    /// Any other kind: all time.
    case allTime

    private enum Kind: String {
        case ytd, rolling, custom, year
    }

    /// The period of a request body.
    init(_ wire: WireValue?) {
        switch wire["kind"]?.stringValue.flatMap(Kind.init(rawValue:)) {
        case .ytd: self = .yearToDate
        case .rolling: self = .rolling(months: wire["months"].n)
        case .custom: self = .custom(from: wire["from"].s, to: wire["to"].s)
        case .year: self = .year(wire["year"].n)
        case nil: self = .allTime
        }
    }
}

/// What every section receives beside its data.
struct ReportContext {
    var currency: String
    var period: ReportPeriod
    /// "Now", for year-to-date and rolling periods.
    var nowMs: Int
    var zone: AppTimeZone
    /// The machine's zone: a date and time without a zone is shown as its day there.
    var localZone: TimeZone = .current
}

/// The financial report's sections (`services/reports/sections`), from the data
/// `fetchFinancialData` returns.
enum ReportFinancialSections {
    private typealias F = ReportFormat
    private typealias B = ReportBlocks
    private typealias Cell = NativeReportCell

    /// The report's generated-at epoch milliseconds (a JSON wire value) as the typed instant
    /// the zone math reads (ADR-276).
    static func instant(milliseconds: Int) -> Date {
        Date(timeIntervalSince1970: Double(milliseconds) / 1000)
    }

    /// `filterMonthsByPeriod(months, period)`.
    static func months(_ months: WireValue?, in context: ReportContext) -> [WireValue] {
        let rows = months.items
        if rows.isEmpty { return [] }
        let now = context.zone.parts(at: Self.instant(milliseconds: context.nowMs))
        switch context.period {
        case .yearToDate:
            return rows.filter { $0["year"].n == Double(now.year) }
        case .rolling(let count):
            // `Date.UTC` truncates its arguments; a month count that is not finite matches nothing.
            guard count.isFinite else { return [] }
            let cutoff = CalendarDays.carriedDayNumber(year: now.year, monthIndex: now.month - Int(count), day: 1)
            return rows.filter { row in
                let year = row["year"].n
                let month = row["month"].n
                guard year.isFinite, month.isFinite else { return false }
                return CalendarDays.carriedDayNumber(year: Int(year), monthIndex: Int(month) - 1, day: 1) >= cutoff
            }
        case .custom(let from, let to):
            let lower = Array(from.utf16.prefix(7))
            let upper = Array(to.utf16.prefix(7))
            return rows.filter { row in
                let key = Array(monthKey(row).utf16)
                return !key.lexicographicallyPrecedes(lower) && !upper.lexicographicallyPrecedes(key)
            }
        case .year(let year):
            return rows.filter { $0["year"].n == year }
        case .allTime:
            return rows
        }
    }

    /// A month row's `YYYY-MM`.
    private static func monthKey(_ row: WireValue) -> String {
        let month = row["month"].s
        return "\(row["year"].s)-\(String(repeating: "0", count: max(0, 2 - month.utf16.count)))\(month)"
    }

    /// The notice of a section without rows: amounts left out for want of a rate are not "no data".
    private static func emptyMessage(_ data: WireValue?, _ message: NativeTextKey) -> NativeReportText {
        let currencies = data["unconverted_currencies"].items
        if currencies.isEmpty { return .words(message) }
        return .words(.reportEmptyLeftOut, ["currencies": F.currencies(currencies)])
    }

    private static func sum(_ rows: [WireValue], _ key: String) -> Double { rows.reduce(0) { $0 + $1[key].n } }

    /// A month's income, expenses, net and number of transactions.
    private static func monthRow(_ month: WireValue, _ code: String) -> [Cell] {
        let net = month["net_amount"].n
        return [
            Cell(F.month(month)), B.money(month["total_income"].n, code, .positive),
            B.money(abs(month["total_spending"].n), code, .negative), B.money(net, code, F.tone(net)),
            Cell(.count(month["transaction_count"].n)),
        ]
    }

    private static let monthColumns = [
        B.text(.reportColumnMonth), B.number(.reportColumnIncome), B.number(.reportColumnExpenses), B.number(.reportColumnNet),
        B.number(.reportColumnTransactions),
    ]

    static func executiveSummary(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "executiveSummary"
        let currency = context.currency
        guard data["monthly"].isTruthy else {
            return B.missing(
                id, .reportSummaryTitle, .words(.reportSummarySubtitle), heading: .reportEmptyUnavailable,
                message: .words(.reportEmptyMonthly))
        }
        let months = months(data["monthly"]["months"], in: context)
        let totalIncome = sum(months, "total_income")
        let totalSpending = sum(months, "total_spending")
        let netAmount = sum(months, "net_amount")
        let txCount = sum(months, "transaction_count")
        // The averages stand on the same months as Statistics (A10-11).
        let now = context.zone.parts(at: Self.instant(milliseconds: context.nowMs))
        let observed = ObservedMonths.of(
            months, currentPeriod: AggregationsArea.yearMonthKey(now.year, now.month), period: monthKey,
            hasRecords: { (row: WireValue) -> Bool in row["transaction_count"].n > 0 })
        let count = Double(max(observed.count, 1))
        let averageSpending = abs(sum(observed, "total_spending")) / count
        let averageIncome = sum(observed, "total_income") / count
        let averageNet = averageIncome - averageSpending
        let averageCount = NumberText.round(sum(observed, "transaction_count") / count)

        var blocks = B.unconvertedNote(data["monthly"])
        blocks += [
            .cards(
                [
                    B.card(
                        .reportSummaryTotalIncome, .money(totalIncome, currency), .positive,
                        detail: Cell(F.counted(.reportCountMonth, .reportCountMonths, Double(months.count)))),
                    B.card(.reportSummaryTotalExpenses, .money(abs(totalSpending), currency), .negative),
                    B.card(.reportSummaryNetPosition, .money(netAmount, currency), F.tone(netAmount)),
                    B.card(
                        .reportSummaryTransactions, .count(txCount),
                        detail: Cell(.words(.reportSummaryPerMonth, ["count": .count(averageCount)]))),
                ], columns: 4),
            .cards(
                [
                    B.card(.reportSummaryAverageIncome, .money(averageIncome, currency), .positive),
                    B.card(.reportSummaryAverageExpenses, .money(averageSpending, currency), .negative),
                    B.card(.reportSummaryAverageNet, .money(averageNet, currency), F.tone(averageNet)),
                ], columns: 3),
        ]
        if months.isEmpty {
            blocks.append(.missing(heading: nil, message: .words(.reportSummaryEmpty)))
        } else {
            blocks.append(
                .table(NativeReportTable(columns: monthColumns, rows: months.reversed().prefix(24).map { monthRow($0, currency) })))
            if months.count > 24 { blocks.append(note(.reportSummaryLastMonths, months.count)) }
        }
        if data["filteredMonthly"].isTruthy {
            let filtered = Self.months(data["filteredMonthly"]["months"], in: context)
            func row(_ label: NativeTextKey, _ filtered: Double, _ all: Double) -> [Cell] {
                [
                    Cell(.words(label)), B.money(filtered, currency), B.money(all, currency),
                    difference(filtered - all, .money(filtered - all, currency)),
                ]
            }
            let filteredCount = sum(filtered, "transaction_count")
            var countChange = NativeReportText.count(filteredCount - txCount)
            if txCount != 0 {
                let share = NativeReportText.percent((filteredCount - txCount) / txCount * 100, digits: 1, isSigned: false)
                countChange = .list([countChange, .list([.verbatim("("), share, .verbatim(")")], separator: "")], separator: " ")
            }
            blocks.append(.heading(.words(.reportSummaryFilterImpact), detail: .words(.reportSummaryFilterImpactDetail)))
            blocks.append(
                .table(
                    NativeReportTable(
                        columns: [
                            B.text(.reportSummaryMetric), B.number(.reportSummaryWithFilters), B.number(.reportSummaryAllData),
                            B.number(.reportSummaryDifference),
                        ],
                        rows: [
                            row(.reportSummaryTotalIncome, sum(filtered, "total_income"), totalIncome),
                            row(.reportSummaryTotalExpenses, abs(sum(filtered, "total_spending")), abs(totalSpending)),
                            row(.reportSummaryNetPosition, sum(filtered, "net_amount"), netAmount),
                            [
                                Cell(.words(.reportSummaryTransactions)), Cell(.count(filteredCount)), Cell(.count(txCount)),
                                difference(filteredCount - txCount, countChange),
                            ],
                        ])))
        }
        return NativeReportChapter(id: id, title: .words(.reportSummaryTitle), subtitle: .words(.reportSummarySubtitle), blocks: blocks)
    }

    /// The change a filter makes, as a pill; a dash for none.
    private static func difference(_ value: Double, _ text: NativeReportText) -> Cell {
        if value == 0 { return Cell(.none, look: .badge) }
        return Cell(value > 0 ? .list([.verbatim("+"), text], separator: "") : text, tone: F.tone(value), look: .badge)
    }

    static func cashflowTrend(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "cashflowTrend"
        guard data["monthly"].isTruthy else {
            return B.missing(
                id, .reportCashflowTitle, .words(.reportCashflowSubtitle), heading: .reportEmptyUnavailable,
                message: .words(.reportEmptyMonthly))
        }
        let months = months(data["monthly"]["months"], in: context)
        if months.isEmpty {
            return B.missing(id, .reportCashflowTitle, .words(.reportCashflowSubtitle), message: .words(.reportEmptyPeriod))
        }
        return NativeReportChapter(
            id: id, title: .words(.reportCashflowTitle),
            subtitle: F.counted(.reportCashflowSubtitleMonth, .reportCashflowSubtitleMonths, Double(months.count)),
            blocks: B.unconvertedNote(data["monthly"]) + [
                .chart(
                    NativeReportChart(
                        kind: .columns, labels: months.map(F.month),
                        series: [
                            .init(label: .words(.reportColumnIncome), ink: .success, values: months.map { $0["total_income"].n }),
                            .init(label: .words(.reportColumnExpenses), ink: .expense, values: months.map { $0["total_spending"].n }),
                        ])),
                .table(NativeReportTable(columns: monthColumns, rows: months.reversed().map { monthRow($0, context.currency) })),
            ])
    }

    private static func byAbsoluteTotal(_ rows: [WireValue]) -> [WireValue] {
        F.sorted(rows) { a, b in abs(b["total"].n) - abs(a["total"].n) }
    }

    static func categoryBreakdown(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "categoryBreakdown"
        let currency = context.currency
        let categories = data["categories"]["categories"].items
        let excluded = data["exclusions"]["categoryIds"].items
        let hasExclusions = !excluded.isEmpty || !data["exclusions"]["recipientIds"].items.isEmpty
        if categories.isEmpty {
            return B.missing(id, .reportCategoriesTitle, .words(.reportCategoriesSubtitleEmpty), message: emptyMessage(data["categories"], .reportCategoriesEmpty))
        }
        let sorted = byAbsoluteTotal(categories)
        let filtered = hasExclusions ? byAbsoluteTotal(data["filteredCategories"]["categories"].items) : nil
        func bars(_ rows: [WireValue]) -> [NativeReportBar] {
            rows.prefix(10).map { B.bar(.verbatim($0["name"].s), abs($0["total"].n), currency) }
        }
        var blocks: [NativeReportBlock] = [.bars(bars(sorted))]
        if let filtered {
            blocks = [
                .comparison([
                    NativeReportComparison(
                        label: F.counted(.reportCategoriesFilteredOne, .reportCategoriesFilteredOther, Double(filtered.count)),
                        bars: bars(filtered)),
                    NativeReportComparison(
                        label: F.counted(.reportCategoriesAllOne, .reportCategoriesAllOther, Double(sorted.count)), bars: bars(sorted)),
                ])
            ]
        }
        let source = filtered ?? sorted
        blocks = B.unconvertedNote(data["categories"]) + blocks + [.newPage]
        if hasExclusions {
            blocks.append(
                remark(
                    F.counted(.reportFilterCategoryShown, .reportFilterCategoriesShown, Double(source.count)),
                    F.counted(.reportFilterCategoryExcluded, .reportFilterCategoriesExcluded, Double(excluded.count))))
        }
        blocks.append(
            .table(
                NativeReportTable(
                    columns: [
                        B.rank, B.text(.reportColumnCategory), B.number(.reportColumnTotalSpent), B.number(.reportColumnTransactions),
                        B.number(.reportColumnAverageTransaction),
                    ],
                    rows: source.prefix(20).enumerated().map { index, row in
                        let total = abs(row["total"].n)
                        let count = row["count"].n
                        return [
                            B.rank(index), Cell(.verbatim(row["name"].s)), B.money(total, currency, .negative), Cell(.count(count)),
                            B.money(count > 0 ? total / count : 0, currency),
                        ]
                    })))
        if source.count > 20 { blocks.append(note(.reportCategoriesTopOf, source.count)) }
        return NativeReportChapter(id: id, title: .words(.reportCategoriesTitle), subtitle: .words(.reportCategoriesSubtitle), blocks: blocks)
    }

    private static func remark(_ shown: NativeReportText, _ excluded: NativeReportText) -> NativeReportBlock {
        .remark(.list([shown, excluded], separator: " "))
    }

    private static func note(_ key: NativeTextKey, _ count: Int) -> NativeReportBlock {
        .paragraph(NativeReportParagraph(text: .words(key, ["count": .count(Double(count))]), tone: .muted))
    }

    static func topRecipients(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "topRecipients"
        let currency = context.currency
        let merchants = data["recipients"]["topMerchants"].items
        let excluded = data["exclusions"]["recipientIds"].items
        let hasExclusions = !excluded.isEmpty || !data["exclusions"]["categoryIds"].items.isEmpty
        let changes = (hasExclusions ? data["filteredRecipients"] : data["recipients"])["monthOverMonth"].items
        if merchants.isEmpty {
            return B.missing(id, .reportPayeesTitle, .words(.reportPayeesSubtitleEmpty), message: emptyMessage(data["recipients"], .reportPayeesEmpty))
        }
        let filtered = hasExclusions ? data["filteredRecipients"]["topMerchants"].items : nil
        func bars(_ rows: [WireValue]) -> [NativeReportBar] {
            rows.prefix(10).map { B.bar(.verbatim($0["name"].s), $0["totalSpend"].n, currency) }
        }
        var blocks: [NativeReportBlock] = [.bars(bars(merchants))]
        if let filtered {
            blocks = [
                .comparison([
                    NativeReportComparison(
                        label: F.counted(.reportPayeesFilteredOne, .reportPayeesFilteredOther, Double(filtered.count)), bars: bars(filtered)),
                    NativeReportComparison(
                        label: F.counted(.reportPayeesAllOne, .reportPayeesAllOther, Double(merchants.count)), bars: bars(merchants)),
                ])
            ]
        }
        let source = filtered ?? merchants
        blocks = B.unconvertedNote(data["recipients"]) + blocks + [.newPage]
        if hasExclusions {
            blocks.append(
                remark(
                    F.counted(.reportFilterPayeeShown, .reportFilterPayeesShown, Double(source.count)),
                    F.counted(.reportFilterPayeeExcluded, .reportFilterPayeesExcluded, Double(excluded.count))))
        }
        blocks.append(
            .table(
                NativeReportTable(
                    columns: [
                        B.rank, B.text(.reportColumnPayee), B.number(.reportColumnTotalSpent), B.number(.reportColumnTransactions),
                        B.number(.reportColumnAverageTransaction), B.text(.reportColumnLastSeen),
                    ],
                    rows: source.prefix(15).enumerated().map { index, row in
                        [
                            B.rank(index), Cell(.verbatim(row["name"].s)), B.money(row["totalSpend"].n, currency, .negative),
                            Cell(.count(row["transactionCount"].n)), B.money(row["avgAmount"].n, currency),
                            Cell(F.date(row["lastSeen"], zone: context.localZone), look: .small),
                        ]
                    })))
        if source.count > 15 { blocks.append(note(.reportPayeesTopOf, source.count)) }
        if !changes.isEmpty {
            blocks.append(.heading(.words(.reportPayeesChange), detail: .words(.reportPayeesChangeDetail)))
            blocks.append(
                .table(
                    NativeReportTable(
                        columns: [
                            B.text(.reportColumnPayee), B.number(.reportPayeesThisMonth), B.number(.reportPayeesLastMonth),
                            B.number(.reportPayeesChangeColumn),
                        ],
                        rows: changes.prefix(8).map { row in
                            let change = row["changePercent"].n
                            return [
                                Cell(.verbatim(row["name"].s)), B.money(row["currentSpend"].n, currency, .negative),
                                B.money(row["previousSpend"].n, currency),
                                Cell(
                                    .list(
                                        [
                                            .verbatim(change > 0 ? "↑" : change < 0 ? "↓" : "—"),
                                            .percent(change, digits: 1, isSigned: true),
                                        ], separator: " "),
                                    tone: change > 10 ? .negative : change < -10 ? .positive : .muted, look: .badge),
                            ]
                        })))
        }
        return NativeReportChapter(id: id, title: .words(.reportPayeesTitle), subtitle: .words(.reportPayeesSubtitle), blocks: blocks)
    }

    static func bankBalances(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "bankBalances"
        let currency = context.currency
        let accounts = data["banks"]["accounts"].items
        let position = data["banks"]["total_net_position"].isNullish ? 0 : data["banks"]["total_net_position"].n
        if accounts.isEmpty {
            return B.missing(id, .reportBalancesTitle, .words(.reportBalancesSubtitle), message: .words(.reportBalancesEmpty))
        }
        let cards = F.sorted(accounts) { a, b in abs(b["balance"].n) - abs(a["balance"].n) }.map { account in
            // Nothing of the account converts: its balance is unknown, not 0.
            let isUnknown = !account["unconverted_currencies"].items.isEmpty && account["balance"].n == 0
            return NativeReportCard(
                label: .verbatim(account["bank_account"].s),
                value: isUnknown
                    ? Cell(.words(.reportPortfolioUnavailable))
                    : B.money(account["balance"].n, currency, F.tone(account["balance"].n)),
                detail: Cell(
                    .words(
                        .reportBalancesAccount,
                        [
                            "count": .count(account["transaction_count"].n),
                            "date": F.date(account["last_transaction"], zone: context.localZone),
                        ])))
        }
        return NativeReportChapter(
            id: id, title: .words(.reportBalancesTitle), subtitle: .words(.reportBalancesSubtitle),
            blocks: B.unconvertedNote(data["banks"]) + [
                .accounts(cards),
                .figures([
                    NativeReportFigure(
                        label: .words(.reportBalancesTotal), value: B.money(position, currency, F.tone(position)),
                        isTotal: true)
                ]),
            ])
    }

    static func rollingAverages(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "rollingAverages"
        let currency = context.currency
        let averages = data["averages"]
        guard averages.isTruthy else {
            return B.missing(id, .reportRollingTitle, .words(.reportRollingSubtitleEmpty), message: .words(.reportRollingEmpty))
        }
        let past = averages["past_6_months"]
        let current = averages["current_month"]
        let comparison = averages["comparison"]
        func or(_ value: WireValue?, _ fallback: Double) -> Double { value.isNullish ? fallback : value.n }
        let pace: Double? = comparison["pace"].isNullish ? nil : comparison["pace"].n
        let variance = or(comparison["variance"], 0)
        let projected = or(comparison["projected_monthly_total"], 0)
        let monthly = or(comparison["avg_monthly_spending"], or(past["avg_monthly_spending"], 0))
        let elapsed = NativeReportText.count(or(current["days_elapsed"], 0))
        let days = NativeReportText.count(or(current["days_in_month"], 30))
        let months = or(past["months_counted"], 0)
        let paceBadge: Cell
        switch pace {
        case let pace? where pace > 1.15: paceBadge = Cell(.words(.reportRollingOver), tone: .negative, look: .badge)
        case let pace? where pace < 0.85: paceBadge = Cell(.words(.reportRollingUnder), tone: .positive, look: .badge)
        // lint:allow switch-default a number
        default: paceBadge = Cell(.words(.reportRollingOnTrack), look: .badge)
        }
        let varianceText = NativeReportText.money(variance, currency)
        return NativeReportChapter(
            id: id, title: .words(.reportRollingTitle), subtitle: .words(.reportRollingSubtitle),
            blocks: B.unconvertedNote(averages) + [
                .cards(
                    [
                        B.card(
                            .reportRollingDaily, .money(or(past["avg_daily_spending"], 0), currency),
                            detail: Cell(F.counted(.reportCountMonth, .reportCountMonths, months))),
                        B.card(.reportRollingMonthly, .money(monthly, currency)),
                        B.card(
                            .reportRollingSoFar, .money(or(current["total_spending"], 0), currency),
                            detail: Cell(.words(.reportRollingOfDays, ["elapsed": elapsed, "total": days]))),
                        B.card(
                            .reportRollingProjected, .money(projected, currency),
                            projected > monthly ? .negative : projected < monthly ? .positive : .plain, detail: paceBadge),
                    ], columns: 4),
                .figures([
                    NativeReportFigure(
                        label: .words(.reportRollingVariance),
                        value: Cell(
                            variance > 0
                                ? .words(.reportRollingVarianceOver, ["amount": varianceText])
                                : variance < 0 ? .words(.reportRollingVarianceUnder, ["amount": varianceText]) : varianceText,
                            tone: F.tone(-variance))),
                    NativeReportFigure(
                        label: .words(.reportRollingPace),
                        value: Cell(pace.map { .percent($0 * 100, digits: 0, isSigned: false) } ?? .none)),
                    NativeReportFigure(
                        label: .words(.reportRollingElapsed), value: Cell(.list([elapsed, days], separator: " / "))),
                    NativeReportFigure(label: .words(.reportRollingSample), value: Cell(.count(months))),
                ]),
            ])
    }

    static func plannedOutlook(_ data: WireValue?, _ context: ReportContext) -> NativeReportChapter {
        let id = "plannedOutlook"
        let currency = context.currency
        let planned = data["planned"]
        guard planned.isTruthy else {
            return B.missing(id, .reportPlannedTitle, .words(.reportPlannedSubtitleEmpty), message: .words(.reportPlannedUnavailable))
        }
        let summary = planned["summary"]
        let net = summary["net_amount"].n
        var blocks: [NativeReportBlock] = [
            .cards(
                [
                    B.card(.reportPlannedIncome, .money(summary["total_income"].n, currency), .positive),
                    B.card(.reportPlannedExpenses, .money(abs(summary["total_expenses"].n), currency), .negative),
                    B.card(
                        .reportColumnNet, .money(net, currency), F.tone(net),
                        detail: Cell(.words(.reportPlannedCount, ["count": .count(summary["transaction_count"].n)]))),
                ], columns: 3)
        ]
        // Payments left out for a missing exchange rate (Astra report 9 #27).
        let unconverted = planned["unconverted_count"].isNullish ? 0 : planned["unconverted_count"].n
        if unconverted > 0 {
            blocks.append(
                .paragraph(
                    NativeReportParagraph(
                        lead: .words(.reportWarningIncomplete),
                        text: F.counted(
                            .reportPlannedMissingRateOne, .reportPlannedMissingRateOther, unconverted,
                            ["currencies": F.currencies(planned["unconverted_currencies"].items)]),
                        tone: .warning)))
        }
        let days = planned["daily_data"].items.prefix(31)
        if days.isEmpty {
            if unconverted <= 0 { blocks.append(.missing(heading: nil, message: .words(.reportPlannedEmpty))) }
        } else {
            blocks.append(
                .days(
                    days.map { day in
                        NativeReportDayGroup(
                            day: F.date(day["date"], zone: context.localZone),
                            entries: day["transactions"].items.map { plannedEntry($0, currency) })
                    }))
        }
        let hasPeriod = planned["period_start"].isTruthy && planned["period_end"].isTruthy
        return NativeReportChapter(
            id: id, title: .words(.reportPlannedTitle),
            subtitle: hasPeriod
                ? .list(
                    [F.date(planned["period_start"], zone: context.localZone), F.date(planned["period_end"], zone: context.localZone)],
                    separator: " – ")
                : .words(.reportPlannedNextMonth),
            blocks: blocks)
    }

    private static func plannedEntry(_ transaction: WireValue, _ code: String) -> NativeReportDayGroup.Entry {
        var category = transaction["category_name"].isTruthy ? transaction["category_name"].s : ""
        if let colon = category.range(of: ":") { category.replaceSubrange(colon, with: " › ") }
        let amount = transaction["amount"].n
        return NativeReportDayGroup.Entry(
            name: transaction["recipient_name"].isNullish ? .words(.reportPlannedUnknown) : .verbatim(transaction["recipient_name"].s),
            isRecurring: transaction["is_recurring"].isTruthy, category: category,
            amount: B.money(amount, code, F.tone(amount)))
    }
}

public import Foundation

public enum CustomChartKind: String, CaseIterable, Sendable {
    case line, bar, stackedBar, groupedBar, rankedBar, area, stackedArea
    public var chartType: OpenAPI.SavedChart.ChartType {
        self == .line ? .line : self == .area || self == .stackedArea ? .area : .bar
    }
    public var variant: OpenAPI.SavedChart.ChartVariant {
        self == .stackedBar || self == .stackedArea
            ? .stacked : self == .rankedBar ? .ranked : self == .groupedBar ? .grouped : .default
    }
    public var labelKey: String {
        switch self {
        case .line: return "customChart.line"
        case .bar: return "customChart.bar"
        case .stackedBar: return "customChart.barStacked"
        case .groupedBar: return "customChart.barGrouped"
        case .rankedBar: return "customChart.barRanked"
        case .area: return "customChart.area"
        case .stackedArea: return "customChart.areaStacked"
        }
    }
}

public struct CustomChartDraft: Equatable, Sendable, Encodable {
    public var name = ""
    public var kind: CustomChartKind = .line
    public var timeBucket: OpenAPI.SavedChart.TimeBucket = .monthly
    public var categoryIds: [CategoryID] = []
    public var recipientIds: [RecipientID] = []
    public var tagIds: [TagID] = []
    public var allCategories = false
    public var allRecipients = false
    public var allTags = false
    public var dateRangeStart: String?
    public var dateRangeEnd: String?
    public init() {}
    public init(chart: OpenAPI.SavedChart) {
        name = chart.name
        timeBucket = chart.timeBucket
        kind =
            CustomChartKind.allCases.first { $0.chartType == chart.chartType && $0.variant == chart.chartVariant }
            ?? .line
        categoryIds = chart.categoryIds.map { CategoryID(rawValue: $0) }
        recipientIds = chart.recipientIds
        tagIds = chart.tagIds
        allCategories = chart.allCategories
        allRecipients = chart.allRecipients
        allTags = chart.allTags
        dateRangeStart = chart.dateRangeStart?.description
        dateRangeEnd = chart.dateRangeEnd?.description
    }
    /// The name prefix of automatic charts, which the saved-chart list hides.
    public static let reservedNamePrefix = "autochart:"
    /// A new name the list would hide right after saving (Astra report 11 #18).
    public var nameIsReserved: Bool {
        name.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix(Self.reservedNamePrefix)
    }
    public var canSave: Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty && trimmed.count <= 500 && !nameIsReserved
            && (allCategories || allRecipients || allTags
                || !categoryIds.isEmpty || !recipientIds.isEmpty || !tagIds.isEmpty)
    }
    public var capsLongTail: Bool { allCategories || allRecipients || allTags }
    public func includesPeriod(_ period: String) -> Bool {
        let length = period.count == 4 ? 4 : 7
        return (dateRangeStart.map { period >= String($0.prefix(length)) } ?? true)
            && (dateRangeEnd.map { period <= String($0.prefix(length)) } ?? true)
    }
    enum CodingKeys: String, CodingKey {
        case name, chartType, chartVariant, timeBucket, categoryIds, recipientIds, tagIds
        case allCategories, allRecipients, allTags, dateRangeStart, dateRangeEnd
    }
    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name.trimmingCharacters(in: .whitespacesAndNewlines), forKey: .name)
        try container.encode(kind.chartType, forKey: .chartType)
        try container.encode(kind.variant, forKey: .chartVariant)
        try container.encode(timeBucket, forKey: .timeBucket)
        try container.encode(categoryIds, forKey: .categoryIds)
        try container.encode(recipientIds, forKey: .recipientIds)
        try container.encode(tagIds, forKey: .tagIds)
        try container.encode(allCategories, forKey: .allCategories)
        try container.encode(allRecipients, forKey: .allRecipients)
        try container.encode(allTags, forKey: .allTags)
        if let dateRangeStart {
            try container.encode(dateRangeStart, forKey: .dateRangeStart)
        } else {
            try container.encodeNil(forKey: .dateRangeStart)
        }
        if let dateRangeEnd {
            try container.encode(dateRangeEnd, forKey: .dateRangeEnd)
        } else {
            try container.encodeNil(forKey: .dateRangeEnd)
        }
    }
}

public struct CustomRecipientPivot: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public let recipientId: RecipientID
        public let name: String
        public let total: Decimal

        public init(recipientId: RecipientID, name: String, total: Decimal) {
            self.recipientId = recipientId
            self.name = name
            self.total = total
        }
    }
    /// The conversion contract of a period pivot (recipient and tag pivots alike).
    public struct Conversion: Codable, Equatable, Sendable {
        public let usedHistoricalFallback: Bool
        public let affectedCurrencies: [CurrencyCode]?
        /// Transactions left out because no stored rate converts them (ADR-216).
        public let unconvertedCount: Int?
        public let unconvertedCurrencies: [CurrencyCode]?

        public init(
            usedHistoricalFallback: Bool, affectedCurrencies: [CurrencyCode]? = nil,
            unconvertedCount: Int? = nil, unconvertedCurrencies: [CurrencyCode]? = nil
        ) {
            self.usedHistoricalFallback = usedHistoricalFallback
            self.affectedCurrencies = affectedCurrencies
            self.unconvertedCount = unconvertedCount
            self.unconvertedCurrencies = unconvertedCurrencies
        }
    }
    public let recipientPivot: [String: [Item]]
    public let conversion: Conversion?

    public init(recipientPivot: [String: [Item]], conversion: Conversion? = nil) {
        self.recipientPivot = recipientPivot
        self.conversion = conversion
    }
}

public struct CustomTagPivot: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable {
        public let tagId: TagID
        public let slug: String
        public let total: Decimal

        public init(tagId: TagID, slug: String, total: Decimal) {
            self.tagId = tagId
            self.slug = slug
            self.total = total
        }
    }
    public let tagPivot: [String: [Item]]
    public let conversion: CustomRecipientPivot.Conversion?

    public init(tagPivot: [String: [Item]], conversion: CustomRecipientPivot.Conversion? = nil) {
        self.tagPivot = tagPivot
        self.conversion = conversion
    }
}

public struct CustomChartEntity: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let values: [String: Decimal]
    /// The sum of `values`, kept for the ranking.
    public let total: Decimal
    public init(id: String, name: String, values: [String: Decimal]) {
        self.id = id
        self.name = name
        self.values = values
        total = values.values.reduce(0, +)
    }
}

public struct CustomChartDataset: Equatable, Sendable {
    public let periods: [String]
    public let entities: [CustomChartEntity]
    public let usesHistoricalFallback: Bool
    /// Currencies whose totals used today's rate because the historical one was unavailable.
    public let fallbackCurrencies: [CurrencyCode]
    /// Transactions of the recipient and tag pivots left out for want of a stored rate; the
    /// category series come from the Statistics snapshot (ADR-216).
    public let unconvertedCount: Int
    public init(
        configuration: CustomChartDraft, statistics: StatisticsSnapshot,
        recipients: CustomRecipientPivot?, tags: CustomTagPivot?, otherLabel: String
    ) {
        var entities: [CustomChartEntity] = []
        let categories = statistics.categories(metric: .net)
        let categoryIds = Set(configuration.categoryIds)
        for row in categories
        where row.id != "null"
            && (configuration.allCategories || row.categoryIds.contains(where: categoryIds.contains))
        {
            var values: [String: Decimal] = [:]
            // The range is checked on the snapshot's month before a yearly bucket folds it, so
            // a June-only chart counts June, as the recipient and tag series do (Astra report 11 #15).
            for (period, amount) in row.values where configuration.includesPeriod(period) {
                let key = configuration.timeBucket == .yearly ? String(period.prefix(4)) : period
                values[key, default: 0] += amount
            }
            entities.append(
                CustomChartEntity(id: "cat:\(row.id)", name: row.name, values: values.mapValues { abs($0) }))
        }
        // The service answers only the chosen payees, under the primary's id when one was merged:
        // the chart's own ids no longer name that row (A10-6).
        var recipientRows: [RecipientID: (name: String, values: [String: Decimal])] = [:]
        for (period, items) in recipients?.recipientPivot ?? [:] where configuration.includesPeriod(period) {
            for item in items {
                recipientRows[item.recipientId, default: ("", [:])].name = item.name
                recipientRows[item.recipientId, default: ("", [:])].values[period, default: 0] += abs(item.total)
            }
        }
        entities += recipientRows.map { id, row in
            CustomChartEntity(id: "rec:\(id.rawValue)", name: row.name, values: row.values)
        }.sorted { $0.id < $1.id }
        let tagIds = Set(configuration.tagIds)
        var tagRows: [TagID: (slug: String, values: [String: Decimal])] = [:]
        for (period, items) in tags?.tagPivot ?? [:] where configuration.includesPeriod(period) {
            for item in items where configuration.allTags || tagIds.contains(item.tagId) {
                tagRows[item.tagId, default: ("", [:])].slug = item.slug
                tagRows[item.tagId, default: ("", [:])].values[period, default: 0] += abs(item.total)
            }
        }
        entities += tagRows.map { id, row in
            CustomChartEntity(id: "tag:\(id.rawValue)", name: "#" + row.slug, values: row.values)
        }.sorted { $0.id < $1.id }
        periods = Array(Set(entities.flatMap { $0.values.keys })).sorted()
        if configuration.kind == .rankedBar || configuration.capsLongTail {
            entities.sort { $0.total == $1.total ? $0.id < $1.id : $0.total > $1.total }
        }
        if configuration.capsLongTail && entities.count > 8 {
            var values: [String: Decimal] = [:]
            for entity in entities.dropFirst(8) {
                for (period, amount) in entity.values { values[period, default: 0] += amount }
            }
            entities = Array(entities.prefix(8)) + [CustomChartEntity(id: "other", name: otherLabel, values: values)]
        }
        self.entities = entities
        let conversions = [recipients?.conversion, tags?.conversion].compactMap { $0 }
        usesHistoricalFallback = conversions.contains { $0.usedHistoricalFallback }
        fallbackCurrencies = Array(Set(conversions.flatMap { $0.affectedCurrencies ?? [] })).sorted()
        unconvertedCount = conversions.reduce(0) { $0 + ($1.unconvertedCount ?? 0) }
    }
    public var series: [InsightChartSeries] {
        entities.map { entity in
            InsightChartSeries(
                id: entity.id, label: entity.name,
                points: periods.map { InsightChartPoint(key: $0, value: entity.values[$0] ?? 0) })
        }
    }
}

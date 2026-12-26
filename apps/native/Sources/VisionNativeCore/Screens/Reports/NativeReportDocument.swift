import Foundation

/// A report as what it says: a cover and chapters of cards, tables and charts. Nothing here
/// knows a language, a page or a printer; `NativeReportLayout` puts it on paper.
public struct NativeReportDocument: Codable, Equatable, Sendable {
    /// `vision-<type>-YYYY-MM-DD.pdf`, dated in the application time zone.
    public let filename: String
    public let palette: NativeReportPalette
    public let cover: NativeReportCover
    public let chapters: [NativeReportChapter]

    public init(filename: String, palette: NativeReportPalette, cover: NativeReportCover, chapters: [NativeReportChapter]) {
        self.filename = filename
        self.palette = palette
        self.cover = cover
        self.chapters = chapters
    }
}

public struct NativeReportCover: Codable, Equatable, Sendable {
    public struct Fact: Codable, Equatable, Sendable {
        public let label: NativeReportText
        public let value: NativeReportText

        public init(label: NativeReportText, value: NativeReportText) {
            self.label = label
            self.value = value
        }
    }

    public let title: NativeReportText
    public let subtitle: NativeReportText
    public let facts: [Fact]
    /// The year beside "Confidential" at the foot of the cover.
    public let year: Int

    public init(title: NativeReportText, subtitle: NativeReportText, facts: [Fact], year: Int) {
        self.title = title
        self.subtitle = subtitle
        self.facts = facts
        self.year = year
    }
}

/// One section of the report. It starts on a page of its own.
public struct NativeReportChapter: Codable, Equatable, Sendable {
    /// The section id of the export dialog; nil for the page that says no section was chosen.
    public let id: String?
    public let title: NativeReportText
    public let subtitle: NativeReportText
    public let blocks: [NativeReportBlock]

    public init(id: String?, title: NativeReportText, subtitle: NativeReportText, blocks: [NativeReportBlock]) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.blocks = blocks
    }
}

/// What a figure says about itself: a gain, a loss or neither.
public enum NativeReportTone: String, Codable, Sendable {
    case plain, positive, negative, muted, warning
}

public indirect enum NativeReportBlock: Codable, Equatable, Sendable {
    /// Why a section has nothing to show.
    case missing(heading: NativeReportText?, message: NativeReportText)
    case paragraph(NativeReportParagraph)
    /// A remark in a box above the table it is about.
    case remark(NativeReportText)
    case heading(NativeReportText, detail: NativeReportText?)
    case caption(NativeReportText)
    case cards([NativeReportCard], columns: Int)
    /// Cards named by the user's own accounts.
    case accounts([NativeReportCard])
    case table(NativeReportTable)
    case bars([NativeReportBar])
    /// Two bar charts under each other, each under its own label.
    case comparison([NativeReportComparison])
    case chart(NativeReportChart)
    case figures([NativeReportFigure])
    case days([NativeReportDayGroup])
    case sideBySide([[NativeReportBlock]])
    case newPage
}

public struct NativeReportParagraph: Codable, Equatable, Sendable {
    /// Bold words the paragraph opens with.
    public let lead: NativeReportText?
    public let text: NativeReportText
    public let tone: NativeReportTone

    public init(lead: NativeReportText? = nil, text: NativeReportText, tone: NativeReportTone = .plain) {
        self.lead = lead
        self.text = text
        self.tone = tone
    }
}

/// A text with its tone, as a pill when it is a badge.
public struct NativeReportCell: Codable, Equatable, Sendable {
    public enum Look: String, Codable, Sendable { case regular, strong, small, badge }

    public let text: NativeReportText
    public let tone: NativeReportTone
    public let look: Look

    public init(_ text: NativeReportText, tone: NativeReportTone = .plain, look: Look = .regular) {
        self.text = text
        self.tone = tone
        self.look = look
    }
}

public struct NativeReportCard: Codable, Equatable, Sendable {
    public let label: NativeReportText
    public let value: NativeReportCell
    public let detail: NativeReportCell?

    public init(label: NativeReportText, value: NativeReportCell, detail: NativeReportCell? = nil) {
        self.label = label
        self.value = value
        self.detail = detail
    }
}

public struct NativeReportTable: Codable, Equatable, Sendable {
    public struct Column: Codable, Equatable, Sendable {
        public let title: NativeReportText
        /// Numbers stand to the right.
        public let isNumber: Bool

        public init(_ title: NativeReportText, isNumber: Bool = false) {
            self.title = title
            self.isNumber = isNumber
        }
    }

    public let columns: [Column]
    /// False for a table of label and value, which needs no headings.
    public let showsHead: Bool
    public let rows: [[NativeReportCell]]
    /// The line under the rows. A label may run on over the empty cells after it.
    public let total: [NativeReportCell]?

    public init(
        columns: [Column], showsHead: Bool = true, rows: [[NativeReportCell]], total: [NativeReportCell]? = nil
    ) {
        self.columns = columns
        self.showsHead = showsHead
        self.rows = rows
        self.total = total
    }
}

public struct NativeReportBar: Codable, Equatable, Sendable {
    public let label: NativeReportText
    public let value: Double
    public let amount: NativeReportText

    public init(label: NativeReportText, value: Double, amount: NativeReportText) {
        self.label = label
        self.value = value
        self.amount = amount
    }
}

public struct NativeReportComparison: Codable, Equatable, Sendable {
    public let label: NativeReportText
    public let bars: [NativeReportBar]

    public init(label: NativeReportText, bars: [NativeReportBar]) {
        self.label = label
        self.bars = bars
    }
}

/// Columns side by side per group, or a line per series.
public struct NativeReportChart: Codable, Equatable, Sendable {
    public enum Kind: String, Codable, Sendable { case columns, lines }

    public struct Series: Codable, Equatable, Sendable {
        public let label: NativeReportText
        public let ink: NativeReportInk
        /// One value per label of the chart.
        public let values: [Double]

        public init(label: NativeReportText, ink: NativeReportInk, values: [Double]) {
            self.label = label
            self.ink = ink
            self.values = values
        }
    }

    public let kind: Kind
    public let labels: [NativeReportText]
    public let series: [Series]

    public init(kind: Kind, labels: [NativeReportText], series: [Series]) {
        self.kind = kind
        self.labels = labels
        self.series = series
    }
}

/// A label and its value on one line.
public struct NativeReportFigure: Codable, Equatable, Sendable {
    public let label: NativeReportText
    public let value: NativeReportCell
    /// The sum of the section, larger and under a rule.
    public let isTotal: Bool

    public init(label: NativeReportText, value: NativeReportCell, isTotal: Bool = false) {
        self.label = label
        self.value = value
        self.isTotal = isTotal
    }
}

/// What is planned on one day.
public struct NativeReportDayGroup: Codable, Equatable, Sendable {
    public struct Entry: Codable, Equatable, Sendable {
        public let name: NativeReportText
        public let isRecurring: Bool
        public let category: String
        public let amount: NativeReportCell

        public init(name: NativeReportText, isRecurring: Bool, category: String, amount: NativeReportCell) {
            self.name = name
            self.isRecurring = isRecurring
            self.category = category
            self.amount = amount
        }
    }

    public let day: NativeReportText
    public let entries: [Entry]

    public init(day: NativeReportText, entries: [Entry]) {
        self.day = day
        self.entries = entries
    }
}

/// The colours of the theme a report is drawn with.
public enum NativeReportInk: String, Codable, CodingKeyRepresentable, Sendable, CaseIterable {
    case primary, accent, success, expense, warning, surface, text, muted, border
    case chart1, chart2, chart3, chart4, chart5, chart6, chart7, chart8

    /// The eight chart colours, in turn.
    static func chart(_ index: Int) -> NativeReportInk {
        let inks: [NativeReportInk] = [.chart1, .chart2, .chart3, .chart4, .chart5, .chart6, .chart7, .chart8]
        return inks[index % inks.count]
    }
}

/// The theme's colours over the defaults of its mode.
public struct NativeReportPalette: Codable, Equatable, Sendable {
    public let isDark: Bool
    private let colors: [NativeReportInk: HSLColor]

    /// A colour that is not an HSL triple ("158 62% 32%") keeps its default.
    public init(isDark: Bool, theme: [NativeReportInk: String] = [:]) {
        self.isDark = isDark
        let defaults = (isDark ? Self.dark : Self.light).mapValues { HSLColor(hue: $0.0, saturation: $0.1, lightness: $0.2) }
        colors = defaults.merging(theme.compactMapValues(HSLColor.parse)) { _, own in own }
    }

    public func color(_ ink: NativeReportInk) -> HSLColor {
        colors[ink] ?? HSLColor(hue: 0, saturation: 0, lightness: 50)
    }

    private static let dark: [NativeReportInk: (Double, Double, Double)] = [
        .primary: (160, 74, 52), .accent: (42, 72, 66), .success: (152, 62, 54), .expense: (358, 92, 68),
        .warning: (38, 92, 50), .surface: (200, 20, 7), .text: (42, 25, 96), .muted: (42, 12, 68), .border: (200, 14, 20),
        .chart1: (158, 64, 58), .chart2: (42, 78, 68), .chart3: (204, 78, 62), .chart4: (268, 68, 72),
        .chart5: (14, 82, 64), .chart6: (182, 58, 54), .chart7: (340, 68, 66), .chart8: (48, 82, 60),
    ]
    private static let light: [NativeReportInk: (Double, Double, Double)] = [
        .primary: (164, 78, 26), .accent: (38, 58, 52), .success: (152, 58, 38), .expense: (358, 74, 44),
        .warning: (32, 95, 30), .surface: (40, 36, 96), .text: (200, 20, 9), .muted: (200, 12, 34), .border: (40, 18, 85),
        .chart1: (158, 62, 38), .chart2: (38, 62, 54), .chart3: (204, 68, 48), .chart4: (268, 52, 58),
        .chart5: (14, 76, 54), .chart6: (182, 48, 40), .chart7: (340, 58, 54), .chart8: (48, 72, 48),
    ]
}

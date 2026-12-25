public import Observation

/// The highlighted point and the compared range of each chart on a page, by the chart's key. Every
/// chart is observed on its own: the pointer over one chart re-renders what shows that chart's
/// point, not the page.
@MainActor
public final class ChartPoints: Sendable {
    @MainActor
    @Observable
    public final class Chart: Sendable {
        /// The highlighted point, and while a range is compared its moving end.
        public var selection: String?
        /// The compared range's anchor.
        public var rangeStart: String?

        fileprivate init() {}
    }

    private var charts: [String: Chart] = [:]

    public init() {}

    public subscript(_ key: String) -> Chart {
        if let chart = charts[key] { return chart }
        let chart = Chart()
        charts[key] = chart
        return chart
    }

    /// The highlighted points of all charts, for a print.
    var selections: [String: String] {
        get { charts.compactMapValues { $0.selection } }
        set {
            for key in Set(charts.keys).union(newValue.keys) where self[key].selection != newValue[key] {
                self[key].selection = newValue[key]
            }
        }
    }

    /// The anchors of all compared ranges, for a print.
    var rangeStarts: [String: String] {
        get { charts.compactMapValues { $0.rangeStart } }
        set {
            for key in Set(charts.keys).union(newValue.keys) where self[key].rangeStart != newValue[key] {
                self[key].rangeStart = newValue[key]
            }
        }
    }
}

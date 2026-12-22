import AppKit
import VisionNativeCore

/// The rules shared by the lists that draw only their visible rows once they are long. A short list
/// keeps its plain stack: it costs little, and every row takes part in its layout.
nonisolated enum LongList {
    /// The longest list drawn whole.
    static let threshold = 60

    static func isLong(_ count: Int) -> Bool { count > threshold }

    /// The few of `texts` that can be the widest, for a hidden copy that gives a lazy list the width
    /// all its rows need. The system font ranks them; the real font then measures the ones kept.
    static func widest(_ texts: some Sequence<String>, keep: Int = 6) -> [String] {
        let font = NSFont.systemFont(ofSize: 12)
        var kept: [(text: String, width: CGFloat)] = []
        for text in Set(texts) {
            let width = (text as NSString).size(withAttributes: [.font: font]).width
            if kept.count == keep, let narrowest = kept.last, width <= narrowest.width { continue }
            kept.insert((text, width), at: kept.firstIndex { $0.width < width } ?? kept.count)
            if kept.count > keep { kept.removeLast() }
        }
        return kept.map(\.text)
    }

    /// The few of `rows` that together hold the widest texts of every column.
    static func widest<Row>(_ rows: [Row], columns: [(Row) -> String]) -> [Row] {
        var picked: Set<Int> = []
        for column in columns {
            let texts = rows.map(column)
            for text in widest(texts) {
                if let index = texts.firstIndex(of: text) { picked.insert(index) }
            }
        }
        return picked.sorted().map { rows[$0] }
    }
}

/// Which messages of a chat are drawn lazily: the ones that were already far above the end when the
/// conversation opened. The last ones stay in a plain stack, so the end of the transcript has its
/// exact height and following a reply never works from an estimate.
///
/// The split is made once per conversation. A message that moved from one stack to the other would
/// lose its state, such as an opened tool result.
struct AIChatHistoryWindow {
    /// The messages at the end that are always drawn.
    static let recent = 40

    private var first: AiMessageID?
    private var older = 0

    /// How many of the leading messages are drawn lazily.
    mutating func olderCount(first: AiMessageID?, count: Int) -> Int {
        if first != self.first {
            self.first = first
            older = LongList.isLong(count) ? count - Self.recent : 0
        }
        return min(older, count)
    }
}

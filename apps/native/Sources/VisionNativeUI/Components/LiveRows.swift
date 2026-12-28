import AppKit
import SwiftUI

/// The rows of a list that the pointer can use.
///
/// A row's buttons, menus, tooltips, gestures and drags are most of its cost, and a list that scrolls
/// builds a row for every line it moves. So a row is drawn without them, and gets them when the
/// pointer comes over it: one row at a time has them. Rows that pass under a resting pointer while
/// the list scrolls stay as they are until the scroll slows down.
///
/// A row keeps its controls until another one gets them. A menu opened from it, or a drag that
/// started on it, takes the pointer away while it still needs them.
@MainActor final class LiveRows<ID: Hashable & Sendable> {
    private weak var live: LiveRow?
    private weak var hovered: LiveRow?
    /// The row under the pointer, with its controls or without.
    private(set) var hoveredId: ID?
    private var waiting: Task<Void, Never>?

    func pointer(
        isInside: Bool, on row: LiveRow, id: ID, isScrolling: Bool = NSApp.currentEvent?.type == .scrollWheel
    ) {
        if row.inside != isInside { row.inside = isInside }
        guard isInside else {
            if hovered === row {
                hovered = nil
                hoveredId = nil
                waiting?.cancel()
            }
            return
        }
        hovered = row
        hoveredId = id
        waiting?.cancel()
        guard live !== row else { return }
        guard isScrolling else { return wake(row) }
        waiting = Task { [weak self, weak row] in
            // Longer than a row takes to pass under the pointer in all but a slow scroll.
            do { try await Task.sleep(for: .milliseconds(60)) } catch { return }
            guard let self, let row, hovered === row else { return }
            wake(row)
        }
    }

    private func wake(_ row: LiveRow) {
        live?.isLive = false
        live = row
        row.isLive = true
    }
}

/// One row's part of it. Only the views that show the hover or a control read it, so the pointer
/// redraws those and not the row's cells.
@Observable @MainActor final class LiveRow {
    /// The pointer is over the row.
    fileprivate(set) var inside = false
    /// The row has its controls.
    fileprivate(set) var isLive = false
}

extension EnvironmentValues {
    /// Whether a table's row has its controls now (`LiveRows`). A cell shows a picture of a costly
    /// control until then. True outside a table.
    @Entry var rowIsLive = true
}

/// A control while its row is live, and until then the picture of it.
struct WhileLive<Control: View, Picture: View>: View {
    let row: LiveRow
    /// The row needs its controls also without the pointer: it is chosen or has the keyboard.
    var always = false
    @ViewBuilder let control: () -> Control
    @ViewBuilder let picture: () -> Picture

    var body: some View {
        if always || row.isLive { control() } else { picture() }
    }
}

/// The same for a cell of a `LocalDataTable`, which does not know its row.
struct WhileRowIsLive<Control: View, Picture: View>: View {
    @Environment(\.rowIsLive) private var isLive
    @ViewBuilder let control: () -> Control
    @ViewBuilder let picture: () -> Picture

    var body: some View {
        if isLive { control() } else { picture() }
    }
}

extension View {
    /// `hover:bg-foreground/[0.03]` behind a row, and the pointer that makes the row live. The fill
    /// alone reads the hover, so the pointer entering or leaving a row redraws one rectangle.
    func liveRow<ID>(_ row: LiveRow, id: ID, in rows: LiveRows<ID>) -> some View {
        background(RowHoverFill(row: row))
            .onHover { rows.pointer(isInside: $0, on: row, id: id) }
    }

    /// Takes the clicks on rows that have no controls yet: those clicked while the list still moves.
    func clicksWaitingRows<ID>(_ rows: LiveRows<ID>, click: @escaping (ID) -> Void) -> some View {
        contentShape(Rectangle())
            .onTapGesture { if let id = rows.hoveredId { click(id) } }
    }
}

private struct RowHoverFill: View {
    let row: LiveRow
    @Environment(\.visionTheme) private var theme

    var body: some View {
        theme.foreground.opacity(row.inside ? 0.03 : 0)
    }
}

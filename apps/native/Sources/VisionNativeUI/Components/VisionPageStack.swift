import SwiftUI

/// The cards of a dashboard, all built shortly after the page opens.
///
/// A `LazyVStack` builds a card in the frame that scrolls it into sight. A card with a chart takes
/// longer than a frame, so the scroll stopped there. This stack shows the cards that fill the
/// window at once, as the lazy one did, and adds the others one at a time while the page rests: then
/// a scroll only moves what is already drawn. For rows without end, use a `LazyVStack`.
struct VisionPageStack<Content: View>: View {
    private let spacing: CGFloat
    private let first: Int
    private let content: Content
    @State private var built: Int
    /// The window shows room under the last card.
    @State private var isShort = false

    /// - Parameter first: how many cards the first frame shows.
    init(spacing: CGFloat, first: Int = 3, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.first = first
        self.content = content()
        _built = State(initialValue: first)
    }

    private struct Step: Equatable {
        let built: Int
        let count: Int
        let isShort: Bool
    }

    var body: some View {
        Group(subviews: content) { parts in
            VStack(alignment: .leading, spacing: spacing) {
                ForEach(parts.prefix(built)) { $0 }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: Bool.self) { proxy in
                guard let window = proxy.bounds(of: .scrollView) else { return false }
                return window.maxY > proxy.size.height + 1
            } action: { short in
                isShort = short
            }
            .task(id: Step(built: built, count: parts.count, isShort: isShort)) { await buildNext(of: parts.count) }
        }
    }

    private func buildNext(of count: Int) async {
        // New content (another period after a loading state) starts with the first cards again.
        if built > max(count, first) { built = max(count, first) }
        guard built < count else { return }
        if !isShort {
            // The page's entrance runs first; a card built during it would show as a stutter.
            let wait = built == first ? VisionPageStackTiming.entrance : VisionPageStackTiming.pause
            do { try await Task.sleep(for: wait) } catch { return }
        }
        built += 1
    }
}

private enum VisionPageStackTiming {
    static let entrance: Duration = .milliseconds(600)
    /// A few frames for the pointer and the scroll between two cards.
    static let pause: Duration = .milliseconds(60)
}

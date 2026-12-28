import AppKit
import SwiftUI
import Synchronization
import Testing

@testable import VisionNativeUI

@MainActor
struct VisionBlockLayoutTests {
    /// Counts across the layouts, which are asked outside the main actor's isolation.
    private nonisolated final class Asked: Sendable {
        let guides = Mutex(0)
        let sizes = Mutex(0)
    }

    /// Stands for a card's content and counts what the layouts around it ask.
    private nonisolated struct Leaf: Layout {
        let asked: Asked

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            asked.sizes.withLock { $0 += 1 }
            return CGSize(width: proposal.width ?? 100, height: 40)
        }

        func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {}

        func explicitAlignment(
            of guide: HorizontalAlignment, in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews,
            cache: inout ()
        ) -> CGFloat? {
            asked.guides.withLock { $0 += 1 }
            return nil
        }
    }

    private func layOut(_ view: some View) -> CGSize {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    /// Every level of a page asked its cards for the guides of what they hold, and Portfolio stood
    /// still for one to two seconds.
    @Test func aPageDoesNotAskItsCardsForAlignmentGuides() {
        let asked = Asked()
        _ = layOut(
            VStack(alignment: .leading) {
                VisionPageStack(spacing: 10) {
                    VisionResponsiveColumns(weights: [1, 1]) {
                        ForEach(0..<2, id: \.self) { _ in
                            VStack(alignment: .leading) { Leaf(asked: asked) { Color.clear } }
                        }
                    }
                    VisionGridLayout(columns: 2, spacing: 10) {
                        ForEach(0..<2, id: \.self) { _ in Leaf(asked: asked) { Color.clear } }
                    }
                }
            }
            .frame(width: 1200, alignment: .leading))
        #expect(asked.sizes.withLock { $0 } > 0)
        #expect(asked.guides.withLock { $0 } == 0)
    }

    /// A card whose turn has not come.
    private struct Waiting: View {
        let hasCome: Bool

        var body: some View {
            if hasCome { Color.gray.frame(height: 500) }
        }
    }

    @Test func thePageColumnSpacesItsCardsAndSkipsMissingOnes() {
        let size = layOut(
            VisionPageColumn(spacing: 10) {
                Color.gray.frame(height: 30)
                Waiting(hasCome: false)
                Color.gray.frame(width: 50, height: 60)
            }
            .frame(width: 300))
        #expect(size == CGSize(width: 300, height: 100))
    }
}

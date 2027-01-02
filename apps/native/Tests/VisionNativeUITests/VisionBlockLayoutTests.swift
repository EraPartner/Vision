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
        let widths = Mutex<Set<CGFloat?>>([])
    }

    /// Stands for a card's content and counts what the layouts around it ask.
    private nonisolated struct Leaf: Layout {
        let asked: Asked

        func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
            asked.sizes.withLock { $0 += 1 }
            asked.widths.withLock { _ = $0.insert(proposal.width) }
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

    /// The insets around a page ask for its smallest size too, and each answer laid out the whole page once more.
    @Test func aPageIsAskedOnlyForTheRoomItGets() {
        let asked = Asked()
        _ = layOut(
            PageRoom { Leaf(asked: asked) { Color.clear } }
                .safeAreaPadding(.leading, 200)
                .safeAreaPadding(.top, 50))
        #expect(asked.widths.withLock { $0 } == [1000])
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

    /// A native view, which keeps what the user typed for as long as it is not built again.
    private struct Part: NSViewRepresentable {
        final class Native: NSView {}

        func makeNSView(context: Context) -> Native { Native() }
        func updateNSView(_ view: Native, context: Context) {}
    }

    /// The native parts in a window of each width, one after the other, as when the user resizes it.
    private func parts(
        of view: some View, widths: [CGFloat]
    ) -> [(views: [ObjectIdentifier], frames: [CGRect])] {
        let host = NSHostingView(rootView: view.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading))
        func natives(in view: NSView) -> [Part.Native] {
            view.subviews.flatMap { ($0 as? Part.Native).map { [$0] } ?? natives(in: $0) }
        }
        return widths.map { width in
            host.frame = NSRect(x: 0, y: 0, width: width, height: 400)
            host.layoutSubtreeIfNeeded()
            let found = natives(in: host).map { (ObjectIdentifier($0), $0.convert($0.bounds, to: host)) }
                .sorted { ($0.1.minY, $0.1.minX) < ($1.1.minY, $1.1.minX) }
            return (found.map(\.0), found.map(\.1))
        }
    }

    @Test func aRowBecomesAColumnWithoutBuildingItsPartsAgain() throws {
        @ViewBuilder func content() -> some View {
            Part().frame(width: 100, height: 20)
            Part().frame(width: 60, height: 40)
        }
        let widths: [CGFloat] = [300, 170, 169, 90]
        let ours = parts(
            of: VisionRowOrColumn(rowSpacing: 10, columnAlignment: .leading, columnSpacing: 6) {
                content()
            }, widths: widths)
        let apples = parts(
            of: ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { content() }
                VStack(alignment: .leading, spacing: 6) { content() }
            }, widths: widths)
        #expect(ours.map(\.frames) == apples.map(\.frames))
        let first = try #require(ours.first)
        #expect(first.views.count == 2)
        #expect(ours.allSatisfy { Set($0.views) == Set(first.views) })
    }

    @Test func twoPartsBesideEachOtherNeverTakeMoreThanTheWidth() {
        let laidOut = parts(
            of: VisionSideBySide(leading: 240...360, trailing: 320, spacing: 20, stackedSpacing: 10) {
                Part().frame(height: 50)
                Part().frame(height: 30)
            }, widths: [1000, 600, 579])
        #expect(
            laidOut.map(\.frames) == [
                [CGRect(x: 0, y: 0, width: 360, height: 50), CGRect(x: 380, y: 0, width: 620, height: 30)],
                [CGRect(x: 0, y: 0, width: 260, height: 50), CGRect(x: 280, y: 0, width: 320, height: 30)],
                [CGRect(x: 0, y: 0, width: 579, height: 50), CGRect(x: 0, y: 60, width: 579, height: 30)],
            ])
    }
}

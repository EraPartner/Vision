import AppKit
import SwiftUI
import Testing
import VisionNativeTestSupport

@testable import VisionNativeUI

@MainActor
struct VisionPageStackTests {
    private final class Cards {
        var built: Set<Int> = []
        var widths: [Int: CGFloat] = [:]
    }

    @Observable final class Content {
        var isLoaded = false
    }

    private struct Card: View {
        let cards: Cards
        let index: Int
        let height: CGFloat

        var body: some View {
            Color.gray.frame(height: height).onAppear { cards.built.insert(index) }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { cards.widths[index] = $0 }
        }
    }

    private func window(_ cards: Cards, count: Int, height: CGFloat) -> NSWindow {
        window { ForEach(0..<count, id: \.self) { Card(cards: cards, index: $0, height: height) } }
    }

    private func window(@ViewBuilder _ content: () -> some View) -> NSWindow {
        let view = ScrollView { VisionPageStack(spacing: 10, content: content) }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 500), styleMask: .borderless, backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.orderFront(nil)
        window.contentView?.layoutSubtreeIfNeeded()
        return window
    }

    /// A card built by the frame that scrolls it into sight stops the scroll.
    @Test func everyCardIsBuiltWithoutScrolling() async {
        let cards = Cards()
        let window = window(cards, count: 7, height: 400)
        defer { window.close() }
        #expect(cards.built.count <= 3)
        #expect(await becomesTrue { cards.built.count == 7 })
    }

    private struct LoadingPage: View {
        let content: Content
        let cards: Cards

        var body: some View {
            Card(cards: cards, index: 0, height: 50)
            if content.isLoaded {
                ForEach(1..<11) { Card(cards: cards, index: $0, height: $0 < 3 ? 40 : 900) }
            } else {
                Color.gray.frame(height: 900)
            }
        }
    }

    /// The number of cards, the room under them and the next card changed within one frame. After that no card came.
    @Test func everyCardComesAfterTheContentWasLoaded() async {
        let (content, cards) = (Content(), Cards())
        let window = window { LoadingPage(content: content, cards: cards) }
        defer { window.close() }
        #expect(await becomesTrue { cards.built == [0] })
        content.isLoaded = true
        #expect(await becomesTrue { cards.built.count == 11 })
    }

    @Test func lowCardsFillTheWindow() async {
        let cards = Cards()
        let window = window(cards, count: 20, height: 40)
        defer { window.close() }
        #expect(await becomesTrue { cards.built.count >= 10 })
        #expect(await becomesTrue { cards.built.count == 20 })
    }

    /// Every width laid out the whole page, and most of it is below the window.
    @Test func cardsBelowTheWindowTakeItsWidthAfterItWasResized() async throws {
        let cards = Cards()
        let window = window(cards, count: 7, height: 400)
        defer { window.close() }
        // 400 points, or less where the scroll bar has a place of its own. It comes after the first cards.
        #expect(await becomesTrue { cards.widths.count == 7 && Set(cards.widths.values).count == 1 })
        let width = try #require(cards.widths[0])
        window.setContentSize(NSSize(width: 300, height: 500))
        window.contentView?.layoutSubtreeIfNeeded()
        #expect(await becomesTrue { cards.widths[0] == width - 100 })
        #expect(cards.widths[6] == width)
        #expect(await becomesTrue { cards.widths.values.allSatisfy { $0 == width - 100 } })
    }

    @Test func aPageKnowsWhenItRunsOutOfCards() {
        // A window of 500 points over a page with 1,200, 300 and no points left below it.
        let far = VisionPageStackSight(top: 0, height: 500, below: 1_200)
        let near = VisionPageStackSight(top: 900, height: 500, below: 300)
        let short = VisionPageStackSight(top: 0, height: 500, below: -200)
        #expect(!far.isNearTheEnd && !far.isShort)
        #expect(near.isNearTheEnd && !near.isShort)
        #expect(short.isNearTheEnd && short.isShort)
        #expect(!VisionPageStackSight().isShort)
    }
}

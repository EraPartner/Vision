import AppKit
import SwiftUI
import Testing
import VisionNativeTestSupport

@testable import VisionNativeUI

@MainActor
struct VisionPageStackTests {
    private final class Cards {
        var built: Set<Int> = []
    }

    private func window(_ cards: Cards, count: Int, height: CGFloat) -> NSWindow {
        let view = ScrollView {
            VisionPageStack(spacing: 10) {
                ForEach(0..<count, id: \.self) { index in
                    Color.gray.frame(height: height).onAppear { cards.built.insert(index) }
                }
            }
        }
        .frame(width: 400, height: 500)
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

    @Test func lowCardsFillTheWindow() async {
        let cards = Cards()
        let window = window(cards, count: 20, height: 40)
        defer { window.close() }
        #expect(await becomesTrue { cards.built.count >= 10 })
        #expect(await becomesTrue { cards.built.count == 20 })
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

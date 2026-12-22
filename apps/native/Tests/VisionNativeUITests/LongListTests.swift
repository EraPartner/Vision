import Testing
import VisionNativeCore

@testable import VisionNativeUI

/// List-74 #32, #40 and #57: the rules of the lists that draw only their visible rows.
@Suite("Long lists")
struct LongListTests {
    @Test func onlyLongListsAreLazy() {
        #expect(!LongList.isLong(LongList.threshold))
        #expect(LongList.isLong(LongList.threshold + 1))
    }

    @Test func theWidestTextIsAlwaysKept() {
        // The most characters are not the widest text.
        let texts = (0..<500).map { "Row \($0)" } + ["WWWWWWWWWWWW", "iiiiiiiiiiiiiiiiiiii"]
        let kept = LongList.widest(texts)
        #expect(kept.first == "WWWWWWWWWWWW")
        #expect(kept.count == 6)
        #expect(LongList.widest(texts.reversed()).first == "WWWWWWWWWWWW")
        #expect(LongList.widest(["a", "a"]) == ["a"])
        #expect(LongList.widest([]) == [])
    }

    @Test func theLastMessagesOfALongChatAreAlwaysDrawn() {
        var window = AIChatHistoryWindow()
        #expect(window.olderCount(first: nil, count: 0) == 0)
        #expect(window.olderCount(first: "a", count: 200) == 160)
        // A new message joins the end; none moves between the stacks.
        #expect(window.olderCount(first: "a", count: 201) == 160)
        #expect(window.olderCount(first: "a", count: 100) == 100)
        // Another conversation is split afresh, a short one not at all.
        #expect(window.olderCount(first: "b", count: 60) == 0)
        #expect(window.olderCount(first: "b", count: 90) == 0)
        #expect(window.olderCount(first: "a", count: 61) == 21)
    }
}

---
title: "ADR-312: Cards below the window follow a resize later"
type: adr
status: accepted
date: 2027-01-01
tags: [adr, swift, swiftui, performance, layout, design]
description: "Accepted 2027-01-01. While the window is resized, the cards of a page that nobody sees keep their width, and take the new one when the window rests or when they come near. A view keeps the breakpoint it reached, not its width. One task gives the cards of a page their turn."
aliases: [adr-312, page fold]
related_code:
  [
    "apps/native/Sources/VisionNativeUI/Components/VisionPageStack.swift",
    "apps/native/Sources/VisionNativeUI/Components/VisionPageFold.swift",
    "apps/native/Sources/VisionNativeUI/Components/VisionBlockLayout.swift",
    "apps/native/Sources/VisionNativeUI/Components/VisionResponsiveColumns.swift",
  ]
---

# ADR-312 · Cards below the window follow a resize later

## Status

Accepted. Swift app only.

## Context

A dashboard builds all its cards soon after it opens, so that a scroll only moves what is already drawn. While the
window was resized, every new width therefore laid out all of them, also those that nobody saw. Some cards also
kept their exact width in their state, so that SwiftUI worked out their content again for each point.

The stack that gives the cards their turn had a fault of its own. Each card waited in a `task(id:)`. The id changed when
a card was built, when the page became higher and when the content came in. SwiftUI leaves out changes of an id that
changes several times within one frame ("action tried to update multiple times per frame"). When the content came in
after the page opened, and the first cards left room in the window, the chain ended there: Portfolio stayed at 3 of
its 11 cards on the first visit, and the tax page of Portfolio at 4 of 9 (Demo data, window of 1600 points).

## Decision

- **Cards below the window wait.** `VisionPageFold` says where the window ends. `VisionPageColumn` lays out the cards to
  half a window below it at each new width, and leaves the others at the width they have on the page. 400 ms after the
  last change they follow, one at a time. A card that comes near the window follows at once.
- **A view keeps the breakpoint, not the width.** `widthStep` writes the widest step that a view reaches, and runs the
  view again only when that changes. Content inside a view that does need its width stands in `KeptContent`.
- **A control that always fits is in one row.** `VisionSegmentedControl.inOneRow()` builds the segments once, and not
  once for each width class.
- **One task gives the turns.** `VisionPageStackTurns` runs one task from the first waiting card to the last. It ends
  when nothing waits. No step depends on SwiftUI noticing a change.

## Consequences

- Measured on GitHub's virtual M1 with release builds of the Demo, the old and the new app in turn, two rounds over seven
  pages. The main thread works 38 % less while the window is pulled 320 points narrower and back, and the median
  picture takes 39 % less. Portfolio goes from 112 to 43 ms a picture, Planned from 57 to 29, Net worth from 77 to 49,
  Home from 41 to 17. Transactions, one large table, only goes from 79 to 72.
- Hiding the sidebar takes 17 % less main-thread time, and its longest picture 23 % less.
- The scroll bar can be slightly wrong during a resize, because the cards below the window still have their old height.
- All cards come, also when the content arrives late. In a small program the old stack stopped at 4 of 11 cards each
  time, and the new one built 11.
- The turns were measured with the first version of the stack. The single task replaced it afterwards, and lays out the
  cards in the same way.

## Rejected alternatives

- **Build the cards below the window only when they come into sight.** A `LazyVStack` did that, and the scroll stopped
  at each card with a chart.

## Related

- [[docs/adr/309-decoration-that-the-window-server-plays|ADR-309]]
- [[docs/adr/311-rows-that-become-columns-are-placed-not-rebuilt|ADR-311]]
- [[docs/architecture/native-app|Vision Native App Architecture]]

---
title: "ADR-311: Rows that become columns are placed, not rebuilt"
type: adr
status: accepted
date: 2027-01-01
tags: [adr, swift, swiftui, performance, layout, design]
description: "Accepted 2027-01-01. Content of the Swift app that stands in a row on a wide window and in a column on a narrow one is built once, in a layout that only moves it. ViewThatFits is for versions with different content, and never stands inside another one."
aliases: [adr-311, row or column]
related_code:
  [
    "apps/native/Sources/VisionNativeUI/Components/VisionRowOrColumn.swift",
    "apps/native/Sources/VisionNativeUI/Components/VisionPageHeader.swift",
    "apps/native/Sources/VisionNativeUI/Components/VisionSegmentedControl.swift",
  ]
---

# ADR-311 · Rows that become columns are placed, not rebuilt

## Status

Accepted. Swift app only.

## Context

While a window was being resized, most pages drew 11 to 19 frames a second. Samples of the main thread had a third to
almost two thirds of the time in `ViewThatFits`, which SwiftUI builds once for each of its versions.

One `ViewThatFits` keeps the versions it does not show. With a second one inside a version, the inner parts of the version
that is not shown were built again for most new widths: 26 of 40 in a small program. The app had that in most cards,
because a segmented control is a `ViewThatFits` of its own, for long translated names, and card headers hold one.

## Decision

The same content in a row or in a column is one layout that builds the content once and gives it other places:

- `VisionRowOrColumn` shows the row while every part fits at its own width, and the column when not. It asks SwiftUI's
  `HStackLayout` and `VStackLayout` for the places. A `Spacer` for the row alone is marked `onlyInRow()`.
- `VisionSideBySide` puts two large parts beside each other while both have their smallest width. It never takes more
  than the width it gets.
- The actions of a page header are always a `FlowLayout`, which is a row when they fit.

`ViewThatFits` is for versions with different content: shorter words, a table or a list. It does not stand around
something that has a `ViewThatFits` of its own.

## Consequences

- Measured on GitHub's virtual M1 with release builds of the Demo, the old and the new app in turn, two rounds each. The
  main thread works 35 % less while the window is pulled 320 points narrower and back: Markets 69 %, Home 48 %, Insights
  40 %, Planned 27 %, Portfolio 16 %, Net worth 13 %, Transactions 8 %. The median picture of Markets takes 16 ms and not
  48, that of Home 36 and not 63.
- Opening a page takes about a third less: 44 % and 36 % in the two rounds over eight pages, and 31 % when the first
  round of the new app is compared with the second of the old one.
- In the small program, 1,510 random cases of `VisionRowOrColumn` stand exactly where the `ViewThatFits` put them.
- The large cards of Home and Portfolio no longer stick out of their frame, by up to 17 points, in a narrow range of widths.
- A part keeps its state, such as the keyboard focus, when the row becomes a column.

## Rejected alternatives

- **A segmented control without a `ViewThatFits`.** It needs other padding, two rows or a list for long names, so its
  versions do differ.
- **Work out the version from the width of the window.** The words decide, and they change with the language and the text size.

## Related

- [[docs/adr/310-background-steps-that-follow-the-colours|ADR-310]]
- [[docs/architecture/native-app|Vision Native App Architecture]]

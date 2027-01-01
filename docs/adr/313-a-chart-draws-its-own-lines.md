---
title: "ADR-313: A chart draws its own lines"
type: adr
status: accepted
date: 2027-01-01
tags: [adr, swift, swiftui, charts, performance]
description: "Accepted 2027-01-01. Swift Charts keeps the scales, axes, bars and stacked areas. The app draws the lines and the areas under them as paths over the plot, which a new size only stretches. VoiceOver still gets the marks."
aliases: [adr-313, chart lines]
related_code:
  [
    "apps/native/Sources/VisionNativeUI/Components/VisionLineChart.swift",
    "apps/native/Sources/VisionNativeUI/Components/VisionMotion.swift",
  ]
---

# ADR-313 · A chart draws its own lines

## Status

Accepted. Swift app only.

## Context

Swift Charts lays out every point of a line again for each new width, also when the line is one `LinePlot`. Four
lines of 962 points, the most that a dashboard chart draws, take 48 ms for a new width on GitHub's virtual M1, and 81
to 164 ms to show for the first time. The same chart without lines takes 9 ms. A line made of one mark per point is
slower still: 190 ms and 360 ms for a price chart of 1,200 points.

## Decision

- **The app draws lines itself.** `VisionLineChart` is a `Chart` with one picture over its plot. `ChartPlane` turns
  points into paths in the unit square of the plot, once for new data. A new size only stretches the paths.
  `ChartCurve` is the curve of `.interpolationMethod(.monotone)`.
- **Swift Charts keeps the rest:** the scales, the axes, bars and stacked areas.
- **VoiceOver gets the marks.** While it runs, the chart is built as before, because VoiceOver reads a chart mark by
  mark.
- The compare chart of Research keeps `LinePlot`: the "100" beside its rule moves the start of the lines by a width
  that only Swift Charts knows.

## Consequences

- **Resizing.** In the Demo, a step of a window resize takes the main thread 35 ms on Portfolio (was 49) and 34 ms on
  Net worth (was 51). Planned, which has no such chart, stays at 31 to 32 ms (medians of six rounds on GitHub's Mac).
- **Opening.** Portfolio and Net worth take about a tenth less of the main thread. The Demo has one year of daily
  points; the gain grows with the history. In a small program the largest net worth chart shows in 20 ms (was 164), a
  forecast in 22 (was 73) and a watchlist price of 1,200 points in 14 (was 361).
- The picture is the same. In the small program, at two widths and with the net worth, portfolio, price, forecast,
  target price and sparkline charts, at most one pixel column at the right edge differs, by 38 of 255 levels. A
  test draws a chart both ways and compares the pictures.
- A PDF keeps the lines as paths.
- A chart of lines has two descriptions of them, one for the picture and one for VoiceOver. They share their points,
  colours and strokes.

## Rejected alternatives

- **Draw fewer points.** 480 points still took 38 ms for a new width, and the lines lose detail on a wide window.
- **A layer for the pointer beside the chart.** Swift Charts runs a `chartOverlay` again for every chart of a page at
  each step of a scroll. Built and measured: without that work, scrolling in the app was no smoother.

## Related

- [[docs/adr/312-cards-below-the-window-follow-a-resize-later|ADR-312]]
- [[docs/architecture/native-app|Vision Native App Architecture]]

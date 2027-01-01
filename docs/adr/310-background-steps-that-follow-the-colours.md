---
title: "ADR-310: Background steps that follow the colours"
type: adr
status: accepted
date: 2027-01-01
tags: [adr, swift, core-animation, performance, gpu, design]
description: "Accepted 2027-01-01. The drifting background of the Swift app steps when a pixel would change by a whole colour level, and not on a clock. That is under one step a second on average, where ADR-309 had four."
aliases: [adr-310, drift steps by colour]
related_code:
  [
    "apps/native/Sources/VisionNativeCore/Design/AuroraPlayback.swift",
    "apps/native/Sources/VisionNativeUI/Components/AuroraCanvas.swift",
  ]
---

# ADR-310 · Background steps that follow the colours

## Status

Accepted. It replaces the four drift steps a second of
[[docs/adr/309-decoration-that-the-window-server-plays|ADR-309]]. The rest of that record stands. Swift app only.

## Context

Each step of the drift makes macOS put the whole window together again, with the glass over it. It is the only thing that
does so while a page is at rest. Four equal steps a second were chosen for the moment when the drift is fastest. Most of
the time it is much slower: the curve of a leg, which takes 64 or 76 seconds, starts and ends almost standing still.
Most steps then changed no pixel at all.

## Decision

`AuroraBlobDrift.steps` divides the way of a blob into places that are equally far apart, and gives the time at which
the curve is half-way between two places. The number of places follows from the strongest alpha of the blob: from one
place to the next, no pixel changes by a whole one of the 255 colour levels. A test checks that, and that the places are
not closer together than they need to be.

The animation has no frame rate range. With a range of four frames a second the window server woke for each of them.

## Consequences

- One leg has about 32 places for the first blob and 24 for the second, whatever the size of the window: about 0.8 steps a
  second for both together. At the fastest point they are 0.4 seconds apart.
- Measured on GitHub's virtual M1, a release build of the Demo, pages Home, Insights and Portfolio at rest, two runs: the
  window server took 25 and 30 ms of processor time a second before, and 9 and 10 ms after.
- A stronger blob colour gets more steps by itself.

## Rejected alternatives

- **The new steps with the old frame rate range.** 14 and 13 ms a second.
- **Two equal steps a second.** More than one colour level at the fastest point, and still most steps for nothing.

## Related

- [[docs/adr/255-cheaper-full-effects|ADR-255]] (the first lower rate)
- [[docs/architecture/native-app|Vision Native App Architecture]]

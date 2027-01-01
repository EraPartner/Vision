---
title: "ADR-309: Decoration that the window server plays"
type: adr
status: accepted
date: 2027-01-01
tags: [adr, swift, swiftui, core-animation, performance, gpu, motion, design]
description: "Accepted 2027-01-01. The drifting background moves in four held steps a second, each too small to see. The opening animations of a page, its charts and its rolling figures are Core Animation animations on layers that already stand in their final place. Shadows are a part of a shape's fill, or drawn into one picture with what casts them."
aliases: [adr-309, layer motion, drift steps]
related_code:
  [
    "apps/native/Sources/VisionNativeUI/Components/LayerMotion.swift",
    "apps/native/Sources/VisionNativeUI/Components/VisionMotion.swift",
    "apps/native/Sources/VisionNativeUI/Components/AuroraCanvas.swift",
    "apps/native/Sources/VisionNativeUI/Components/VisionSegmentedControl.swift",
    "apps/native/Sources/VisionNativeCore/Design/AuroraPlayback.swift",
  ]
---

# ADR-309 · Decoration that the window server plays

## Status

Accepted. The owner asked on 2027-01-01 for an interface that is smoother and uses less of the GPU. Swift app only.

## Context

Measured on GitHub's virtual M1, a release build of the Demo in a window of 1600 by 900 points:

- The window server used about 200 ms of processor time a second for a page that nobody touched. Without the drift of
  the background it used none. The drift asked for 30 steps a second
  ([[docs/adr/255-cheaper-full-effects|ADR-255]]), and for every step macOS puts the whole window together again, with
  the glass over it.
- Putting the window together took 22 to 34 drawing passes. All but three were for shadows that are worked out
  from drawn pixels: the halo of the title and the subtitle, the glow of the logo, each picked segment.
- SwiftUI steps its own animations. While a page opened, the app laid it out and drew what moved again for every frame.
  That was a third to two thirds of the main thread's work of opening Portfolio, Net worth and Statistics.

## Decision

- **Drift.** Four places a second, each held until the next (`AuroraBlobDrift.places`). At that rate no pixel changes
  by more than one of 255 colour levels at a time; a test checks it. A smooth animation with a low frame rate is not
  enough, because Core Animation works it out again for every frame that something else asks for, such as a scroll.
- **Opening animations.** `LayerMotion` adds a Core Animation animation to the layer of a part. The part stands in its
  final place from the start, and the animation is added to that, so nothing can leave it hidden. Curves and durations
  are those of before.
- **Shadows.** An elevation is a part of the shape's fill (`VisionTheme.fill(_:elevation:)`). A shadow of text or of
  several parts is drawn into one picture with them (`asOnePicture`).

## Consequences

- `LayerMotion` finds the layer two views above its own, which is how SwiftUI builds a group today. If a later macOS
  builds it otherwise, the part appears without its motion. A test fails then.
- `ImageRenderer` cannot draw a part with a `LayerMotion`. Printed pages and copied charts have none.
- A page now opens at its exact top. Before, the animation left it 0 to 4 points scrolled.
- The Enhanced tier keeps its shader at about 20 frames a second. Its noise moves faster, so a lower rate would show.

## Rejected alternatives

- **No drift, or no opening animations.** They are part of the look.
- **Two drift steps a second.** A pixel would change by a little more than one level.
- **Steps set by a timer of the app.** About the same cost, and the app would wake for them.
- **`drawingGroup` around whole cards.** Not needed: the cards already have no extra passes.

## Related

- [[docs/adr/255-cheaper-full-effects|ADR-255]] (the earlier rate of the drift, which this replaces)
- [[docs/adr/258-chart-entrances-and-compositor-diagnostics|ADR-258]] (the same idea in the web app)
- [[docs/architecture/native-app|Vision Native App Architecture]]

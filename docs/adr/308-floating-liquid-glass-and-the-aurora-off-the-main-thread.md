---
title: "ADR-308: Liquid Glass for floating parts, the aurora off the main thread"
type: adr
status: accepted
date: 2026-12-29
tags: [adr, swift, swiftui, metal, performance, design, liquid-glass, concurrency]
description: "Accepted 2026-12-29. The sidebar, the Command Palette, notices and the page-swipe arrow, which float over a page, use the Liquid Glass of macOS 26 as Apple's guidelines describe; cards, chart readouts, dialogs and sheets keep Vision's own glass. The animated aurora of the Enhanced tier is drawn by an actor on its own queue into a Metal layer instead of by an MTKView on the main thread."
aliases: [adr-308, floating glass, aurora renderer]
related_code:
  [
    "apps/native/Sources/VisionNativeUI/Components/VisionGlassSurface.swift",
    "apps/native/Sources/VisionNativeUI/Components/ActionNotice.swift",
    "apps/native/Sources/VisionNativeUI/Components/VisionGlassDialog.swift",
    "apps/native/Sources/VisionNativeUI/ShellGlassViews.swift",
    "apps/native/VisionNative/PageSwipeView.swift",
    "apps/native/Sources/VisionNativeUI/Components/AuroraCanvas.swift",
  ]
---

# ADR-308 · Liquid Glass for floating parts, the aurora off the main thread

## Status

Accepted. The owner chose both on 2026-12-29 and asked to follow Apple's guidance. Swift app only.

## Context

- Vision's glass surfaces are drawn from the design tokens with system materials
  ([[docs/adr/250-swift-design-system-parity|ADR-250]]). The toolbar, menus and pop-ups of the app are the
  system's own since [[docs/adr/294-mac-app-behaviour|ADR-294]] and get Liquid Glass from macOS. The
  sidebar painted its own background over the system's. The owner approved the look of the cards, so a change must not touch them.
- The Enhanced tier draws a Metal shader behind the page about 20 times a second. `MTKView` calls its
  delegate on the main thread, so each frame waited for the main thread and took time from it.

## Decision

- Liquid Glass is for controls and navigation that float over the page, as Apple's
  [guidelines on materials](https://developer.apple.com/design/human-interface-guidelines/materials) say:
  sparingly, never for content, in the regular variant because these parts hold text, and without a tint,
  because colour on glass is for emphasis.
  - **Sidebar.** Nothing is painted over the system's glass sidebar. The page canvas already runs under it.
    The Reduced tier fills it. The collapsed icon rail sits beside the page, not over it, and stays as it was.
  - **Command Palette and notices.** `visionFloatingGlass` puts the view itself on glass. Stacked notices share
    a `GlassEffectContainer`.
  - **Page-swipe arrow.** An `NSGlassEffectView` disc.
- Chart readouts are content, so they keep `VisionGlassSurface`, as do cards, the other dialogs, side sheets
  and the first-run page.
- Notices and the palette fall back to `VisionGlassSurface` under Reduce Transparency, Increase Contrast, the
  Reduced tier and in print reports. The system adapts its own sidebar and the arrow.
- `AuroraRenderer` is an actor on a serial queue of its own. It draws into the `CAMetalLayer` of
  `AuroraMetalView`. The main actor hands it a value (`AuroraFrame`) and tells it to play, hold or pause.
  A queue of its own, because waiting for a drawable blocks its thread.
- The frame rate, resolution, clock, held frame and pause rules of
  [[docs/adr/261-ticker-and-settings-material-hosts-and-20-fps-aurora|ADR-261]] stay.

## Consequences

- A busy main thread no longer holds up the aurora. The gain is not measured.
- Frames are timed by a clock and shown at the next screen refresh, no longer by the view's display link.
- The two drawables, at most 640 pixels wide, are no longer released after a minute out of sight:
  `CAMetalLayer` has no call for it.

## Rejected alternatives

- **Liquid Glass on cards, chart readouts, form dialogs and side sheets.** They are content, and glass there
  makes text harder to read.
- **A tint of the card colour on the glass.** It would hide most of the glass, and Apple keeps tints for emphasis.
- **`CAMetalDisplayLink`.** It needs a thread with a run loop of its own, for a picture that changes 20 times a second.
- **`MTKView` driven by hand from a background thread.** The view belongs to the main actor.

## Related

- [[docs/adr/255-cheaper-full-effects|ADR-255]] (the shader draws the blobs)
- [[docs/architecture/native-app|Vision Native App Architecture]]

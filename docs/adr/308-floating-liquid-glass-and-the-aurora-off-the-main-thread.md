---
title: "ADR-308: Liquid Glass for floating parts, the aurora off the main thread"
type: adr
status: accepted
date: 2026-12-29
tags: [adr, swift, swiftui, metal, performance, design, liquid-glass, concurrency]
description: "Accepted 2026-12-29. What floats over a page (sidebar, icon rail, dialogs, side sheets, notices, dropdown lists, the page-swipe arrow) uses the Liquid Glass of macOS 26 as Apple's guidelines describe, and Vision's own drawn glass is gone. Cards stay painted panels and chart readouts are solid. The animated aurora of the Enhanced tier is drawn by an actor on its own queue into a Metal layer instead of by an MTKView on the main thread."
aliases: [adr-308, floating glass, aurora renderer]
related_code:
  [
    "apps/native/Sources/VisionNativeUI/Components/VisionFloatingGlass.swift",
    "apps/native/Sources/VisionNativeUI/Components/ActionNotice.swift",
    "apps/native/Sources/VisionNativeUI/Components/VisionGlassDialog.swift",
    "apps/native/Sources/VisionNativeUI/ShellGlassViews.swift",
    "apps/native/Sources/VisionNativeUI/Components/NativeSidebarRail.swift",
    "apps/native/Sources/VisionNativeUI/Components/NativeTopbar.swift",
    "apps/native/VisionNative/PageSwipeView.swift",
    "apps/native/Sources/VisionNativeUI/Components/AuroraCanvas.swift",
  ]
---

# ADR-308 · Liquid Glass for floating parts, the aurora off the main thread

## Status

Accepted. The owner chose both on 2026-12-29 and asked to follow Apple's guidance and to keep
no glass of Vision's own. Swift app only.

## Context

- Vision's glass surfaces are drawn from the design tokens with system materials
  ([[docs/adr/250-swift-design-system-parity|ADR-250]]). The toolbar, menus and pop-ups of the app are the
  system's own since [[docs/adr/294-mac-app-behaviour|ADR-294]] and get Liquid Glass from macOS. The
  sidebar painted its own background over the system's. The owner approved the look of the cards, so a change must not touch them.
- The Enhanced tier draws a Metal shader behind the page about 20 times a second. `MTKView` calls its
  delegate on the main thread, so each frame waited for the main thread and took time from it.

## Decision

- Vision draws no glass of its own. What floats over the page is Liquid Glass, as Apple's
  [guidelines on materials](https://developer.apple.com/design/human-interface-guidelines/materials) say: in the
  regular variant, because these parts hold text, and without a tint, because colour on glass is for emphasis.
  - **Sidebar.** Nothing is painted over the system's glass sidebar. The page canvas runs under it. The collapsed
    icon rail is a narrow glass panel over the same canvas.
  - **Dialogs, side sheets, notices and dropdown lists.** `visionFloatingGlass` puts the view itself on glass, as
    macOS does with its own sheets and pop-ups. Stacked notices share a `GlassEffectContainer`.
  - **Page-swipe arrow.** An `NSGlassEffectView` disc.
  - **Top bar.** The system's scroll edge effect separates the toolbar from what scrolls under it, instead of a
    blur, line and shadow of Vision's own.
- Content is not glass. The chart readouts are solid. Cards keep their look, a translucent gradient without a
  blur (`GlassMaterialSpec.regular`); the owner chose that over solid cards.
- The system adapts Liquid Glass to Reduce Transparency and Increase Contrast. The Reduced tier wants no
  translucency, so there `visionFloatingGlass` is a solid card and the sidebar is filled.
- `VisionGlassSurface`, `SidebarGlassBackground` and the recipes of the web's other glass classes are removed.
- `AuroraRenderer` is an actor on a serial queue of its own. It draws into the `CAMetalLayer` of
  `AuroraMetalView`. The main actor hands it a value (`AuroraFrame`) and tells it to play, hold or pause.
  A queue of its own, because waiting for a drawable blocks its thread.
- The frame rate, resolution, clock, held frame and pause rules of
  [[docs/adr/261-ticker-and-settings-material-hosts-and-20-fps-aurora|ADR-261]] stay.

## Consequences

- The top bar samples what scrolls under it on every tier; before, the Standard tier without Full effects did not.
  The cost is not measured.
- A busy main thread no longer holds up the aurora. The gain is not measured.
- Frames are timed by a clock and shown at the next screen refresh, no longer by the view's display link.
- The two drawables, at most 640 pixels wide, are no longer released after a minute out of sight:
  `CAMetalLayer` has no call for it.

## Rejected alternatives

- **Liquid Glass on cards and chart readouts.** They are content, where Apple says not to use it.
- **System materials on cards.** A blur behind every card costs GPU time while a page scrolls
  ([[docs/adr/255-cheaper-full-effects|ADR-255]]).
- **A tint of the card colour on the glass.** It would hide most of the glass, and Apple keeps tints for emphasis.
- **`CAMetalDisplayLink`.** It needs a thread with a run loop of its own, for a picture that changes 20 times a second.
- **`MTKView` driven by hand from a background thread.** The view belongs to the main actor.

## Related

- [[docs/adr/255-cheaper-full-effects|ADR-255]] (the shader draws the blobs)
- [[docs/architecture/native-app|Vision Native App Architecture]]

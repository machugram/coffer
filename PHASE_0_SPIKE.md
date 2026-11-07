# Phase 0 spike notes — editor presentation

**Date:** 2026-11-07  
**Decision:** Detachable utility panel (`Window` scene), not MenuBarExtra expand-in-place.

## What we evaluated

| Approach | Fit for ~520×560 canvas editor |
|---|---|
| MenuBarExtra expand-in-place | Poor — popover/window style is sized for quick actions; outside-click dismissal, focus, and VoiceOver behave like a transient accessory, not an editor |
| Detachable utility `Window` | Good — stable size budget, keyboard focus, Close / ⌥⌘D toggle, desktop remains visible around a utility-sized panel |

## Locked choice

- **Compact MenuBarExtra** (`.menuBarExtraStyle(.window)`, ~280pt wide) for quick actions only.
- **Layout editor** opens via `openWindow(id: "coffer.layoutEditor")` at min **520×560** content area.
- Do not treat ~360×340 as the editor budget.
- Do not use a document-style multi-window browser; single utility editor window.

## Follow-ups

- Phase 2: real canvas, zone tools, assignment tray.
- Optional later: revisit anchored-to-status-item panel via AppKit `NSPanel` if we want tighter menu-bar affinity without giving up size.

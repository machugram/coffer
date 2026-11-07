# X / Twitter Threads & Posts — Tidy Engineering Findings

Ready-to-post threads and standalone posts for sharing with the macOS / Swift / systems engineering community.

*Re-recovery audit (2026-11-07): added Standalone Posts 5–6 (Findings 12–13) and corrected Post 4 — the agent layer is `TidyMCPDispatcher` in-app, not a standalone `tidy-mcp` server.*

---

## Option A — The Flagship Technical Thread (7-Tweet Thread)

**Tweet 1/7**
I’ve been building a native macOS workspace manager in Swift (`Tidy`) on a 3-monitor setup (MacBook Pro + two identical Dell P2419H displays).

Moving windows via the macOS Accessibility API (`AXUIElement`) looks like 20 lines of code until you hit real apps.

6 wild WindowServer edge cases we hit & fixed: 🧵

**Tweet 2/7**
1/ Safari’s 90px Full-Screen Ghost Window

When Safari is in native Full Screen on an external monitor, `CGWindowList` & `AXWindows` expose TWO layer-0 windows:
- `1920×1080` (the browser)
- `1920×90` (the full-screen menu/toolbar companion strip)

If your min-height filter is `<= 90pt`, your WM thinks Safari has 2 windows open and tries to tile the toolbar strip.

**Tweet 3/7**
2/ Electron’s `"AXUnknown"` Subrole + Off-Screen Helpers

If you filter for `kAXStandardWindowSubrole` to skip floating palettes, you accidentally break Obsidian, Cursor, and VS Code.

Why? Custom Electron traffic lights report `subrole = "AXUnknown"`. And Obsidian keeps an off-screen `500×500` helper window alive—you have to cross-check `CGWindowListCopyWindowInfo(.optionOnScreenOnly)`.

**Tweet 4/7**
3/ The Minimum-Width Cascade (OrbStack vs. Obsidian)

On a 1920px screen, we gave:
- Left 25% (`480px`) to OrbStack
- Middle 40% (`768px`) to Obsidian

OrbStack has a hard `600px` min-width, so it clamped to `600px` and stuck `120px` into Obsidian’s zone!

Fix: sort moves left-to-right, read back the actual post-move AX frame, and auto-reflow abutting neighbors (`648px`) so nothing overlaps.

**Tweet 5/7**
4/ Two Identical Monitors = Dynamic OS Renaming

Plug in two Dell P2419H monitors and macOS names them:
- `DELL P2419H (1)`
- `DELL P2419H (2)`

Unplug `#2`, and macOS silently renames `#1` to `DELL P2419H` (no suffix!).

If your layout config or SwiftUI Picker keys on display name instead of `CGDisplayCreateUUIDFromDisplayID`, unplugging one monitor breaks the other.

**Tweet 6/7**
5/ Dock Unminimize & Full-Screen Animations Swallow Resizes

If a window is minimized (`kAXMinimizedAttribute == true`) or in `AXFullScreen`, setting `minimized = false` triggers a 0.35s–0.7s macOS animation.

Any `kAXPositionAttribute` / `kAXSizeAttribute` call made during that animation is ignored by WindowServer. You need follow-up settle passes (`+0.20s`, `+0.45s`, `+0.75s`) to lock the frame as it lands.

**Tweet 7/7**
6/ Why we built Tidy:

- Rectangle is great for throwing one window
- yabai/Aerospace are great if you want to live inside a tiling WM
- We wanted the missing middle: design gapless multi-monitor layouts on a visual canvas, store them as clean JSON in `~/.config/tidy/`, and apply with 1-click Undo.

---

## Option B — Short Standalone High-Signal Posts

### Standalone Post 1 (The OrbStack + Obsidian pixel math)
> Fun macOS window manager bug we solved today:
>
> Put a 25% zone (`480px` on 1080p) next to a 40% zone (`768px`).
> Assign OrbStack to the left, Obsidian to the middle.
>
> OrbStack enforces a hard `600px` minimum width, so it silently overflows `120px` into Obsidian's column.
>
> Fix in Tidy: read back `kAXSizeAttribute` after every move—if a left/top window clamps wider than its zone, automatically reflow the abutting neighbor's origin & width (`480 + 768` → `600 + 648`) so the screen stays 100% gapless and overlap-free.

### Standalone Post 2 (The ad-hoc TCC gotcha)
> macOS dev tip that saves hours of sanity when building Accessibility (`AXUIElement`) apps:
>
> If you build locally with ad-hoc signing (`-`), every recompile changes the Mach-O CDHash.
>
> System Settings → Privacy & Security → Accessibility will STILL show your app's toggle switched ON (for the old hash), while `AXIsProcessTrusted()` returns `false`!
>
> Adding a 1-click `tccutil reset Accessibility <bundle-id>` + live 1s trust watcher in debug builds made local iteration 10× faster.

### Standalone Post 3 (The 6.0s `AXUIElement` IPC Timeout Trap & 92% IPC Reduction)
> Hidden macOS performance trap if you're building a window manager or Accessibility tool:
>
> `AXUIElementCopyAttributeValue` is synchronous Mach IPC to the target app's main thread—and macOS's default timeout is **6.0 seconds**.
>
> If you enumerate all 25+ running apps to apply a 3-app workspace and *one* unrelated background app is paused in `lldb` or beachballing, your app freezes for 6 seconds.
>
> Two fixes in Tidy:
> 1. Filter `NSWorkspace.shared.runningApplications` by the layout's assigned `bundleIdentifiers` *before* creating `AXUIElement` handles (cuts IPC calls by **92%**).
> 2. Set `AXUIElementSetMessagingTimeout(appElement, 0.20)` (`200ms` max) on every handle.

### Standalone Post 4 (Designing MCP Tools for Coding Agents: Intent vs. Coordinate Math)
> Big lesson designing the MCP-style agent tools (`TidyMCPDispatcher`) for our macOS workspace manager:
>
> Our first draft exposed CRUD tools: `list_layouts`, `create_layout(x, y, w, h)`, `apply_layout(id)`.
>
> That’s a terrible interface for a coding agent. When Cursor launches iOS Simulator or a browser preview, the LLM shouldn't do `[0..1]` rectangle math or guess which of your 3 monitors you're looking at.
>
> We replaced CRUD with **spatial-intent tools**:
> - `tidy_inspect_desktop_topology()` → left-to-right monitor map + which apps are visible or minimized in the Dock
> - `tidy_tether_companion_window(anchor: "Cursor", companion: "Simulator", ratio: 0.35)` → finds the exact screen holding Cursor, unminimizes Simulator from the Dock into the right 35%, and leaves your other monitors alone
> - `tidy_restore_checkpoint()` → puts every window back when the agent finishes testing.

### Standalone Post 5 (Multi-monitor apply needs one transaction, not one per screen)
> Subtle undo bug in multi-monitor window managers:
>
> Apply a workspace per screen in a loop and each screen returns its own undo transaction. Store only the latest (like our single `lastUndoTransaction`) and Undo restores just the last monitor — the other screen stays tiled.
>
> Fix in Tidy (`executeSpanningLayouts`): merge every screen's prior frames into ONE `LayoutUndoTransaction`, deduped by `window.id`. Our test: Safari `(0, 25, 756×957)` on the laptop + Obsidian `(1512, 0, 3440×1415)` on an ultrawide — one Undo, both back. `restoredCount == 2` or it's not undo.

### Standalone Post 6 (Don't store the gap — project it)
> "Add 10pt breathing gaps between tiled windows" sounds trivial. Both obvious implementations are wrong:
>
> 1. Shrink the stored zones → they no longer cover 100% of the screen, and our gapless validator (`LayoutValidator`) rejects the layout on save and on load.
> 2. Inset every window by 10pt on all sides → interior gutters come out 20pt, edges 10pt.
>
> Fix: keep zones gapless in `[0, 1]`, apply the gap only when projecting to pixels — full `gap` at screen edges, `gap/2` on interior edges. On `1000×800` with `gap: 10`: `(10, 10, 485×780)` + `(505, 10, 485×780)`. Gutter = margin = 10pt.

### Standalone Post 7 (Zero-Polling Focus Mode Sync & the `open -g` URL Scheme Trick)
> Three traps when syncing a macOS window manager with Focus Modes & time-of-day schedules:
>
> 1. Polling the clock/Focus state on a timer burns idle CPU and hijacks windows mid-keystroke.
> 2. Naive `hour >= start && hour < end` breaks on overnight coding schedules like `21:00–03:00` (`start > end` → needs `hour >= start || hour < end`).
> 3. Triggering `open "tidy://focus?mode=work"` from macOS Shortcuts steals focus from your active app unless you pass `-g` (`open -g`), which dispatches `onOpenURL` in the background while keeping your editor frontmost.

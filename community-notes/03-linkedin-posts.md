# LinkedIn Posts — Tidy Product & Engineering Stories

Ready-to-post LinkedIn posts for sharing both the **systems engineering lessons** and the **product thinking** behind Tidy.

*Re-recovery audit (2026-11-07): Post 1 gains Findings 12–17 (now 10 systems lessons); Post 3 updated for the full 7-tool `TidyMCPDispatcher` + `scripts/tidy-mcp` JSON-RPC 2.0 stdio server.*

---

## Post 1 — Systems Engineering Angle ("What macOS WindowServer teaches you when you build a window manager")

**Headline:** Moving a window on macOS looks like 15 lines of Swift—until you test it on 3 monitors with Safari, Obsidian, OrbStack, and iOS Simulator.

While building **Tidy** (a native macOS workspace manager in Swift & SwiftUI), I ran into a series of fascinating macOS WindowServer and Accessibility (`AXUIElement`) behaviors on a 3-display setup (MacBook Pro + two identical Dell P2419H monitors):

1. **Safari’s 90px Full-Screen Ghost Window:**  
   When Safari is in native macOS Full Screen, it exposes *two* layer-0 windows: the `1920×1080` browser and a `1920×90` toolbar companion window. If your window filter allows 90pt-tall windows, your window manager treats Safari as a multi-window app—or tries to tile the toolbar strip.

2. **Electron’s `"AXUnknown"` Subrole & Off-Screen Helpers:**  
   Filtering strictly for `kAXStandardWindowSubrole` works for Finder and Safari, but breaks Electron apps with custom traffic lights like **Obsidian** and **Cursor** (which report `subrole = "AXUnknown"`). Even trickier: Obsidian keeps an off-screen `500×500` background window alive, requiring a cross-check against `CGWindowListCopyWindowInfo(.optionOnScreenOnly)`.

3. **The Minimum-Width Cascade (Zero-Overlap Reflow):**  
   On a 1920×1080 display, assigning OrbStack to a 25% left zone (`480px`) next to Obsidian in a 40% middle zone (`768px`) caused a 120px overlap—because OrbStack enforces a hard `600px` minimum width. We solved this by reading back the actual `AX` frame after each placement and automatically reflowing abutting right/bottom zones (`600px + 648px + 672px = 1920px`).

4. **Identical Monitors & Dynamic OS Renaming:**  
   Plug in two identical Dell monitors and macOS names them `DELL P2419H (1)` and `DELL P2419H (2)`. Unplug `#2`, and macOS immediately renames `#1` to `DELL P2419H`. Keying display pickers on `CGDisplayCreateUUIDFromDisplayID` (and syncing display names on `didChangeScreenParametersNotification`) keeps multi-monitor profiles rock solid.

5. **Unminimizing from the Dock:**  
   Minimized windows aren't returned by `.optionOnScreenOnly`, and setting `kAXMinimizedAttribute = false` triggers a ~0.35s Dock animation that swallows immediate resize calls unless you schedule post-animation settle passes.

6. **The 6.0-Second `AXUIElement` IPC Timeout Trap (92% IPC Reduction):**  
   `AXUIElementCopyAttributeValue` is synchronous Mach IPC with a 6.0-second default timeout. If you scan all 25+ running apps to apply a 3-app layout and one unrelated app is paused in a debugger, your UI freezes for 6 seconds. Filtering `NSWorkspace.shared.runningApplications` by assigned bundle IDs *before* creating `AXUIElement` handles cut cross-process IPC by **92%**, and `AXUIElementSetMessagingTimeout(app, 0.20)` caps worst-case latency at `200ms`.

7. **Multi-Monitor Apply Needs One Undo Transaction, Not One Per Screen:**  
   Apply a spanning workspace screen-by-screen and each screen produces its own undo transaction; keep only the latest and Undo restores just one monitor. Tidy's `executeSpanningLayouts` merges every screen's prior frames into a single `LayoutUndoTransaction`, deduped by `window.id` — verified by a test where Safari (`756×957`) and Obsidian (`3440×1415`) both return in one Undo.

8. **Don't Store the Gap — Project It:**  
   Adding "breathing gaps" by shrinking stored zones breaks the gapless invariant (zones must cover exactly 100% of `[0, 1] × [0, 1]`), and insetting every frame by the full gap doubles interior gutters (20pt inside, 10pt at the edges). Tidy keeps zones gapless on disk and applies the gap only during projection: full `gap` at display edges, `gap/2` on interior edges, so gutter and margin match exactly.

9. **Multi-Window Same-App Disambiguation (`claimedWindowIDs` + `windowTitleHint`):**  
   Engineers often keep two `Cursor` repos (`door` and `payments-api`) open side-by-side. Allowing the same `bundleIdentifier` across multiple zones requires two invariants: schema validation that every zone for that app has a distinct `windowTitleHint`, and a stateful `claimedWindowIDs` set during preflight so two zones never claim the same `DiscoveredWindow.id`.

10. **Why `Delete` (`⌫`) on a SwiftUI Canvas Needs Responder Hygiene & Interior-Divider Ranking:**  
    In AppKit/SwiftUI, clicking `.buttonStyle(.plain)` canvas cards doesn't resign `firstResponder` from an `NSTextField` (`NSText`), and deleting the left half (`0.5..0.75`) of a split top-right quadrant in a `2×2` grid will wrongly expand the top-left quadrant (`0..0.5 → 0..0.75`) if you check `[.left, .right]` in fixed order. Ranking merge candidates by `(neighborCount, countDistinctInteriorBoundaries)` guarantees splits always heal back into their true sibling.

11. **Wireless AirPlay TVs, Dynamic Stream Resolution (`720p` ↔ `1080p`), & MCP TV Projection (`tidy_project_to_airplay_tv`):**  
    Unlike wired DisplayPort monitors with a fixed EDID, AirPlay Extended Displays (Apple TV, AirPlay 2 Smart TVs) can rotate their `CGDisplay` UUID across Wi-Fi sessions and renegotiate stream dimensions (`1920×1080` ↔ `1280×720`). We added stream-resolution-tolerant wireless display matching (`isAirPlayOrWireless`), a `+180ms` Wi-Fi framebuffer settle pass, and an 8th MCP tool (`tidy_project_to_airplay_tv`) so coding agents can beam Safari previews, iOS Simulator, or dashboards onto a TV over AirPlay without touching your primary Mac coding screen.

Building native developer tools on macOS is a great reminder that the last 20% of polish is all about respecting how real apps behave in the wild.

#macOS #Swift #SwiftUI #SystemsEngineering #DeveloperTools #BuildInPublic

---

## Post 2 — Product Strategy Angle ("The Missing Middle in macOS Window Management")

**Headline:** Why I built Tidy: the missing middle between window-throwers and full tiling window managers.

If you use multiple monitors on a Mac, you’ve probably tried two extremes:

- **Snap utilities (like Rectangle or Magnet):** Amazing for throwing a single window to the left half of your screen, but saved multi-app workspaces live inside form-heavy Settings tables and opaque plist files.
- **Tiling window managers (like yabai or Aerospace):** Awesome config-as-code power, but they ask you to adopt an always-on tiling lifestyle.

I wanted the missing middle:
- **Visual to design:** Split a realistic display canvas into gapless zones, drag dividers directly, and flash a translucent live preview onto your physical external monitor.
- **Textual to own:** Every workspace lives in deterministic, git-diffable JSON under `~/.config/tidy/` so it sits in your dotfiles repo right next to your shell and editor config.
- **Context-aware (`Regular` vs. `Work`):** Route the same workspace to your MacBook screen at a coffee shop and to your dual external monitors at your desk.
- **Focus-friendly (`Screen Blocking`):** Shield secondary monitors or specific zones with a dark overlay during screen shares or deep work—dismissible with `Esc`, without quitting or hiding a single app.

#ProductDesign #macOS #DeveloperExperience #Dotfiles #SwiftUI

---

## Post 3 — AI / MCP Architecture Angle ("Stop Exposing CRUD to AI Agents")

**Headline:** Why CRUD-style MCP tools fail for desktop apps—and what we built instead.

When we first designed the Model Context Protocol (`MCP`) tool layer for **Tidy** (our native macOS workspace manager, implemented in-app as `TidyMCPDispatcher` and exposed over JSON-RPC 2.0 stdio via `scripts/tidy-mcp`), we made the classic mistake: we exposed our internal data model as CRUD tools (`list_layouts`, `create_layout(x, y, width, height)`, `apply_layout`).

In practice, that’s the wrong abstraction for an AI coding agent like Cursor or Claude Code. When an agent launches iOS Simulator or a browser to verify a UI change, it doesn’t know:
- Which of your 3 monitors currently holds your active editor
- Whether the target companion app is minimized in the Dock
- Whether an app like OrbStack enforces a `600px` minimum width that will overlap adjacent windows

So we redesigned the 8-tool MCP layer around **spatial awareness and task intent**:

1. **`tidy_inspect_desktop_topology()`** — Gives the agent a left-to-right physical map of connected monitors (`UUID`, origin, resolution, `isAirPlayOrWireless`), which apps are visible on each screen, and which apps are minimized in the Dock.
2. **`tidy_tether_companion_window(anchor: "Cursor", companion: "Simulator", ratio: 0.35)`** — Finds the exact monitor where `Cursor` is open, gives it `65%`, unminimizes `Simulator` from the Dock into the right `35%`, and leaves your other monitors untouched.
3. **`tidy_project_to_airplay_tv(apps: ["Safari", "Simulator"], ratio: 0.50)`** — Automatically locates a connected Apple TV, AirPlay 2 Smart TV, or Sidecar iPad (`isAirPlayOrWireless`), unminimizes and tiles dashboards, browser previews, or Simulator onto the TV over AirPlay, and leaves your Mac coding display untouched.
4. **`tidy_stage_task_workspace(taskName, apps[], screen?, primaryRatio)`** — Synthesizes a validated gapless partition for 1–4 apps with zero coordinate math from the LLM.
5. **`tidy_diagnose_layout_fit(layout)`** — Checks zone widths against known `NSWindow.minSize` limits (e.g., OrbStack `600px` in a `480px` zone on 1080p) and returns `recommendedNormalizedWidth = 0.32`.
6. **`tidy_focus_session(keepVisibleApps, shieldOthers)`** — Stages only the apps needed for a browser recording or demo and raises non-destructive dark shields on secondary monitors.
7. **`tidy_snapshot_and_codify(name)`** — Captures live on-screen windows into a validated gapless layout file under `~/.config/tidy/layouts/`.
8. **`tidy_restore_checkpoint()`** — Restores exact pre-task window geometry across all displays (including pulling apps back from an AirPlay TV) the moment the agent finishes testing.

Good MCP design isn't about dumping your database schema into JSON-RPC—it's about giving the agent high-level primitives that respect human context.

#MCP #AIAgents #Cursor #macOS #Swift #DeveloperTools

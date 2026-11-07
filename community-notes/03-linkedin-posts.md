# LinkedIn Posts — Coffer Product & Engineering Stories

Ready-to-post LinkedIn posts for sharing both the **systems engineering lessons** and the **product thinking** behind Coffer.

*Re-recovery audit (2026-11-07 evening): Post 1 gains Findings 15 and 19–22 (now 16 systems lessons); added Post 4 (live-testing forensics, Incidents C–F). Finding 15 is diagnosed on `fix/soft-focus-targeted-window-raise`; `HEAD` still uses `.activateAllWindows` in `bringApplicationToFront`.*

---

## Post 1 — Systems Engineering Angle ("What macOS WindowServer teaches you when you build a window manager")

**Headline:** Moving a window on macOS looks like 15 lines of Swift—until you test it on 3 monitors with Safari, Obsidian, OrbStack, and iOS Simulator.

While building **Coffer** (a native macOS workspace manager in Swift & SwiftUI), I ran into a series of fascinating macOS WindowServer and Accessibility (`AXUIElement`) behaviors on a 3-display setup (MacBook Pro + two identical Dell P2419H monitors):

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
   Apply a spanning workspace screen-by-screen and each screen produces its own undo transaction; keep only the latest and Undo restores just one monitor. Coffer's `executeSpanningLayouts` merges every screen's prior frames into a single `LayoutUndoTransaction`, deduped by `window.id` — verified by a test where Safari (`756×957`) and Obsidian (`3440×1415`) both return in one Undo.

8. **Don't Store the Gap — Project It:**  
   Adding "breathing gaps" by shrinking stored zones breaks the gapless invariant (zones must cover exactly 100% of `[0, 1] × [0, 1]`), and insetting every frame by the full gap doubles interior gutters (20pt inside, 10pt at the edges). Coffer keeps zones gapless on disk and applies the gap only during projection: full `gap` at display edges, `gap/2` on interior edges, so gutter and margin match exactly.

9. **Multi-Window Same-App Disambiguation (`claimedWindowIDs` + `windowTitleHint`):**  
   Engineers often keep two `Cursor` repos (`door` and `payments-api`) open side-by-side. Allowing the same `bundleIdentifier` across multiple zones requires two invariants: schema validation that every zone for that app has a distinct `windowTitleHint`, and a stateful `claimedWindowIDs` set during preflight so two zones never claim the same `DiscoveredWindow.id`.

10. **Why `Delete` (`⌫`) on a SwiftUI Canvas Needs Responder Hygiene & Interior-Divider Ranking:**  
    In AppKit/SwiftUI, clicking `.buttonStyle(.plain)` canvas cards doesn't resign `firstResponder` from an `NSTextField` (`NSText`), and deleting the left half (`0.5..0.75`) of a split top-right quadrant in a `2×2` grid will wrongly expand the top-left quadrant (`0..0.5 → 0..0.75`) if you check `[.left, .right]` in fixed order. Ranking merge candidates by `(neighborCount, countDistinctInteriorBoundaries)` guarantees splits always heal back into their true sibling.

11. **Wireless AirPlay TVs, Dynamic Stream Resolution (`720p` ↔ `1080p`), & MCP TV Projection (`coffer_project_to_airplay_tv`):**  
    Unlike wired DisplayPort monitors with a fixed EDID, AirPlay Extended Displays (Apple TV, AirPlay 2 Smart TVs) can rotate their `CGDisplay` UUID across Wi-Fi sessions and renegotiate stream dimensions (`1920×1080` ↔ `1280×720`). We added stream-resolution-tolerant wireless display matching (`isAirPlayOrWireless`), a `+180ms` Wi-Fi framebuffer settle pass, and an 8th MCP tool (`coffer_project_to_airplay_tv`) so coding agents can beam Safari previews, iOS Simulator, or dashboards onto a TV over AirPlay without touching your primary Mac coding screen.

12. **`.activateAllWindows` Is Process-Wide, Not Window-Scoped:**  
    Soft-focus called `NSRunningApplication.activate(options: [.activateAllWindows])`, which is `SLSSetFrontProcessWithInfo(..., options=0x100 allWindows)`. After placing iTerm2 `wid=138741` at `(-1920, -68, 1248×525)` on `DELL P2419H (1)` (Space `8528`), WindowServer also ordered unplaced siblings (`wid=138742`) and Terminal windows on Built-in Space `1`, and Dock animated `managed_display_set_is_animating`. Targeted raise is `app.activate()` + `kAXMainAttribute` + `kAXRaiseAction` on the matched `AXUIElement` only.

13. **`LSUIElement` + Minimize + TAL:**  
    SwiftUI `openWindow(id: "coffer.layoutEditor")` is a no-op when the single-instance window already exists with `isMiniaturized == true`. At `03:59:12` the Layout Editor (`wid=160536`, zoomed `1512×872`) minimized; five seconds later AppKit set `_kLSApplicationWouldBeTerminatedByTALKey=1`. A `MenuBarExtra` does not count as a window for Transparent App Lifecycle. Fix: `deminiaturize(nil)` + `makeKeyAndOrderFront(nil)`, and `ProcessInfo.disableAutomaticTermination("Coffer menu-bar agent")` at launch.

14. **Hosted XCTest vs the Binary You're Clicking:**  
    `CofferTests` depends on the `Coffer` app target, so `xcodebuild test` launches `Coffer.app` as `TEST_HOST`, overwrites the live ad-hoc Mach-O (`CODE_SIGN_IDENTITY: "-"`), and `tccd` revokes Accessibility mid-session (`status: -67050`, `cdhash H"6eabac8a…"` vs `H"0c6a8eb0…"`). The same run flashed a real `1920×1080` `NSPanel` (`wid=160828`) because `AppState` defaulted to a live `ScreenOverlayPreviewController`. Guard overlays with `XCTestConfigurationFilePath`.

15. **`Equatable` + `updatedAt` Makes a Preview Look Like an Edit:**  
    `hasUnsavedChanges` is `draft != savedBaseline`, and `SavedLayout` includes `updatedAt: Date`. Clicking an already-selected monitor in `CONNECTED SCREENS` stamped `Date()` and blocked the next workspace switch with `"Unsaved changes in '…'"` (`_NSAlertPanel` at `04:17:16`). Guard `resolvedTargetDisplay != display` before mutating.

16. **Raising a Capture Ceiling Without New Partitions Silently Drops Apps 5–8:**  
    `prefix(8)` plus `default: grid2x2` still dumped every `count >= 4` through a 2×2. Equal thirds also fail the gapless proof: `0.33 + 0.33 + 0.33 = 0.99` vs `LayoutValidator.epsilon = 1e-6`. Coffer now ships validated 5–8 templates (`0.33/0.34/0.33`) plus **Add Visible Windows** into empty zones of the current draft without replacing the partition.

Building native developer tools on macOS is a great reminder that the last 20% of polish is all about respecting how real apps behave in the wild.

#macOS #Swift #SwiftUI #SystemsEngineering #DeveloperTools #BuildInPublic

---

## Post 2 — Product Strategy Angle ("The Missing Middle in macOS Window Management")

**Headline:** Why I built Coffer: the missing middle between window-throwers and full tiling window managers.

If you use multiple monitors on a Mac, you’ve probably tried two extremes:

- **Snap utilities (like Rectangle or Magnet):** Amazing for throwing a single window to the left half of your screen, but saved multi-app workspaces live inside form-heavy Settings tables and opaque plist files.
- **Tiling window managers (like yabai or Aerospace):** Awesome config-as-code power, but they ask you to adopt an always-on tiling lifestyle.

I wanted the missing middle:
- **Visual to design:** Split a realistic display canvas into gapless zones, drag dividers directly, and flash a translucent live preview onto your physical external monitor.
- **Textual to own:** Every workspace lives in deterministic, git-diffable JSON under `~/.config/coffer/` so it sits in your dotfiles repo right next to your shell and editor config.
- **Context-aware (`Regular` vs. `Work`):** Route the same workspace to your MacBook screen at a coffee shop and to your dual external monitors at your desk.
- **Focus-friendly (`Screen Blocking`):** Shield secondary monitors or specific zones with a dark overlay during screen shares or deep work—dismissible with `Esc`, without quitting or hiding a single app.

#ProductDesign #macOS #DeveloperExperience #Dotfiles #SwiftUI

---

## Post 3 — AI / MCP Architecture Angle ("Stop Exposing CRUD to AI Agents")

**Headline:** Why CRUD-style MCP tools fail for desktop apps—and what we built instead.

When we first designed the Model Context Protocol (`MCP`) tool layer for **Coffer** (our native macOS workspace manager, implemented in-app as `CofferMCPDispatcher` and exposed over JSON-RPC 2.0 stdio via `scripts/coffer-mcp`), we made the classic mistake: we exposed our internal data model as CRUD tools (`list_layouts`, `create_layout(x, y, width, height)`, `apply_layout`).

In practice, that’s the wrong abstraction for an AI coding agent like Cursor or Claude Code. When an agent launches iOS Simulator or a browser to verify a UI change, it doesn’t know:
- Which of your 3 monitors currently holds your active editor
- Whether the target companion app is minimized in the Dock
- Whether an app like OrbStack enforces a `600px` minimum width that will overlap adjacent windows

So we redesigned the 8-tool MCP layer around **spatial awareness and task intent**:

1. **`coffer_inspect_desktop_topology()`** — Gives the agent a left-to-right physical map of connected monitors (`UUID`, origin, resolution, `isAirPlayOrWireless`), which apps are visible on each screen, and which apps are minimized in the Dock.
2. **`coffer_tether_companion_window(anchor: "Cursor", companion: "Simulator", ratio: 0.35)`** — Finds the exact monitor where `Cursor` is open, gives it `65%`, unminimizes `Simulator` from the Dock into the right `35%`, and leaves your other monitors untouched.
3. **`coffer_project_to_airplay_tv(apps: ["Safari", "Simulator"], ratio: 0.50)`** — Automatically locates a connected Apple TV, AirPlay 2 Smart TV, or Sidecar iPad (`isAirPlayOrWireless`), unminimizes and tiles dashboards, browser previews, or Simulator onto the TV over AirPlay, and leaves your Mac coding display untouched.
4. **`coffer_stage_task_workspace(taskName, apps[], screen?, primaryRatio)`** — Synthesizes a validated gapless partition for 1–8 apps with zero coordinate math from the LLM (`0.33/0.34/0.33` thirds so the union is exactly `1.0`).
5. **`coffer_diagnose_layout_fit(layout)`** — Checks zone widths against known `NSWindow.minSize` limits (e.g., OrbStack `600px` in a `480px` zone on 1080p) and returns `recommendedNormalizedWidth = 0.32`.
6. **`coffer_focus_session(keepVisibleApps, shieldOthers)`** — Stages only the apps needed for a browser recording or demo and raises non-destructive dark shields on secondary monitors.
7. **`coffer_snapshot_and_codify(name)`** — Captures live on-screen windows into a validated gapless layout file under `~/.config/coffer/layouts/`.
8. **`coffer_restore_checkpoint()`** — Restores exact pre-task window geometry across all displays (including pulling apps back from an AirPlay TV) the moment the agent finishes testing.

Good MCP design isn't about dumping your database schema into JSON-RPC—it's about giving the agent high-level primitives that respect human context.

#MCP #AIAgents #Cursor #macOS #Swift #DeveloperTools

---

## Post 4 — Live-Testing Forensics Angle ("Four independent failures in one 20-minute session")

**Headline:** Four unrelated macOS failures stacked in one 20-minute live test — none of them were the layout engine.

I was applying Coffer's `"trial"` workspace on `DELL P2419H (1)` (Space `8528`) while `xcodebuild test` ran in the background. Unified logs from `03:52`–`04:19` UTC showed four independent bugs, not one:

1. **Soft-focus used `.activateAllWindows`.** Placement was correct (`iTerm2` `wid=138741` → `(-1920, -68, 1248×525)`). Then `SLSSetFrontProcessWithInfo(..., options=0x100 allWindows)` ordered every sibling window of those PIDs across Spaces, and Dock animated `managed_display_set_is_animating`. Window raise has to be `kAXRaiseAction` on the matched `AXUIElement`.

2. **Minimizing an `LSUIElement` editor stranded it.** SwiftUI `openWindow(id:)` is a no-op when `isMiniaturized == true`. Five seconds later AppKit set `_kLSApplicationWouldBeTerminatedByTALKey=1`. A menu-bar extra is not a window for TAL. You have to `deminiaturize(nil)` yourself and call `ProcessInfo.disableAutomaticTermination` at launch.

3. **Hosted unit tests attacked the live binary.** `CofferTests` depends on `Coffer.app`, so `TEST_HOST` overwrote the ad-hoc Mach-O, `tccd` returned `status: -67050` (`cdhash H"6eabac8a…"` vs `H"0c6a8eb0…"`), and a second process flashed a real `1920×1080` overlay (`wid=160828`) because tests constructed a live `ScreenOverlayPreviewController`.

4. **A preview click dirtied the draft.** `hasUnsavedChanges` is `draft != savedBaseline`, and `Equatable` includes `updatedAt`. Clicking the already-selected monitor stamped `Date()` and blocked the next workspace switch with `"Unsaved changes in '…'"`.

The layout math was fine. The session broke on process activation, window lifecycle, code signing, and dirty tracking — the four layers around the geometry engine.

#macOS #Swift #AppKit #Accessibility #SystemsEngineering #BuildInPublic

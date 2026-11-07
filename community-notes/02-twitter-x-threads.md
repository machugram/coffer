# X / Twitter Threads & Posts — Coffer Engineering Findings

Ready-to-post threads and standalone posts for sharing with the macOS / Swift / systems engineering community.

*Re-recovery audit (2026-11-07 evening): added Option C (live-testing incidents C–F) and Standalone Posts 11–15 (Findings 15, 19–22). Finding 15 is diagnosed on `fix/soft-focus-targeted-window-raise`; `HEAD` still uses `.activateAllWindows` in `bringApplicationToFront`.*

---

## Option A — The Flagship Technical Thread (7-Tweet Thread)

**Tweet 1/7**
I’ve been building a native macOS workspace manager in Swift (`Coffer`) on a 3-monitor setup (MacBook Pro + two identical Dell P2419H displays).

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
6/ Why we built Coffer:

- Rectangle is great for throwing one window
- yabai/Aerospace are great if you want to live inside a tiling WM
- We wanted the missing middle: design gapless multi-monitor layouts on a visual canvas, store them as clean JSON in `~/.config/coffer/`, and apply with 1-click Undo.

---

## Option C — Live-Testing Forensics Thread (6-Tweet Thread)

**Tweet 1/6**
Spent 20 minutes live-testing Coffer (`trial` layout on `DELL P2419H (1)`, Space `8528`) while `xcodebuild test` ran in the background.

Four independent failures stacked in one session. Unified logs from `03:52`–`04:19` UTC. 🧵

**Tweet 2/6**
1/ `.activateAllWindows` is process-wide, not window-scoped

Apply placed iTerm2 `wid=138741` at `(-1920, -68, 1248×525)` and Terminal `wid=138793` at `(-1920, 457, 1245×519)` — then `SLSSetFrontProcessWithInfo(..., options=0x100 allWindows)` yanked unplaced siblings (`wid=138742`, `wid=137720`) across Space `1` and triggered Dock `managed_display_set_is_animating`.

Fix: `app.activate()` + `kAXMainAttribute` + `kAXRaiseAction` on the matched `AXUIElement` only.

**Tweet 3/6**
2/ SwiftUI `openWindow(id:)` will not deminiaturize

Minimize the Layout Editor (`wid=160536`, zoomed `1512×872`) in an `LSUIElement` agent and `openWindow(id: "coffer.layoutEditor")` is a no-op — the window already exists with `isMiniaturized == true`. No Dock icon. Five seconds later AppKit sets `_kLSApplicationWouldBeTerminatedByTALKey=1`.

Fix: `deminiaturize(nil)` + `makeKeyAndOrderFront(nil)`, and `ProcessInfo.disableAutomaticTermination` at launch.

**Tweet 4/6**
3/ Hosted XCTest vs the binary you're clicking

`CofferTests` depends on the `Coffer` app target, so `xcodebuild test` launches `Coffer.app` as `TEST_HOST`, overwrites the live Mach-O (`CODE_SIGN_IDENTITY: "-"`), and `tccd` revokes Accessibility: `status: -67050`, `cdhash H"6eabac8a…"` vs `H"0c6a8eb0…"`.

Same run flashed a real `1920×1080` `NSPanel` (`wid=160828`) on the Dell because `AppState` defaulted to a live `ScreenOverlayPreviewController`.

**Tweet 5/6**
4/ `Equatable` + `updatedAt` makes a preview look like an edit

`hasUnsavedChanges` is `draft != savedBaseline`. `SavedLayout` includes `updatedAt: Date`. Clicking an already-selected monitor in `CONNECTED SCREENS` stamped `Date()` and blocked the next workspace switch with `"Unsaved changes in '…'"` (`_NSAlertPanel` at `04:17:16`).

Guard `resolvedTargetDisplay != display` before mutating. Preview is not an edit.

**Tweet 6/6**
Bonus: raising a capture ceiling from 4 to 8 without new templates silently dumps apps 5–8 into a 2×2.

And `0.33 + 0.33 + 0.33 = 0.99` fails `LayoutValidator.epsilon = 1e-6`. Use `0.33 / 0.34 / 0.33`.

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
> Fix in Coffer: read back `kAXSizeAttribute` after every move—if a left/top window clamps wider than its zone, automatically reflow the abutting neighbor's origin & width (`480 + 768` → `600 + 648`) so the screen stays 100% gapless and overlap-free.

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
> Two fixes in Coffer:
> 1. Filter `NSWorkspace.shared.runningApplications` by the layout's assigned `bundleIdentifiers` *before* creating `AXUIElement` handles (cuts IPC calls by **92%**).
> 2. Set `AXUIElementSetMessagingTimeout(appElement, 0.20)` (`200ms` max) on every handle.

### Standalone Post 4 (Designing MCP Tools for Coding Agents: Intent vs. Coordinate Math)
> Big lesson designing the 7-tool MCP server (`CofferMCPDispatcher` + `scripts/coffer-mcp` over stdio JSON-RPC 2.0) for our macOS workspace manager:
>
> Our first draft exposed CRUD tools: `list_layouts`, `create_layout(x, y, w, h)`, `apply_layout(id)`.
>
> That’s a terrible interface for a coding agent. When Cursor launches iOS Simulator or a browser preview, the LLM shouldn't do `[0..1]` rectangle math or guess which of your 3 monitors you're looking at.
>
> We replaced CRUD with **spatial-intent tools**:
> - `coffer_inspect_desktop_topology()` → left-to-right monitor map + which apps are visible or minimized in the Dock
> - `coffer_tether_companion_window(anchor: "Cursor", companion: "Simulator", ratio: 0.35)` → finds the exact screen holding Cursor, unminimizes Simulator from the Dock into the right 35%, and leaves your other monitors alone
> - `coffer_diagnose_layout_fit()` → catches `NSWindow.minSize` overflow (like OrbStack's `600px` min-width in a `480px` zone) before applying
> - `coffer_snapshot_and_codify(name)` → snaps live windows into a validated gapless `~/.config/coffer/layouts/<slug>.json`
> - `coffer_restore_checkpoint()` → puts every window back when the agent finishes testing.

### Standalone Post 5 (Multi-monitor apply needs one transaction, not one per screen)
> Subtle undo bug in multi-monitor window managers:
>
> Apply a workspace per screen in a loop and each screen returns its own undo transaction. Store only the latest (like our single `lastUndoTransaction`) and Undo restores just the last monitor — the other screen stays tiled.
>
> Fix in Coffer (`executeSpanningLayouts`): merge every screen's prior frames into ONE `LayoutUndoTransaction`, deduped by `window.id`. Our test: Safari `(0, 25, 756×957)` on the laptop + Obsidian `(1512, 0, 3440×1415)` on an ultrawide — one Undo, both back. `restoredCount == 2` or it's not undo.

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
> 3. Triggering `open "coffer://focus?mode=work"` from macOS Shortcuts steals focus from your active app unless you pass `-g` (`open -g`), which dispatches `onOpenURL` in the background while keeping your editor frontmost.

### Standalone Post 8 (Same-App Multi-Window Matching Needs `claimedWindowIDs` + `windowTitleHint`)
> Why most app-based macOS layout managers break when you keep TWO Cursor or Terminal windows open side-by-side:
>
> If you key zones only by `bundleIdentifier`, you can't put `Cursor (door)` on the left and `Cursor (payments-api)` on the right.
>
> And if you just relax duplicate-bundle validation without cross-zone state, Zone 1 and Zone 2 can both match the SAME `DiscoveredWindow.id`—moving one window twice and leaving the second repo untouched!
>
> Fix in Coffer: allow duplicate `bundleIdentifier`s iff each zone has a distinct `windowTitleHint`, and track `claimedWindowIDs: Set<String>` across zones during preflight so matched windows are never double-claimed.

### Standalone Post 9 (Why `Delete` Key in a SwiftUI macOS Canvas Editor Is Harder Than `.onDeleteCommand`)
> Tried adding `Delete` (`⌫`) to remove a selected zone in our SwiftUI macOS canvas editor. Two subtle bugs bit immediately:
>
> 1. AppKit auto-focuses the first `NSTextField` (`window.firstResponder is NSText`) on window open, and clicking `.buttonStyle(.plain)` canvas cards never resigns it—plus Forward Delete (`keyCode 117`) sets `.function` in `NSEvent.modifierFlags`, breaking `modifierFlags.isEmpty` checks.
> 2. In a `2×2` grid, if you split top-right (`0.5..1.0`) into `0.5..0.75` + `0.75..1.0` and delete the `0.5..0.75` half, checking `[.left, .right]` in fixed order expands top-left (`0..0.5`) across the midline to `0.75` instead of healing the split sibling!
>
> Fix: rank exact-span merge candidates by `(neighborCount, countDistinctInteriorBoundaries)` so the direct sibling (`2` interior dividers vs `3`) always wins.

### Standalone Post 10 (Using a TV over AirPlay as an Agent-Managed Workspace via MCP)
> Wild capability we just added to `Coffer` + `coffer-mcp` that no other macOS window manager has:
>
> **Native AirPlay TV / Apple TV Workspace Support + MCP TV Projection (`coffer_project_to_airplay_tv`)**.
>
> When you connect an Apple TV or AirPlay 2 Smart TV as a Separate Display, naive window managers break across reconnects because:
> 1. AirPlay virtual displays can rotate their `CGDisplayCreateUUIDFromDisplayID` per Wi-Fi session
> 2. Stream resolution dynamically negotiates between `1920×1080` and `1280×720` (or shifts `16:10` → `16:9` when mirroring)
> 3. Compressed Wi-Fi framebuffers have `~30–60ms` latency that can drop single-shot AX resizes.
>
> We added wireless stream-resolution-tolerant display matching (`DisplayReference.isAirPlayOrWireless`), a `+180ms` wireless settle pass, and a new MCP tool: `coffer_project_to_airplay_tv`.
>
> Now Cursor or Claude Code can beam your live Safari preview + iOS Simulator or observability logs straight onto the living-room or conference-room TV over AirPlay while keeping your MacBook coding screen 100% untouched—and pull everything back in one call with `coffer_restore_checkpoint()`.

### Standalone Post 11 (LSUIElement + Minimize + TAL)
> macOS menu-bar agent gotcha:
>
> `LSUIElement = true` + SwiftUI `openWindow(id:)` looks like it always reopens your utility window.
>
> Minimize that window and `openWindow(id:)` is a no-op — the instance already exists with `isMiniaturized == true`. Your agent has no Dock icon, so the only handle is a miniature tile on the *right* of the Dock. Five seconds later AppKit logs `_kLSApplicationWouldBeTerminatedByTALKey=1`.
>
> Fix: `window.deminiaturize(nil)` + `makeKeyAndOrderFront(nil)` yourself, and call `ProcessInfo.disableAutomaticTermination("menu-bar agent")` at launch. A `MenuBarExtra` does not count as a window for TAL.

### Standalone Post 12 (Hosted XCTest vs live TCC)
> If you develop an Accessibility app and run `xcodebuild test` in the same DerivedData as the binary you're clicking:
>
> `tccd` will revoke you mid-session (`status: -67050`, CDHash `H"6eabac8a…"` vs `H"0c6a8eb0…"`), and `TEST_HOST` will spawn a second `Coffer.app` that flashes real `NSPanel` overlays onto your Dell (`1920×1080`, `wid=160828`).
>
> Guard overlay code with `ProcessInfo.environment["XCTestConfigurationFilePath"]`, and don't let tests overwrite the live Mach-O.

### Standalone Post 13 (Picker clicks must not dirty the draft)
> `hasUnsavedChanges = (draft != savedBaseline)` is a loaded gun.
>
> Our monitor strip flashed a live preview *and* stamped `draft.updatedAt = Date()` even when the clicked display was already the target. Switching workspaces then hit `"Unsaved changes in '…'"`.
>
> Guard `resolvedTargetDisplay != display` before mutating. Preview is not an edit.

### Standalone Post 14 (Don't raise a capture ceiling without new partitions)
> We capped screen-capture at 4 unique apps (`prefix(4)` + `default: grid2x2`). Raising the cap to 8 without new templates silently dropped apps 5–8 — every `count >= 4` still produced a 2×2.
>
> Fix: 5 = `0.34` main + 2×2, 6 = 3×2 (`0.33/0.34/0.33`), 7 = 3-top + 4-bottom, 8 = 4×2, all `LayoutValidator`-valid (`epsilon = 1e-6`; `0.33+0.33+0.33 = 0.99` is a reject). And add **Add Visible Windows**: fill empty zones of the *current* draft without replacing the partition. 9th app stays out (`com.apple.Music` in the test). Canvas editor remains uncapped.

### Standalone Post 15 (`.activateAllWindows` vs targeted `kAXRaiseAction`)
> Soft-focus after a layout apply looks like one line of Swift:
>
> `NSRunningApplication(pid)?.activate(options: [.activateAllWindows])`
>
> That flag is `SLSSetFrontProcessWithInfo(..., options=0x100 allWindows)` — process-wide. We placed iTerm2 `wid=138741` into its zone on `DELL P2419H (1)` (Space `8528`) and it also ordered the unplaced sibling `wid=138742` plus Terminal windows sitting on the Built-in Retina Space `1`. Dock then animated a Space transition (`managed_display_set_is_animating`).
>
> Raise the matched `AXUIElement` only: `app.activate()` (no `.activateAllWindows`), `kAXMainAttribute = true`, `AXUIElementPerformAction(..., kAXRaiseAction)`.



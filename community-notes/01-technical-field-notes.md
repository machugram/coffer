# Technical Field Notes — 18 Non-Obvious macOS WindowServer, Accessibility, Geometry, AirPlay, Performance & MCP Findings

**Project:** Tidy for macOS (Native Swift / SwiftUI Workspace Manager)  
**Test Hardware:** Apple M3 Pro · 3 Displays (`Built-in Retina XDR` `3024×1964` at `X = 0`, `DELL P2419H (1)` `1920×1080` at `X = -1920`, `DELL P2419H (2)` `1920×1080` at `X = -3840`)  
**Recovered via:** `/recover-community-findings`  
**Re-recovery audit (2026-11-07):** Mined `git log` commits `9358d1a…3db9803` plus the current session. Findings 1–15 verified against current code; Findings 16–18 recovered from multi-window repo-hint disambiguation (`172a0eb`), cold-start preflight (`c22efca`), 8-tool MCP stdio server + AirPlay TV projection (`b0be099` + `tidy_project_to_airplay_tv`), and layout editor `Delete`-key + gapless sibling-merge UX (`f99db9e`). Current suite: **38 tests, all passing**.

---

## Finding 1 — Minimum-Width Cascade Across Abutting Zones (OrbStack 600px vs. Obsidian)

### 1. The Naive Assumption
If you partition a `1920×1080` screen into a gapless 4-zone layout (`Left = 25%`, `Middle-Top = 40%`, `Middle-Bottom = 40%`, `Right = 35%`), you can compute each zone's pixel rectangle independently (`480px + 768px + 672px = 1920px`) and set each window's `kAXPositionAttribute` and `kAXSizeAttribute`.

### 2. What Actually Happened in the Wild
On `DELL P2419H (2)` (`X = -3840 .. -1920`), `CGWindowListCopyWindowInfo` reported after apply:
- **OrbStack (`dev.kdrag0n.MacVirt`, assigned to `Left` 25% = `480px`):** landed at `X = -3840, Y = -68, Width = 600, Height = 1050`
- **Obsidian (`md.obsidian`, assigned to `Zone 3` 40% = `768px`):** started at `X = -3360`, causing OrbStack (`-3840 .. -3240`) to overlap the left `120px` of Obsidian and Finder.

### 3. The Root Cause
Many macOS apps enforce a hard `NSWindow.minSize` (OrbStack enforces `minWidth = 600px`). When `kAXSizeAttribute` is given `width = 480`, macOS clamps the window to `width = 600` without returning an error—pushing its right edge `120px` past the `25%` zone boundary.

### 4. The Fix (`LayoutApplyCoordinator.swift` & `WindowManaging.swift`)
- Sort planned moves left-to-right (`targetFrame.minX`), then top-to-bottom (`targetFrame.minY`).
- After each `setWindowFrame`, read back the **actual** resulting `AX` frame (`readAXFrame`).
- If `actualFrame.maxX > adjustedTarget.maxX + 4`, record the clamped boundary shift (`plannedMaxX: -3360 → actualMaxX: -3240`) and automatically reflow all vertically overlapping right-hand neighbors (`Obsidian` and `Finder`) to start at `X = -3240` with `Width = 648px` (`600 + 648 + 672 = 1920px`, zero overlap).

---

## Finding 2 — Electron’s `"AXUnknown"` Subrole & Off-Screen `500×500` Helper Windows

### 1. The Naive Assumption
To avoid tiling floating palettes, system dialogs, or helper popovers, filter `kAXWindowsAttribute` for `kAXSubroleAttribute == kAXStandardWindowSubrole` (`"AXStandardWindow"`).

### 2. What Actually Happened in the Wild
Inspecting **Obsidian** (`PID 77216`) via `CGWindowListCopyWindowInfo([.optionAll])` and Accessibility revealed **14 layer-0 windows** owned by Obsidian:
- Twelve `1920×30` and `1512×33` titlebar/overlay strips across all 3 monitors
- One off-screen `500×500` window (`kCGWindowNumber = 147654`, `X = 0, Y = 482`, **no** `kCGWindowIsOnscreen` key)
- One real on-screen vault window (`kCGWindowNumber = 157377`, `kCGWindowIsOnscreen = 1`, `kAXSubroleAttribute = "AXUnknown"`)

Rejecting `"AXUnknown"` skipped Obsidian completely; accepting all windows without an on-screen check allowed the hidden `500×500` window to compete with the real vault window.

### 3. The Root Cause
Electron apps that draw custom frameless traffic lights (Obsidian, Cursor, VS Code) report `kAXSubroleAttribute = "AXUnknown"` on their main browser window, and frequently keep hidden off-screen renderer windows alive in `kAXWindowsAttribute`.

### 4. The Fix (`WindowManaging.swift`)
- Only disallow `kAXSystemDialogSubrole` and `kAXFloatingWindowSubrole` (do **not** disallow `"AXUnknown"`).
- Require `size.width >= 160 && size.height >= 140` (eliminating all `30px` and `33px` strips).
- Cross-check discovered `AXWindows` against `CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements])` (`kCGWindowLayer == 0`) so off-screen helper windows (`147654`) are filtered out whenever an on-screen window exists.

---

## Finding 3 — Safari’s `1920×90` Full-Screen Companion Window

### 1. The Naive Assumption
Every layer-0 `AXWindow` with `width >= 120` and `height >= 90` belongs to a user-visible document window.

### 2. What Actually Happened in the Wild
When Safari (`PID 55846`) was on `DELL P2419H (1)`, `CGWindowListCopyWindowInfo([.optionOnScreenOnly])` returned **two** layer-0 windows for Safari at the exact same origin (`X = -1920, Y = -98`):
1. `Width = 1920, Height = 90` (the macOS full-screen menu/toolbar companion window)
2. `Width = 1920, Height = 1080` (the actual Safari browser window)

Because `Height = 90` passed `guard size.height >= 90`, Tidy treated Safari as a 2-window ambiguous app and defaulted to leaving it unmoved (or targeting the `90pt` bar).

### 3. The Root Cause
macOS Full Screen splits the menu bar / toolbar chrome into a separate `90pt`-tall companion window at layer 0 on the full-screen Space.

### 4. The Fix (`WindowManaging.swift` & `LayoutApplyCoordinator.swift`)
- Raise `minimumControllableWindowHeight` to `140pt` (`160×140`).
- Pre-select the largest non-minimized window (`width * height`) by default when an app genuinely has multiple windows open.

---

## Finding 4 — Cross-Display Straddle Clamping (`pos → size → pos → size` + Settle Pass)

### 1. The Naive Assumption
Setting `kAXPositionAttribute` once followed by `kAXSizeAttribute` once will move and resize a window onto any monitor.

### 2. What Actually Happened in the Wild
Moving a `1920×1080` window from `DELL P2419H (1)` (`X = -1920 .. 0`) to the right-hand zone of `DELL P2419H (2)` (`X = -2592, Y = -68, Width = 672, Height = 1050`) left the window clamped or improperly sized across the display seam.

### 3. The Root Cause
When `position = (-2592, -68)` is applied while the window is still `1920px` wide, the window spans `X = -2592 .. -672`—meaning **65% of its area (`1248px`) still sits on `DELL P2419H (1)`**. macOS `WindowServer` evaluates display containment and backing-scale rules per call, clamping size or position until the window is fully inside the target display. Additionally, Electron/WebKit runloops sometimes coalesce rapid back-to-back `AX` writes.

### 4. The Fix (`WindowManaging.swift`)
- Apply the 4-step sequence **`position → size → position → size`**.
- Schedule a lightweight **`+75ms` verification pass** on `@MainActor` that reads back `readAXFrame(of: matchedAXWindow)` and re-applies the frame if `minX`, `minY`, `width`, or `height` drifted by `> 2pt`.

---

## Finding 5 — Minimized Windows in the Dock & Full-Screen Space Animation Windows

### 1. The Naive Assumption
1. You can filter windows against `CGWindowListCopyWindowInfo([.optionOnScreenOnly])`.
2. Setting `kAXMinimizedAttribute = kCFBooleanFalse` (or `"AXFullScreen" = kCFBooleanFalse`) lets you immediately set `kAXPositionAttribute` and `kAXSizeAttribute` on the next line.

### 2. What Actually Happened in the Wild
- Minimized windows were completely invisible to Tidy because `.optionOnScreenOnly` omits windows minimized to the Dock (and `makeDiscoveredWindow` originally rejected `kAXMinimizedAttribute == true`).
- When unminimized or exited from Full Screen, immediate `kAXPositionAttribute` / `kAXSizeAttribute` calls were swallowed during the macOS genie/scale Dock animation (`~0.35s`) or Space transition (`~0.70s`).

### 3. The Root Cause
While macOS animates a window out of the Dock or out of a Full Screen Space, `WindowServer` owns the window's transform and overwrites or ignores geometry mutations until the transition completes.

### 4. The Fix (`WindowManaging.swift`)
- Discover minimized windows (`isMinimized = true`) and exempt them from the `.optionOnScreenOnly` filter.
- In `unminimizeIfNeeded`: call `app.unhide()`, `app.activate(options: [.activateAllWindows])`, set `kAXMinimizedAttribute = kCFBooleanFalse`, and fire `kAXRaiseAction`.
- Schedule follow-up `applyFrameCrossDisplaySafe` passes at **`+0.20s`, `+0.45s`, `+0.75s`, and `+1.05s`** (and `+0.45s / +0.85s / +1.25s` for Full Screen exit) so the window snaps into its zone the moment the animation finishes.

---

## Finding 6 — Identical Dual Monitors & Dynamic OS Suffix Stripping on Hotplug

### 1. The Naive Assumption
`NSScreen.localizedName` is a stable display identifier while a monitor remains plugged in.

### 2. What Actually Happened in the Wild
With two identical Dell monitors connected, macOS named them:
- `DELL P2419H (1)` (`UUID: 487FAE61-4026-4900-86E1-46132EB0E29A`)
- `DELL P2419H (2)` (`UUID: CF29AB61-B24E-4325-B4B7-EBE55C08322C`)

When `DELL P2419H (2)` was unplugged, macOS immediately renamed the still-connected first monitor from **`"DELL P2419H (1)"` → `"DELL P2419H"`** (stripping `(1)` while keeping UUID `487FAE61-...`). Furthermore, without observing `NSApplication.didChangeScreenParametersNotification`, the dropdown kept showing the unplugged monitor.

### 3. The Root Cause
macOS dynamically appends `(1)`, `(2)` suffixes only while a name collision exists among active displays. Any `Equatable` struct or SwiftUI `Picker` that compares `localizedName` treats the renamed monitor as a brand-new screen.

### 4. The Fix (`AppState.swift` & `LayoutEditorViewModel.swift`)
- Subscribe to `NSApplication.didChangeScreenParametersNotification`.
- Match displays by hardware `CGDisplayCreateUUIDFromDisplayID` (`displayUUID`) first, and automatically update the layout's stored `DisplayReference.localizedName` when a sibling monitor is plugged or unplugged.

---

## Finding 7 — Negative-Origin Multi-Monitor Coordinate Flipping (`AppKit` vs. `AXUIElement`)

### 1. The Naive Assumption
`NSScreen.frame` and `NSScreen.visibleFrame` coordinates can be passed directly to `AXUIElement` or `NSPanel.setFrame`.

### 2. What Actually Happened in the Wild
On this 3-display setup, the external monitors sit to the left of the primary MacBook display (`X = -3840` and `X = -1920`) with different vertical offsets (`Y = -68` / `Y = -98` in `AX` coordinates).
- **AppKit (`NSScreen` / `NSPanel`)** uses a **bottom-left** origin relative to the primary screen's bottom-left corner `(0, 0)`.
- **Accessibility (`AXUIElement`) & CoreGraphics (`CGWindow`)** use a **top-left** origin relative to the primary screen's top-left corner `(0, 0)`, where `axY = primaryScreen.frame.height - screen.frame.origin.y - screen.frame.height`.

### 3. The Root Cause
Mixing AppKit and AX coordinates on secondary monitors with different heights (`1964px` Retina vs `1080px` Dell) shifts windows vertically by `primaryHeight - secondaryHeight`.

### 4. The Fix (`WindowManaging.swift` & `ScreenBlockerController.swift`)
- Store both `usableFrame` / `fullFrame` (converted to AX top-left coordinates via `primaryHeight - visible.origin.y - visible.height`) and `appKitFrame` (raw AppKit bottom-left coordinates) on `ConnectedDisplay`.
- Use `usableFrame` for all `AXUIElement` window moves and `appKitFrame` for positioning `NSPanel` Screen Blocking shields and live physical monitor zone overlays.

---

## Finding 8 — Ad-Hoc Code Signing (`-`) vs. macOS TCC CDHash Invalidation

### 1. The Naive Assumption
Once a user enables your app in **System Settings → Privacy & Security → Accessibility**, `AXIsProcessTrusted()` will stay `true` across local Xcode rebuilds.

### 2. What Actually Happened in the Wild
After recompiling `Tidy.app` with ad-hoc signing (`CODE_SIGN_IDENTITY = "-"`), **System Settings** still showed the **Tidy** toggle switched **ON**, yet `AXIsProcessTrusted()` returned `false`.

### 3. The Root Cause
Without a stable Apple Development / Developer ID certificate, macOS TCC binds the `kTCCServiceAccessibility` record for `app.tidy.macos` to the exact Mach-O **CDHash** of the binary that was active when the user flipped the switch. Every ad-hoc recompile produces a new CDHash, silently invalidating trust while leaving the old toggle visible in System Settings.

### 4. The Fix (`AppState.swift` & `AccessibilityPermissionBannerView.swift`)
- Added a 1-click **Reset & Re-Add** action that runs `/usr/bin/tccutil reset Accessibility app.tidy.macos` and immediately triggers `AXIsProcessTrustedWithOptions`.
- Added a lightweight 1-second permission watcher that runs **only while `isAccessibilityTrusted == false`** and invalidates the instant permission is granted.

---

## Finding 9 — The 6.0-Second `AXUIElement` IPC Timeout Trap & 92% IPC Reduction via Bundle-Scoped Enumeration

### 1. The Naive Assumption
When applying a saved layout, enumerate `NSWorkspace.shared.runningApplications`, create an `AXUIElementCreateApplication(pid)` handle for each regular app, and query `kAXWindowsAttribute` to find matching windows.

### 2. What Actually Happened in the Wild
1. On a typical developer Mac with `25–35` regular apps running, a 2-app or 4-app layout apply was making cross-process Mach IPC Accessibility calls (`kAXWindowsAttribute`, `kAXFocusedWindowAttribute`, `kAXMainWindowAttribute`, `kAXPositionAttribute`, `kAXSizeAttribute`, `kAXTitleAttribute`) to **all 25+ apps** twice (once for preflight and once before execution = `50` app inspections).
2. Worse: the default macOS `AXUIElement` Mach messaging timeout is **6.0 seconds** per attribute call. If *any* unrelated background app (even one not in the layout!) is paused in `lldb` or beachballing, `enumerateEligibleWindows()` freezes the window manager's main thread for 6.0 seconds.

### 3. The Root Cause
`AXUIElementCopyAttributeValue` performs synchronous cross-process IPC to the target application's main runloop. Querying unassigned apps wastes 85–92% of IPC calls and exposes the caller to any hung process on the system.

### 4. The Fix (`WindowManaging.swift` & `LayoutApplyCoordinator.swift`)
- Pass `bundleIdentifiers: Set<String>?` into `enumerateEligibleWindows(bundleIdentifiers:)` during preflight, apply, and undo so `NSWorkspace.shared.runningApplications` is filtered in-process **before** creating any `AXUIElement` handle (reducing scanned apps from `50` to `4` for a 2-app layout — a **92% IPC reduction**).
- Call `AXUIElementSetMessagingTimeout(appElement, 0.20)` (`200ms` max timeout vs. `6.0s` default) on every `AXUIElement` application handle so a hung app can never stall Tidy.

---

## Finding 10 — Memory-Mapped 64-Bit FNV-1a File Stamps vs. Retaining Full JSON Buffers

### 1. The Naive Assumption
To detect whether a user edited `~/.config/tidy/` externally in their dotfiles editor, store a `DiskSignature` dictionary of `[String: Data]` and compare `Data(contentsOf: url)` on app activation.

### 2. What Actually Happened in the Wild
Storing `[String: Data]` in `lastObservedSignature` retained duplicate heap copies of every layout file's raw JSON bytes for the lifetime of the app and allocated fresh heap `Data` buffers on every activation check.

### 3. The Root Cause
Full-buffer equality (`Data == Data`) requires keeping the entire previous file payload resident in memory purely for change detection.

### 4. The Fix (`TidyConfigStore.swift`)
- Replaced `[String: Data]` with a 16-byte `FileStamp(byteCount: Int, fnv1a64: UInt64)` computed over `Data(contentsOf: url, options: .mappedIfSafe)`—shrinking persistent signature memory to **16 bytes per file** while still detecting single-character hand-edits deterministically.

---

## Finding 11 — Why CRUD-Style MCP Tools Fail for Desktop Window Management (Intent + Anchor Tethering vs. Coordinate Math)

### 1. The Naive Assumption
To expose a desktop app or window manager over the Model Context Protocol (MCP), mirror its internal CRUD operations as tools: `list_layouts`, `apply_layout(id)`, `create_layout(zones: [{x, y, width, height}])`, `undo()`.

### 2. What Actually Happened in the Wild
When an AI coding agent (Cursor, Claude Code) is mid-task—for example, launching iOS Simulator (`com.apple.iphonesimulator`) or Safari to verify a UI change—it does **not** know:
1. Which of the user's 3 monitors (`X = -3840`, `X = -1920`, `X = 0`) currently holds the active `Cursor` window,
2. Whether `Simulator` is minimized in the Dock (`isMinimized == true`), or
3. How to compute normalized gapless coordinates that won't disturb the user's other two monitors.

Giving an LLM raw CRUD/coordinate tools forces it to guess rectangle math or overwrite saved user layouts.

### 3. The Root Cause
LLMs reason in **task intent and relative spatial relationships** (*"put Simulator beside my active editor during this test, then put everything back"*), whereas GUI models are keyed by static layout IDs and `[0, 1]` coordinate grids.

### 4. The Fix (`Tidy/Core/MCP/TidyMCPTools.swift`, `TidyURLCommandRouter.swift`, `scripts/tidy-mcp` — commit `b0be099`)
Replaced raw CRUD wrappers with topology-aware, intent-driven primitives across all 7 `TidyMCPTool` cases in `TidyMCPDispatcher`, wired via `tidy://mcp/...` URLs and exposed over JSON-RPC 2.0 stdio (`protocolVersion: "2024-11-05"`) in `scripts/tidy-mcp`:
- `tidy_inspect_desktop_topology()` — returns the left-to-right physical monitor map (`orderLeftToRight`, `displayUUID`, `originX/Y`, `visibleApps` per monitor) plus `minimizedAppsInDock`.
- `tidy_tether_companion_window(anchorApp, companionApp, companionOnRight, companionRatio)` — locates the monitor holding `anchorApp` (`Cursor`), gives it `65%` (`983×957` on the `1512×957` usable Retina frame), unminimizes `companionApp` (`Simulator`) from the Dock into the right `35%` (`529×957`), and leaves all other monitors untouched. Verified in `testMCPDispatcherInspectsTopologyTethersCompanionAndRestoresCheckpoint`: `cursor-1 → (0, 25, 983×957)`, `sim-1 → (983, 25, 529×957)`, restore returns both to `(100, 100, 1200×800)` / `(200, 200, 400×800)`.
- `tidy_stage_task_workspace(taskName, apps[], onScreen?, primaryRatio?)` — synthesizes a validated gapless partition for 1–4 apps with zero coordinate math from the LLM.
- `tidy_diagnose_layout_fit(layout, profile)` — checks assigned apps against the target monitor's usable width and known `NSWindow.minSize` limits (`OrbStack = 600px`, `Xcode = 640px`, `Cursor = 500px`), catching a `25%` (`480px`) zone on a `1920px` display before apply and returning `recommendedNormalizedWidth = 0.32` (verified in `testMCPDiagnoseLayoutFitAndSnapshotAndCodify`).
- `tidy_focus_session(keepVisibleApps[], shieldOtherDisplays)` — stages apps and raises `ScreenBlockerController` privacy shields before browser recordings or screen shares.
- `tidy_snapshot_and_codify(name, profile)` — captures live on-screen windows via `ScreenArrangementCapture`, validates the gapless partition, and writes `~/.config/tidy/layouts/<slug>.json`.
- `tidy_restore_checkpoint()` — clears shields and restores exact pre-task window frames (`cursor-1`, `sim-1`) in one call.

---

## Finding 12 — A Multi-Monitor Apply That Undoes One Screen at a Time Is Not Undo

### 1. The Naive Assumption
A workspace spanning two monitors is just a loop: `for layout in perScreenLayouts { apply(layout) }`. Each apply already captures a `LayoutUndoTransaction`, so Undo is handled.

### 2. What Actually Happened in the Wild
Each `executeConfirmedPlan` returns its *own* undo transaction, and `AppState` stores exactly one (`lastUndoTransaction`). In a naive loop, screen 2's transaction overwrites screen 1's. One click of Undo would restore only the last monitor and strand the first — on a 2-screen rig, half your windows stay tiled. The spanning test rig makes it concrete: Safari `600×500` at `(50, 50)` on the `1512×957` built-in usable frame and Obsidian `800×600` at `(1600, 100)` on a `3440×1415` ultrawide at `X = 1512` must *both* come back, or the feature is a trap.

### 3. The Root Cause
Undo is a transaction over *window frames*, not over layouts. Composition happens at the `LayoutApplyExecutionReport` level, so prior-frame state has to be merged there — deduplicated by `window.id`, because a window reachable from two expanded screen slices must be restored once, to its original frame, not twice to an intermediate one.

### 4. The Fix (`LayoutApplyCoordinator.swift` — `executeSpanningLayouts`, commit `fa5c6d7`)
- Expand `secondaryScreenSlices` into synthetic per-screen `SavedLayout`s and run the normal preflight/execute path per screen (no second apply engine).
- Merge every report's `undoTransaction.priorWindows` into one `combinedPriorWindows`, skipping any `window.id` already captured.
- Return a single `LayoutUndoTransaction` for the whole span; `nil` only when nothing moved.
- Verified by `testSpanningWorkspaceAppliesAcrossMultipleMonitorsAndUndoesAllInOneCall`: apply moves `saf-1 → (0, 25, 756×957)` and `obs-1 → (1512, 0, 3440×1415)`; one `undoLastLayoutApplication()` restores both (`restoredCount == 2`).

---

## Finding 13 — "Breathing Gaps" Will Eat Your Gapless Invariant If You Store Them

### 1. The Naive Assumption
Users want a few points of air between tiled windows. Two obvious implementations: (a) shrink every stored zone rect by the gap, or (b) inset every projected window frame by `gap` on all four sides at apply time.

### 2. What Actually Happened in the Wild
(a) breaks the core invariant: shrunk zones no longer cover `[0, 1] × [0, 1]`, so `LayoutValidator.validateFullCoverage` (induced-grid midpoint proof, Finding: §7.1 of the playbook) rejects every gapped layout on save *and* on disk load. (b) double-counts every interior boundary: two abutting windows each inset by `10pt` produce a `20pt` gutter inside but only `10pt` at the screen edge — visibly uneven. It also double-shrinks: a `500pt` zone loses `20pt`, not `10pt`.

### 3. The Root Cause
The gap is a *presentation* property of a projected frame, not a property of the partition. The partition must stay at 100.0% coverage so validation, capture-snapping, and cross-resolution projection stay exact; spacing can only exist in point space, after `NormalizedRect → CGRect` projection onto a concrete `usableFrame`.

### 4. The Fix (`WindowManaging.swift` — `DisplayGeometry.screenRect(for:in:gapPoints:)`, commit `9082f31`)
- Zones on disk stay gapless; `SavedLayout.windowGapPoints` (clamped `0…24`) is applied only during projection.
- Per edge: if the zone touches the display boundary (`minX <= 1e-3` / `maxX >= 1 - 1e-3`), inset the full `gap`; on interior edges inset `gap * 0.5`, so two neighbours sum to exactly one gutter.
- Verified by `testWindowGapPointsAppliesUniformOuterMarginsAndInnerGutter` on a `1000×800` usable frame with `gapPoints: 10`: left half → `(10, 10, 485×780)`, right half → `(505, 10, 485×780)`, interior gutter `505 - 495 = 10pt` — identical to the outer margin.

---

## Finding 14 — Zero-Polling Focus Mode & Overnight Time-Window Sync (`open -g` + Midnight Wrap-Around)

### 1. The Naive Assumption
To sync workspaces with time of day or macOS Focus Modes (`Work`, `Deep Work`, `Do Not Disturb`):
1. Run a background `Timer` polling the clock and Focus state.
2. Check time windows with `hour >= startHour && hour < endHour`.
3. Trigger URL-scheme automations from CLI/Shortcuts with `open "tidy://focus?mode=work"`.

### 2. What Actually Happened in the Wild
1. **Background timers violate the 0%-idle-CPU guarantee** and risk rearranging windows mid-keystroke when the clock strikes `17:00:00`.
2. **Overnight coding windows (`21:00–03:00`) fail `hour >= start && hour < end`:** when `startHour = 21` and `endHour = 3` (`start > end`), `hour >= 21 && hour < 3` is mathematically impossible (`false` for all 24 hours).
3. **`open "tidy://..."` without `-g` steals focus:** invoking a custom URL scheme from macOS Shortcuts or a terminal script activates the URL handler app by default, pulling focus away from the user's active editor right as `focusedEligibleWindow()` or soft-focus runs.

### 3. The Root Cause
Time intervals on `0...23` form a modular ring ($\mathbb{Z}_{24}$), not a linear interval, whenever `startHour > endHour`. And LaunchServices activates URL-scheme target apps unless `NSWorkspace.OpenConfiguration.activates = false` (or `open -g` / `--background`) is specified.

### 4. The Fix (`LayoutModels.swift`, `TidyURLCommandRouter.swift`, `scripts/tidy` — commit `2431bbc`)
- **Modular hour matching (`FocusScheduleRule.matchesHour`):**
  - If `start < end`: `hour >= start && hour < end` (e.g., `09:00–17:00`).
  - If `start > end`: `hour >= start || hour < end` (e.g., `21:00–03:00` matches `23` and `1`, verified in `testFocusModeAndTimeScheduleRecommendAndTriggerLayoutWithAutoProfileSwitch`).
- **On-demand recommendation + event-driven Shortcuts hook:**
  - Opening the menu bar evaluates `recommendedLayout(forHour:focusMode:)` on demand (`0%` idle polling) and badges the matching workspace `RECOMMENDED NOW`.
  - macOS **Shortcuts → Personal Automation → When Focus Mode turns on** calls `open -g "tidy://focus?mode=work"` (`scripts/tidy focus work`), dispatching `TidyURLCommandRouter` in the background (`-g`) so Tidy switches `Regular ↔ Work` setup profiles, tiles windows, and raises Screen Blocking shields without stealing focus.

---

## Finding 15 — Why `.activateAllWindows` Breaks Multi-Monitor & Multi-Window Soft Focus (`SLSSetFrontProcessWithInfo` vs. Targeted `kAXRaiseAction`)

### 1. The Naive Assumption
After moving a layout's matched windows into their zones, bring each moved app forward with `NSRunningApplication(processIdentifier: pid)?.activate(options: [.activateAllWindows])`.

### 2. What Actually Happened in the Wild
During live testing of layout `"trial"` on `DELL P2419H (1)` (Space `8528`), Tidy moved `iTerm2` (`wid=138741` → `(-1920, -68, 1248×525)`), `Terminal` (`wid=138793` → `(-1920, 457, 1245×519)`), and `Notes` (`wid=148039` → `(-672, -68, 672×1050)`). Immediately afterward (`03:59:05.475`–`03:59:10.051`), `WindowServer` logged `SLSSetFrontProcessWithInfo(..., options=0x100 allWindows)`:
1. `iTerm2` had an unplaced second window `wid=138742` (`700×525` at `(-1920, -68)`) and `Terminal` had 3 unplaced windows (`wid=137720`, `wid=107659`, `wid=92767` at `(64, 396)` / `(34, 337)` on the Built-in Retina Display Space `1`). `.activateAllWindows` ordered **every** sibling window of those processes to the front across all displays.
2. Calling `.activateAllWindows` across multiple multi-Space apps triggered a `Dock` Space transition animation (`Tracking override 'managed_display_set_is_animating' set by com.apple.dock`).

### 3. The Root Cause
`NSApplication.ActivationOptions.activateAllWindows` (`0x100 allWindows`) is process-wide, not window-scoped: `WindowServer` raises the entire window group of the PID across all Spaces and monitors.

### 4. The Fix (`WindowManaging.swift`, `LayoutApplyCoordinator.swift` — branch `fix/soft-focus-targeted-window-raise`)
- Added `WindowManaging.raiseWindowToFront(_ window: DiscoveredWindow)`.
- Activate the process **without** `.activateAllWindows` (`app.activate()`), resolve the specific `AXUIElement` for the moved `DiscoveredWindow`, set `kAXMainAttribute = kCFBooleanTrue`, and fire `AXUIElementPerformAction(matchedAXWindow, kAXRaiseAction as CFString)` on **only that window**.
- Verified by `testSoftFocusRaisesOnlyMatchedZoneWindowsWithoutOrderingUnplacedSiblingWindows`.

---

## Finding 16 — Same-App Multi-Window Disambiguation Without Collisions (`claimedWindowIDs` + `windowTitleHint`)

### 1. The Naive Assumption
1. In a saved workspace, `bundleIdentifier → zoneID` is a 1-to-1 mapping (`LayoutValidator` rejects duplicate `bundleIdentifier`s).
2. If you relax validation so `Cursor` (`com.todesktop.230313mzl4w4u92`) can be assigned to both `zone-left` and `zone-right`, each zone can independently filter `allWindows` by `bundleIdentifier` (and optional title substring) to pick its window.

### 2. What Actually Happened in the Wild
Engineers routinely keep two `Cursor` windows (`door` and `payments-api`) or two `Terminal` windows open side-by-side. When matching zones independently without cross-zone state:
- If two zones share a bundle ID and one has a broader hint (or falls back to `preferredPrimaryWindow`), both zones can select the **exact same `DiscoveredWindow.id`** (`"cursor-door"`, `1200×800`), moving `"cursor-door"` twice (first to `X = 0`, then overwriting it to `X = 756`) while leaving `"cursor-payments"` completely unmoved.
- Conversely, if `LayoutValidator` blindly drops duplicate-bundle checks, assigning `Safari` twice with no `windowTitleHint` silently creates an unresolvable ambiguity on disk.

### 3. The Root Cause
Multi-window zone assignment is a **stateful bipartite matching problem**:
1. Schema invariant: a `bundleIdentifier` may appear in `assignments` more than once **if and only if** every assignment for that bundle has a non-empty, case-insensitively unique `windowTitleHint`.
2. Runtime invariant: once a `DiscoveredWindow.id` is matched or pre-selected for an earlier zone, it must be removed from the candidate pool (`claimedWindowIDs`) for all subsequent zones in the preflight plan.

### 4. The Fix (`LayoutValidator.swift`, `ZonePartitionEngine.swift`, `LayoutApplyCoordinator.swift` — commit `172a0eb`)
- In `LayoutValidator.validateAssignments`, group assignments by `bundleIdentifier.lowercased()`. When `group.count > 1`, require each item to have a non-empty `windowTitleHint` that is unique in `seenHints` (throwing `.duplicateAppAssignment` if two zones both specify `"door"` and `"DOOR"`).
- In `LayoutApplyCoordinator.buildPreflightPlan`, track `var claimedWindowIDs = Set<String>()` across zones, filtering `appWindows` to `!claimedWindowIDs.contains($0.id)` and matching `disambiguationLabel.localizedCaseInsensitiveContains(hint)`.
- Verified by `testMultiWindowRepoTitleHintMatchesDistinctWindowsOfSameAppAcrossZones`: with 3 open Cursor windows (`cursor-payments`, `cursor-door`, `cursor-scratch`), `cursor-door` moves to `(0, 25, 756×957)`, `cursor-payments` moves to `(756, 25, 756×957)`, and `cursor-scratch` (`900×700`) is left untouched (`nil`).

---

## Finding 17 — Why `SwiftUI.onDeleteCommand` Fails in a macOS Canvas Editor (`NSText` First Responder + Split-Sibling Geometry)

### 1. The Naive Assumption
1. Attaching `.onDeleteCommand { editor.removeSelectedZone() }` to `LayoutEditorView` lets users click a zone on the canvas and press `Delete` (`⌫`) to delete it.
2. In `ZonePartitionEngine.tryExpandNeighbors(toFill:in:)`, checking sides in fixed order `[.left, .right, .top, .bottom]` and picking the first side where neighbors cover the removed zone's span (`abs(coveredSpan - requiredSpan) <= 1e-3`) always merges the right neighbor.

### 2. What Actually Happened in the Wild
1. **First-responder capture & `.function` modifier flag:** When the Layout Editor window opens, AppKit automatically makes the first `NSTextField` (`"Workspace name"`) the window's `firstResponder` (attaching the window's shared `NSText` field editor). Clicking a SwiftUI `.buttonStyle(.plain)` zone card updates `selectedZoneID` in `@Observable` state, but **never resigns `firstResponder` from the `NSTextField`**—so pressing `⌫` deletes characters in the workspace name or beeps! Even after resigning focus, `.onDeleteCommand` does not fire on bare `keyCode == 51` (`⌫`) or `keyCode == 117` (`⌦`, which macOS tags with `NSEvent.ModifierFlags.function`) when no focusable list/table view owns focus.
2. **Fixed-order `[.left, .right, .top, .bottom]` merge asymmetry:** In a `2×2` grid (`zone-1` `0..0.5 × 0..0.5`, `zone-2` `0.5..1.0 × 0..0.5`, `zone-3` `0..0.5 × 0.5..1.0`, `zone-4` `0.5..1.0 × 0.5..1.0`), split `zone-2` vertically into left half `zone-2` (`0.5..0.75 × 0..0.5`) and right half `zone-5` (`0.75..1.0 × 0..0.5`). Now delete `zone-2` (`0.5..0.75 × 0..0.5`). Because `.left` was checked before `.right`, `tryExpandNeighbors` saw that `zone-1` (`0..0.5 × 0..0.5`) *also* shared the exact vertical span `0..0.5` on `.left`! It expanded `zone-1` across the midline to `width = 0.75` (leaving a jagged `0.75 / 0.25` top row over a `0.50 / 0.50` bottom row with **3 interior dividers**) instead of healing `zone-2` back into its direct split sibling `zone-5` (`0.5..1.0 × 0..0.5`, **2 interior dividers**).
3. **5-zone pinwheel deadlock:** In a non-guillotine pinwheel layout (center `0.3..0.7 × 0.3..0.7` surrounded by 4 overhanging zones of span `0.7`), *no* side has `coveredSpan == 0.4`, so exact-span removal failed completely.

### 3. The Root Cause
1. In AppKit/SwiftUI, `.plain` buttons do not claim key focus (`canBecomeKeyView == false`), leaving any previously focused `NSText` field editor active. And macOS hardware Forward Delete (`keyCode == 117`) sets `.function` in `event.modifierFlags`, which breaks naive `event.modifierFlags.isEmpty` checks.
2. In a rectilinear partition, a split sub-zone bordering an existing grid line has **two** valid exact-span single neighbors: the neighbor across the main grid line (`.left`, which shifts the grid line and preserves the extra split boundary) and its direct split sibling (`.right`, which eliminates the split boundary and reduces `countDistinctInteriorBoundaries`).

### 4. The Fix (`LayoutEditorView.swift`, `LayoutEditorViewModel.swift`, `ZonePartitionEngine.swift` — commit `f99db9e`)
- **Keyboard monitor & focus hygiene:** Installed a window-scoped `NSEvent.addLocalMonitorForEvents(matching: .keyDown)` that checks `!(window.firstResponder is NSText)` and `!isAnyModalOrPopoverPresented`, filters modifiers with `modifierFlags.intersection([.command, .option, .control, .shift])` (ignoring `.function` on `keyCode == 117`), and resigns `NSText` focus (`window.makeFirstResponder(nil)`) on initial `.onAppear`, canvas zone clicks, toolbar actions, `Return`, or `Esc` (`keyCode == 53`).
- **Topology-aware neighbor ranking + pinwheel fallback:** In `ZonePartitionEngine.tryExpandNeighbors`, score all valid exact-span candidates by `(neighborCount, countDistinctInteriorBoundaries(in: candidate))` so a direct split sibling that eliminates an interior divider (`2` dividers vs. `3`) always wins; if no exact-span candidate exists (pinwheel), fall back to expanding an overhanging neighbor while trimming the perpendicular neighbor overlapping the overhang.
- **Sequential `⌫` selection transfer:** After deleting a zone with center `(centerX, centerY)`, automatically select whichever remaining zone now covers `(centerX, centerY)` so pressing `⌫` repeatedly collapses zones down to 1 in a fluid sequence.
- Verified by `testDeleteKeyCommandInLayoutEditorDeletesSelectedZoneAndSelectsExpandingNeighbor`, `testDeleteKeyCommandRespectsTextFieldEditingAndModalState`, and `testRemoveZonePrefersDirectSplitSiblingAndHandlesPinwheelOverhang`.

---

## Finding 18 — Wireless AirPlay / Apple TV Virtual Displays: Ephemeral Session UUIDs, Dynamic Stream Resolution Negotiation (`720p` ↔ `1080p`), & MCP TV Projection (`tidy_project_to_airplay_tv`)

### 1. The Naive Assumption
1. A saved workspace bound to an external monitor by hardware `CGDisplayCreateUUIDFromDisplayID` (Tier 1) or exact `localizedName + pixelWidth + pixelHeight + scaleFactor` (Tier 2) will reconnect cleanly to an Apple TV, AirPlay 2 Smart TV, or Sidecar iPad.
2. All Apple wireless Continuity features (AirPlay Extended Display, AirPlay Mirroring, In-App AirPlay Video, and Universal Control) expose an `NSScreen` that a window manager can tile.

### 2. What Actually Happened in the Wild
1. **Ephemeral session UUIDs & dynamic Wi-Fi stream resolution (`1080p` → `720p`):** When you connect to `"Living Room Apple TV"` in **Use as Separate Display** mode, `WindowServer` mounts a virtual framebuffer in `NSScreen.screens`. However, across Wi-Fi reconnects (or when toggling *"Optimize for Apple TV"* vs. *"Optimize for Mac"*, or when Wi-Fi congestion drops the stream from `1920×1080` to `1280×720`), macOS can assign a fresh session `displayUUID` (`"airplay-session-2"`) *and* change `pixelWidth × pixelHeight` (`1920×1080` → `1280×720`). Strict UUID or exact-resolution matching rejects the TV as "disconnected" even though `"Living Room Apple TV"` is active right in front of the user!
2. **Compressed Wi-Fi framebuffer latency (`~30–60ms`):** Over Wi-Fi AirPlay, virtual display mode commits and cross-display `AXUIElement` frame updates can lag behind local DisplayPort monitors by 1–3 frames, occasionally outlasting a single `+75ms` verification check.
3. **Why Universal Control & In-App Video AirPlay cannot be tiled:**
   - **AirPlay Extended Display ("Use as Separate Display"):** Mounts a real virtual `NSScreen` in `WindowServer` → **Full support** (tiling, live zone overlay, and `NSPanel` privacy shields).
   - **AirPlay Mirroring ("Mirror Built-in Display"):** Often shifts a `16:10` MacBook (`1512×982pt`) to `16:9` (`1920×1080pt`) → **Full support** because Tidy projects normalized `[0, 1] × [0, 1]` zones rather than hardcoded pixel coordinates.
   - **In-App Video AirPlay / Single-Window Share:** Streams a single media buffer over the network without creating an `NSScreen`.
   - **Universal Control:** Forwards HID mouse/keyboard events to a separate `iPadOS` or `macOS` kernel (requires Sidecar *"Extend Display"* to act as a Mac `NSScreen`).

### 3. The Root Cause
Unlike wired DisplayPort/HDMI monitors with a static hardware EDID burned into the panel controller, AirPlay and Sidecar displays are network-negotiated virtual framebuffers whose session UUID and pixel dimensions vary dynamically with Wi-Fi quality and scaling mode.

### 4. The Fix (`LayoutModels.swift`, `WindowManaging.swift`, `TidyMCPTools.swift`, `TidyURLCommandRouter.swift`, `scripts/tidy-mcp`)
- **Wireless display detection & Tier 2b stream-resolution-tolerant matching:** Added `DisplayReference.isAirPlayOrWireless` and a Tier 2b wireless matcher in `DisplayGeometry.matchDisplay` that resolves AirPlay / Apple TV / Sidecar displays by `localizedName` (or single active wireless receiver) even when `displayUUID` and negotiated stream resolution (`1920×1080` ↔ `1280×720`) change across sessions, automatically projecting normalized `[0, 1]` zones onto the current stream dimensions.
- **Dual `+75ms` and `+180ms` settle passes:** Added a second `+180ms` post-move verification pass in `AccessibilityWindowAdapter.setWindowFrame` to absorb `30–60ms` Wi-Fi framebuffer latency.
- **8th MCP primitive (`tidy_project_to_airplay_tv` / `tidy://mcp/airplay`):** Exposed a dedicated MCP tool so AI coding agents (Cursor, Claude Code) can inspect `isAirPlayOrWireless` in `tidy_inspect_desktop_topology()` and beam 1–4 apps (Safari preview, iOS Simulator, observability dashboards, or terminal logs) onto a living-room or conference-room TV over AirPlay (`X = 1512, 640×720` each) while leaving `Cursor` untouched on the primary Mac display—and pull everything back to the Mac in one call with `tidy_restore_checkpoint()`.
- Verified by `testAirPlayTVDisplayResolutionAdaptationAndMCPProjectToAirPlayTV`.


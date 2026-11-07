# Technical Field Notes — 14 Non-Obvious macOS WindowServer, Accessibility, Performance & MCP Findings

**Project:** Tidy for macOS (Native Swift / SwiftUI Workspace Manager)  
**Test Hardware:** Apple M3 Pro · 3 Displays (`Built-in Retina XDR` `3024×1964` at `X = 0`, `DELL P2419H (1)` `1920×1080` at `X = -1920`, `DELL P2419H (2)` `1920×1080` at `X = -3840`)  
**Recovered via:** `/recover-community-findings`  
**Re-recovery audit (2026-11-07):** Mined `git log` commits `9358d1a…112ff0e` plus the current session. Findings 1–11 re-verified against current code; Findings 12–13 are new since the first recovery. Discarded as low-signal: drag-to-swap/rotate assignments, real `NSWorkspace` app icons, guided-setup UI, and the `tidy://` CLI itself (useful features, no naive-vs-real surprise). Current suite: **29 tests, all passing**.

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

### 4. The Fix (`Tidy/Core/MCP/TidyMCPTools.swift`)
Replaced raw CRUD wrappers with topology-aware, intent-driven primitives. `TidyMCPTool` defines a 7-tool surface; `TidyMCPDispatcher` currently implements the five below (the enum also declares `tidy_diagnose_layout_fit` and `tidy_snapshot_and_codify` with summaries — no dispatcher methods yet, so we don't claim them as shipped):
- `tidy_inspect_desktop_topology()` — returns the left-to-right physical monitor map (`orderLeftToRight`, `displayUUID`, `originX/Y`, `visibleApps` per monitor) plus `minimizedAppsInDock`.
- `tidy_tether_companion_window(anchorApp, companionApp, companionOnRight, companionRatio)` — locates the monitor holding `anchorApp` (`Cursor`), gives it `65%` (`983×957` on the `1512×957` usable Retina frame), unminimizes `companionApp` (`Simulator`) from the Dock into the right `35%` (`529×957`), and leaves all other monitors untouched. Verified in `testMCPDispatcherInspectsTopologyTethersCompanionAndRestoresCheckpoint`: `cursor-1 → (0, 25, 983×957)`, `sim-1 → (983, 25, 529×957)`, restore returns both to `(100, 100, 1200×800)` / `(200, 200, 400×800)`.
- `tidy_stage_task_workspace(taskName, apps[], onScreen?, primaryRatio?)` — synthesizes a validated gapless partition for 1–4 apps with zero coordinate math from the LLM.
- `tidy_focus_session(keepVisibleApps[], shieldOtherDisplays)` — stages apps and raises `ScreenBlockerController` privacy shields before browser recordings or screen shares.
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




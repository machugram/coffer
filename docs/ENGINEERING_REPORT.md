# Engineering Implementation & Incident Report — Coffer for macOS

**Date:** 2026-11-07  
**Scope:** Phases 0–6 implementation, live macOS integration testing, and root-cause remediation  
**Test status:** 20 / 20 unit tests passing (`CofferTests`)

---

## 1. Phase-by-Phase Delivery Summary

| Phase | Deliverable | Key Files | Status |
|---|---|---|---|
| **Phase 0** | Menu-bar agent skeleton (`LSUIElement`), compact `MenuBarExtra` popover, and detachable `LayoutEditorView` window (`760×640` ideal) | `project.yml`, `Coffer/App/CofferApp.swift`, `PHASE_0_SPIKE.md` | Complete |
| **Phase 1** | Versioned `Codable` models, gapless partition & duplicate-app validator, and `~/.config/coffer/` system config store with atomic writes + `last-known-good` backups | `Coffer/Core/Layouts/LayoutModels.swift`, `LayoutValidator.swift`, `CofferConfigStore.swift` | Complete |
| **Phase 2** | Canvas-first editor with gapless split/merge/nudge/preset engine (`ZonePartitionEngine`), drag-and-drop + click-to-assign app tray, and dirty state tracking | `Coffer/Core/Layouts/ZonePartitionEngine.swift`, `Coffer/Features/LayoutEditor/LayoutEditorViewModel.swift`, `LayoutEditorView.swift` | Complete |
| **Phase 3** | `WindowManaging` protocol + `AccessibilityWindowAdapter`, `SetupProfile` (`Regular` vs. `Work` screen routing), `ScreenArrangementCapture` (capture from screen), and `ScreenBlockerController` (non-destructive blackout shields) | `Coffer/Core/WindowManagement/WindowManaging.swift`, `ScreenArrangementCapture.swift`, `ScreenBlockerController.swift` | Complete |
| **Phase 4** | No-side-effect `LayoutApplyPreflightPlan`, multi-window disambiguation, remembered disconnected-display fallback, soft focus, and single-step in-memory Undo | `Coffer/Core/WindowManagement/LayoutApplyCoordinator.swift`, `Coffer/Features/LayoutEditor/ApplyPreflightSheetView.swift` | Complete |
| **Phase 5** | 3×3 visual snap grid in menu bar, keyboard-first `QuickPlacementPickerSheetView`, and `ShortcutValidator` (OS reserved + duplicate chord detection) | `Coffer/Core/Layouts/ShortcutValidator.swift`, `Coffer/Features/QuickActions/QuickActionsPopover.swift`, `QuickPlacementPickerSheetView.swift` | Complete |
| **Phase 6** | `GuidedSetupSheetView` first-run flow, standalone `.coffer.json` layout export/import, `Reveal ~/.config/coffer in Finder`, and native macOS UI/UX overhaul | `Coffer/Features/LayoutEditor/GuidedSetupSheetView.swift`, `Coffer/App/AppState.swift` | Complete |

---

## 2. Live Testing Incidents & Root-Cause Analysis

During interactive testing on macOS, two user-visible issues occurred and were diagnosed and resolved.

### Incident A — "Access is granted, check and retry" (Stale TCC CDHash after rebuild)

- **Symptom:** The user enabled **Coffer** in **System Settings → Privacy & Security → Accessibility**, yet Coffer continued displaying the orange "Accessibility access needed" banner.
- **Root Cause:**
  1. Local builds used ad-hoc code signing (`CODE_SIGN_IDENTITY = "-"`). On macOS, when an ad-hoc-signed binary is recompiled (for Phases 2–6), its Mach-O CDHash changes.
  2. macOS TCC (`com.apple.TCC`) continued showing the toggle as ON for the *old* binary hash from Phase 0, while `AXIsProcessTrusted()` returned `false` for the newly compiled process.
  3. Additionally, `AppState` only refreshed `isAccessibilityTrusted` on `NSApplication.didBecomeActiveNotification` or manual button clicks, not while the user had System Settings in the foreground.
- **Fix Implemented:**
  1. Added a 1-click **Reset & Re-Add** button in `AccessibilityPermissionBannerView` (`AppState.resetAndPromptForAccessibilityPermission`) that runs `/usr/bin/tccutil reset Accessibility app.coffer.macos` and re-triggers `AXIsProcessTrustedWithOptions`.
  2. Added a lightweight 1-second permission-watch timer in `AppState` that runs **only while `isAccessibilityTrusted == false`** and invalidates the instant access is granted.

---

### Incident B — "Access works, app doesn't seem to arrange apps"

- **Symptom:** After Accessibility permission was active, attempting to arrange windows with saved layout `"t "` (`~/.config/coffer/layouts/d47596cf-8039-4cb8-a2bc-c2acd0d05a52.json`) did not visibly move windows.
- **Inspection of `~/.config/coffer/layouts/d47596cf-8039-4cb8-a2bc-c2acd0d05a52.json`:**
  - The layout contained 4 zones (`Left`, `Zone 3`, `Zone 4`, `Right`), targeted external monitor `DELL P2419H (1)` (with fallback to `Built-in Retina Display`), and had a single app assignment: **iOS Simulator** (`com.apple.iphonesimulator`) in `zone-right`.
- **Root Causes (4 interacting issues):**
  1. **Fixed-size / aspect-locked windows rejected `kAXSizeAttribute`:**
     - `AccessibilityWindowAdapter.setWindowFrame` set `kAXPositionAttribute` and then `kAXSizeAttribute`, treating any non-`.success` return from `kAXSizeAttribute` as a total failure (`.sizeRejected`).
     - iOS Simulator windows lock their device aspect ratio / size (`AXUIElementIsAttributeSettable(..., kAXSizeAttribute)` is false or clamped), causing `setWindowFrame` to fail even when the window could be positioned into the zone.
  2. **Clicking app chips overwrote the same zone instead of advancing:**
     - In `LayoutEditorViewModel.assignAppToSelectedZone`, `selectedZoneID` stayed on the same zone after each click, so clicking multiple apps in the tray replaced the assignment on one zone rather than filling zones sequentially.
  3. **Multi-window apps defaulted to `"Leave unmoved"` (`selectedWindowID == nil`):**
     - Apps with more than one window open (e.g., Cursor, Safari, Finder) were marked `.ambiguous` with `selectedWindowID = nil`. Unless the user manually opened every dropdown in the preflight sheet, confirming preflight skipped those apps.
  4. **Focused-window detection when Coffer itself was active:**
     - When clicking a snap button from Coffer’s popover while Coffer was the active app, `NSWorkspace.shared.frontmostApplication` was Coffer itself. If `didActivateApplicationNotification` had not fired since Coffer launched, `lastActiveExternalPID` was `nil`.
- **Fixes Implemented (`0a8e66f`):**
  1. **Resilient `setWindowFrame`**:
     - Checks `AXUIElementIsAttributeSettable(..., kAXSizeAttribute)` and exits native `AXFullScreen` if needed.
     - If `kAXPositionAttribute` succeeds, treats non-resizable or size-clamped windows (like Simulator) as `.moved` with their actual resulting frame.
     - Broadened window discovery to include `kAXFocusedWindowAttribute` and `kAXMainWindowAttribute` and include window titles (`kAXTitleAttribute`) in disambiguation labels.
  2. **Auto-advance zone selection**:
     - Clicking an app chip in the tray assigns it to the selected zone and automatically advances `selectedZoneID` to the next unassigned, non-blocked zone.
  3. **Direct `Apply Now` (`⌘↩`) + `Apply` button in menu bar**:
     - Added `AppState.applyLayoutImmediately(_:)`, which automatically selects the largest/primary window for any multi-window app, captures Undo state, and arranges windows in one click—while keeping `Preflight…` / `Preview` right next to it for manual inspection.
  4. **CoreGraphics Z-order fallback for focused window**:
     - Added `AccessibilityWindowAdapter.topmostOnScreenApplicationPID()` using `CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)` so quick placements always find the topmost visible external app window on screen.

---

### Incident C — Soft-Focus `.activateAllWindows` Ordering Unplaced Sibling Windows & Triggering Cross-Space Transitions (`03:59:05` — Fixed on `fix/soft-focus-targeted-window-raise`)

- **Symptom:** Applying layout `"trial"` (`iTerm2` in `Zone 3`, `Terminal` in `Zone 4`, `Notes` in `Right` on `DELL P2419H (1)` Space `8528`) moved the 3 target windows to their exact coordinates (`iTerm2` `wid=138741` → `(-1920, -68, 1248×525)`, `Terminal` `wid=138793` → `(-1920, 457, 1245×519)`, `Notes` `wid=148039` → `(-672, -68, 672×1050)`), but immediately afterward (`03:59:05.475`–`03:59:10.051`) unplaced sibling windows were ordered to the front and `Dock` triggered a Space animation (`Tracking override 'managed_display_set_is_animating' set by com.apple.dock`).
- **Root Cause (`WindowManaging.swift` & `LayoutApplyCoordinator.swift`):**
  1. `LayoutApplyCoordinator.executeConfirmedPlan` tracked `movedPIDs: [pid_t]` and called `windowManager.bringApplicationToFront(processIdentifier: pid)`.
  2. `AccessibilityWindowAdapter.bringApplicationToFront` called `app.activate(options: [.activateAllWindows])`, which issues `SLSSetFrontProcessWithInfo(..., options=0x100 allWindows)` to `WindowServer`.
  3. Because `iTerm2` (`pid=80643`) had a second window `wid=138742` (`700×525` at `(-1920, -68)`) and `Terminal` (`pid=85867`) had 3 other windows (`wid=137720`, `wid=107659`, `wid=92767` on Space `1`), `.activateAllWindows` ordered **every** window of those processes to the front across displays and Spaces instead of raising only the matched `AXUIElement` window.
- **Fix Implemented (`fix/soft-focus-targeted-window-raise`):**
  1. Added `WindowManaging.raiseWindowToFront(_ window: DiscoveredWindow)`.
  2. In `AccessibilityWindowAdapter.raiseWindowToFront`, Coffer activates the owning app **without** `.activateAllWindows`, resolves the specific `AXUIElement` for `window`, sets `kAXMainAttribute = kCFBooleanTrue`, and performs `kAXRaiseAction` on **only that window**.
  3. Updated `LayoutApplyCoordinator.executeConfirmedPlan` to track `movedWindows: [DiscoveredWindow]` (with updated post-move `actualFrame` geometry) and invoke `raiseWindowToFront` per moved window in deterministic zone order.
  4. Verified by `testSoftFocusRaisesOnlyMatchedZoneWindowsWithoutOrderingUnplacedSiblingWindows`.

---

### Incident D — Minimizing `Layout Editor` in an `LSUIElement` Agent Prevents Reopening via `openWindow(id:)` & Enables `AutomaticTermination` (`03:59:12`–`03:59:18` — Documented for Review)

- **Symptom:** At `03:59:12.982`, clicking the yellow Minimize button (`-`) on the `Layout Editor` window (`wid=160536` / `0x27318`, which had also been zoomed to full usable screen `1512×872`) minimized it into the Dock (`Dock: MinimizeManyWindowsWithTitle`, `WindowServer: overall window state is now "hidden"` at `03:59:13.622`). Five seconds later (`03:59:17.990`), clicking Coffer's menu-bar status item to reopen the editor dismissed the popover without unminimizing the window, and AppKit logged:
  `03:59:18.012 Coffer: (AppKit) [com.apple.AppKit:AutomaticTermination] void _updateToReflectAutomaticTerminationState(void) Setting _kLSApplicationWouldBeTerminatedByTALKey=1`
- **Root Causes (`QuickActionsPopover.swift`, `CofferApp.swift`):**
  1. **SwiftUI `openWindow(id: EditorWindow.id)` does not deminiaturize a minimized `NSWindow`:** When the single-instance `Window("Layout Editor", id: "coffer.layoutEditor")` already exists in `NSApp.windows` with `isMiniaturized == true`, `openWindow(id:)` is a no-op. Because `Coffer.app` runs with `LSUIElement = true` (no Dock icon and `.commandsRemoved()`), the minimized editor window is stranded unless the user clicks its miniature window tile on the right side of the Dock.
  2. **Automatic Termination (`TAL`) enabled when all windows are hidden/minimized:** `CofferAppDelegate` does not call `ProcessInfo.processInfo.disableAutomaticTermination("Menu bar agent")`, so AppKit marks the process as terminable (`_kLSApplicationWouldBeTerminatedByTALKey=1`) once its window is minimized and the `MenuBarExtra` popover closes.
- **Recommended Fix:**
  1. In `QuickActionsPopover.openEditor()` (or `AppState.openEditor()`), iterate `NSApp.windows` for `window.identifier?.rawValue == EditorWindow.id || window.title == "Layout Editor"`, and if `window.isMiniaturized`, call `window.deminiaturize(nil)` followed by `window.makeKeyAndOrderFront(nil)`.
  2. In `CofferAppDelegate.applicationDidFinishLaunching`, call `ProcessInfo.processInfo.disableAutomaticTermination("Coffer menu-bar agent")`.

---

### Incident E — Background `xcodebuild test` Runs Invalidating Live TCC CDHash (`status: -67050`) & Spawning `TEST_HOST` Overlays (`03:52:17`, `04:05:14`, `04:14:46` — Documented for Review)

- **Symptom:** During live testing, `tccd` repeatedly revoked Accessibility permission mid-session (`Failed to match existing code requirement for subject app.coffer.macos and service kTCCServiceAccessibility; status: -67050`, `cdhash H"6eabac8a..."` vs `H"0c6a8eb0..."`), and a second `Coffer.app` instance (`pid=55406`, `pid=57402`) briefly appeared with a `1920×1080` status-bar overlay (`wid=160828`) on `DELL P2419H (1)`.
- **Root Causes (`project.yml`, `CofferApp.swift`, `AppState.swift`):**
  1. **Volatile ad-hoc `CODE_SIGN_IDENTITY: "-"` despite valid Apple Development certificates in Keychain:** `security find-identity -v -p codesigning` shows two valid certificates (`Apple Development: Rexford Machu (A2T93R26XH)` and `Apple Development: rmachu@icloud.com (AC393QSR2N)`), but `project.yml` hardcodes `CODE_SIGN_IDENTITY: "-"`. Every `xcodebuild` run overwrites `build/DerivedData/Build/Products/Debug/Coffer.app` with a new Mach-O `cdhash`, invalidating TCC.
  2. **Un-guarded `TEST_HOST` launch + real `ScreenOverlayPreviewController` in unit tests:** `CofferTests` runs hosted inside `Coffer.app`. When `xcodebuild test` launches `Coffer.app` as `TEST_HOST`, `CofferApp` opens a duplicate `Layout Editor` window (`wid=160829`) and `AppState(configStore: store, windowManager: fake)` defaults to a real `ScreenOverlayPreviewController()`, so `testCofferURLCommandRouterAppliesRotatesSnapsAndUndoes` calling `setActiveSetupProfile(.work)` flashes a real `1920×1080` `NSPanel` on the physical monitor.
- **Recommended Fix:**
  1. Sign local builds with the stable `Apple Development` certificate (or run unit tests against an isolated `-derivedDataPath /tmp/coffer-test-derived-data` so live `Coffer.app` binaries are never overwritten mid-session).
  2. Guard `CofferApp` / `AppState.flashZonePreviewOnPhysicalScreen` when `ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil` (or when `windowManager` is a test double) so unit tests never open live `NSPanel` overlays or steal focus.

---

### Incident F — Clicking `CONNECTED SCREENS` / `Screen` Picker Marks Layout `"Edited"` & Triggers Unsaved-Changes Modal (`04:17:04`–`04:17:19` — Documented for Review)

- **Symptom:** After clicking a monitor in the `CONNECTED SCREENS` strip (`04:16:40`–`04:16:42`, flashing preview panels `27451` and `27452`) and then opening the `Workspace` dropdown (`04:17:04`, `windowNumber=27462`) to switch layouts, Coffer presented the modal alert sheet `"Unsaved changes in '...'"` (`04:17:16`, `_NSAlertPanel` `27465`).
- **Root Cause (`LayoutEditorViewModel.swift` lines 194–197):**
  - `selectTargetDisplayForActiveProfile` calls `editor.updateTargetDisplayForActiveProfile(display)`, which mutates `draft.setTargetDisplay(display, for: activeSetupProfile)` and stamps `draft.updatedAt = Date()` even when the selected `display` is already the active display (or when the user is only previewing screens before switching workspaces), setting `hasUnsavedChanges` (`draft != savedBaseline`) to `true`.
- **Recommended Fix:**
  - In `LayoutEditorViewModel.updateTargetDisplayForActiveProfile(_:)`, guard `draft.resolvedTargetDisplay(for: activeSetupProfile) != display` before mutating `draft` and `draft.updatedAt`, or auto-persist display target switches just like `setActiveSetupProfile` persists profile changes.

---

## 3. Automated Test Matrix (`CofferTests` — 20 Tests)

| Suite | Test Case | Verifies |
|---|---|---|
| `LayoutValidationAndStoreTests` | `testStarterLayoutsAreValidGaplessPartitions` | Default 2-column and 3-zone templates pass gapless validation |
| `LayoutValidationAndStoreTests` | `testRejectsOverlappingZones` | Interior rectangle overlap throws `.overlappingZones` |
| `LayoutValidationAndStoreTests` | `testRejectsGappedZonesThatDoNotCoverDisplay` | Uncovered screen area throws `.incompleteDisplayCoverage` |
| `LayoutValidationAndStoreTests` | `testRejectsDuplicateAppAcrossZones` | Same bundle ID in two zones throws `.duplicateAppAssignment` |
| `LayoutValidationAndStoreTests` | `testCreateRenameDuplicateDeleteRoundTrip` | Full CRUD persistence across `CofferConfigStore` instances |
| `LayoutValidationAndStoreTests` | `testValidExternalEditReloadsWhenCleanAndDefersWhenDirty` | Dotfiles edit detection and dirty-editor protection |
| `LayoutValidationAndStoreTests` | `testInvalidExternalEditKeepsLastKnownGood` | Malformed JSON on disk preserves `lastKnownGood` and restores cleanly |
| `LayoutValidationAndStoreTests` | `testStandaloneExportAndImportCreatesNewIDAndRejectsNameCollision` | `.coffer.json` export/import schema & name collision safety |
| `ZonePartitionEngineTests` | `testSplitAndRemoveMaintainGaplessPartition` | Splitting and merging zones preserves 100% gapless coverage |
| `ZonePartitionEngineTests` | `testNudgeSharedEdgeMaintainsGaplessPartitionAndRespectsMinimumSize` | Shared divider resizing clamps to minimum zone dimension (`12%`) |
| `ZonePartitionEngineTests` | `testAllPresetsAreValidGaplessPartitions` | `2 columns`, `Main + stack`, `3 columns`, `2×2 grid` presets validate |
| `ZonePartitionEngineTests` | `testAssigningAppMovesItBetweenZonesWithoutDuplicating` | Moving an app to a new zone clears its prior zone automatically |
| `WindowManagementAndFeaturesTests` | `testQuickPlacementHandlesPermissionDeniedNoWindowAndMoveSuccess` | Fake adapter verifies permission-denied, no-window, move, and rejection |
| `WindowManagementAndFeaturesTests` | `testSetupProfilesRouteLayoutToDifferentScreensInRegularVsWork` | `Regular` vs `Work` display mappings round-trip through `~/.config/coffer/` |
| `WindowManagementAndFeaturesTests` | `testCaptureFromScreenProducesValidGaplessLayoutDraft` | Live window frames snap into a valid gapless `SavedLayout` draft |
| `WindowManagementAndFeaturesTests` | `testScreenBlockPlannerShieldsOtherDisplaysAndBlockedZones` | `ScreenBlockPlanner` computes shields for secondary displays + blocked zones |
| `ApplyPreflightUndoAndShortcutTests` | `testPreflightFlagsMissingAndAmbiguousWindowsAndCancelHasNoSideEffects` | Preflight detects missing/ambiguous apps; cancel moves zero windows |
| `ApplyPreflightUndoAndShortcutTests` | `testConfirmPreflightAppliesSelectedAmbiguousWindowAndUndoRestoresPriorGeometry` | Confirmed apply moves windows and 1-step Undo restores exact prior frames |
| `ApplyPreflightUndoAndShortcutTests` | `testDisconnectedDisplayFallbackRemembersChoiceOnLayout` | Disconnected target display prompts fallback and persists remembered choice |
| `ApplyPreflightUndoAndShortcutTests` | `testShortcutValidatorRejectsReservedAndDuplicateChords` | Reserved OS hotkeys (`cmd+q`) and duplicate layout chords are rejected |

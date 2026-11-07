# Engineering Implementation & Incident Report — Tidy for macOS

**Date:** 2026-11-07  
**Scope:** Phases 0–6 implementation, live macOS integration testing, and root-cause remediation  
**Test status:** 20 / 20 unit tests passing (`TidyTests`)

---

## 1. Phase-by-Phase Delivery Summary

| Phase | Deliverable | Key Files | Status |
|---|---|---|---|
| **Phase 0** | Menu-bar agent skeleton (`LSUIElement`), compact `MenuBarExtra` popover, and detachable `LayoutEditorView` window (`760×640` ideal) | `project.yml`, `Tidy/App/TidyApp.swift`, `PHASE_0_SPIKE.md` | Complete |
| **Phase 1** | Versioned `Codable` models, gapless partition & duplicate-app validator, and `~/.config/tidy/` system config store with atomic writes + `last-known-good` backups | `Tidy/Core/Layouts/LayoutModels.swift`, `LayoutValidator.swift`, `TidyConfigStore.swift` | Complete |
| **Phase 2** | Canvas-first editor with gapless split/merge/nudge/preset engine (`ZonePartitionEngine`), drag-and-drop + click-to-assign app tray, and dirty state tracking | `Tidy/Core/Layouts/ZonePartitionEngine.swift`, `Tidy/Features/LayoutEditor/LayoutEditorViewModel.swift`, `LayoutEditorView.swift` | Complete |
| **Phase 3** | `WindowManaging` protocol + `AccessibilityWindowAdapter`, `SetupProfile` (`Regular` vs. `Work` screen routing), `ScreenArrangementCapture` (capture from screen), and `ScreenBlockerController` (non-destructive blackout shields) | `Tidy/Core/WindowManagement/WindowManaging.swift`, `ScreenArrangementCapture.swift`, `ScreenBlockerController.swift` | Complete |
| **Phase 4** | No-side-effect `LayoutApplyPreflightPlan`, multi-window disambiguation, remembered disconnected-display fallback, soft focus, and single-step in-memory Undo | `Tidy/Core/WindowManagement/LayoutApplyCoordinator.swift`, `Tidy/Features/LayoutEditor/ApplyPreflightSheetView.swift` | Complete |
| **Phase 5** | 3×3 visual snap grid in menu bar, keyboard-first `QuickPlacementPickerSheetView`, and `ShortcutValidator` (OS reserved + duplicate chord detection) | `Tidy/Core/Layouts/ShortcutValidator.swift`, `Tidy/Features/QuickActions/QuickActionsPopover.swift`, `QuickPlacementPickerSheetView.swift` | Complete |
| **Phase 6** | `GuidedSetupSheetView` first-run flow, standalone `.tidy.json` layout export/import, `Reveal ~/.config/tidy in Finder`, and native macOS UI/UX overhaul | `Tidy/Features/LayoutEditor/GuidedSetupSheetView.swift`, `Tidy/App/AppState.swift` | Complete |

---

## 2. Live Testing Incidents & Root-Cause Analysis

During interactive testing on macOS, two user-visible issues occurred and were diagnosed and resolved.

### Incident A — "Access is granted, check and retry" (Stale TCC CDHash after rebuild)

- **Symptom:** The user enabled **Tidy** in **System Settings → Privacy & Security → Accessibility**, yet Tidy continued displaying the orange "Accessibility access needed" banner.
- **Root Cause:**
  1. Local builds used ad-hoc code signing (`CODE_SIGN_IDENTITY = "-"`). On macOS, when an ad-hoc-signed binary is recompiled (for Phases 2–6), its Mach-O CDHash changes.
  2. macOS TCC (`com.apple.TCC`) continued showing the toggle as ON for the *old* binary hash from Phase 0, while `AXIsProcessTrusted()` returned `false` for the newly compiled process.
  3. Additionally, `AppState` only refreshed `isAccessibilityTrusted` on `NSApplication.didBecomeActiveNotification` or manual button clicks, not while the user had System Settings in the foreground.
- **Fix Implemented:**
  1. Added a 1-click **Reset & Re-Add** button in `AccessibilityPermissionBannerView` (`AppState.resetAndPromptForAccessibilityPermission`) that runs `/usr/bin/tccutil reset Accessibility app.tidy.macos` and re-triggers `AXIsProcessTrustedWithOptions`.
  2. Added a lightweight 1-second permission-watch timer in `AppState` that runs **only while `isAccessibilityTrusted == false`** and invalidates the instant access is granted.

---

### Incident B — "Access works, app doesn't seem to arrange apps"

- **Symptom:** After Accessibility permission was active, attempting to arrange windows with saved layout `"t "` (`~/.config/tidy/layouts/d47596cf-8039-4cb8-a2bc-c2acd0d05a52.json`) did not visibly move windows.
- **Inspection of `~/.config/tidy/layouts/d47596cf-8039-4cb8-a2bc-c2acd0d05a52.json`:**
  - The layout contained 4 zones (`Left`, `Zone 3`, `Zone 4`, `Right`), targeted external monitor `DELL P2419H (1)` (with fallback to `Built-in Retina Display`), and had a single app assignment: **iOS Simulator** (`com.apple.iphonesimulator`) in `zone-right`.
- **Root Causes (4 interacting issues):**
  1. **Fixed-size / aspect-locked windows rejected `kAXSizeAttribute`:**
     - `AccessibilityWindowAdapter.setWindowFrame` set `kAXPositionAttribute` and then `kAXSizeAttribute`, treating any non-`.success` return from `kAXSizeAttribute` as a total failure (`.sizeRejected`).
     - iOS Simulator windows lock their device aspect ratio / size (`AXUIElementIsAttributeSettable(..., kAXSizeAttribute)` is false or clamped), causing `setWindowFrame` to fail even when the window could be positioned into the zone.
  2. **Clicking app chips overwrote the same zone instead of advancing:**
     - In `LayoutEditorViewModel.assignAppToSelectedZone`, `selectedZoneID` stayed on the same zone after each click, so clicking multiple apps in the tray replaced the assignment on one zone rather than filling zones sequentially.
  3. **Multi-window apps defaulted to `"Leave unmoved"` (`selectedWindowID == nil`):**
     - Apps with more than one window open (e.g., Cursor, Safari, Finder) were marked `.ambiguous` with `selectedWindowID = nil`. Unless the user manually opened every dropdown in the preflight sheet, confirming preflight skipped those apps.
  4. **Focused-window detection when Tidy itself was active:**
     - When clicking a snap button from Tidy’s popover while Tidy was the active app, `NSWorkspace.shared.frontmostApplication` was Tidy itself. If `didActivateApplicationNotification` had not fired since Tidy launched, `lastActiveExternalPID` was `nil`.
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

## 3. Automated Test Matrix (`TidyTests` — 20 Tests)

| Suite | Test Case | Verifies |
|---|---|---|
| `LayoutValidationAndStoreTests` | `testStarterLayoutsAreValidGaplessPartitions` | Default 2-column and 3-zone templates pass gapless validation |
| `LayoutValidationAndStoreTests` | `testRejectsOverlappingZones` | Interior rectangle overlap throws `.overlappingZones` |
| `LayoutValidationAndStoreTests` | `testRejectsGappedZonesThatDoNotCoverDisplay` | Uncovered screen area throws `.incompleteDisplayCoverage` |
| `LayoutValidationAndStoreTests` | `testRejectsDuplicateAppAcrossZones` | Same bundle ID in two zones throws `.duplicateAppAssignment` |
| `LayoutValidationAndStoreTests` | `testCreateRenameDuplicateDeleteRoundTrip` | Full CRUD persistence across `TidyConfigStore` instances |
| `LayoutValidationAndStoreTests` | `testValidExternalEditReloadsWhenCleanAndDefersWhenDirty` | Dotfiles edit detection and dirty-editor protection |
| `LayoutValidationAndStoreTests` | `testInvalidExternalEditKeepsLastKnownGood` | Malformed JSON on disk preserves `lastKnownGood` and restores cleanly |
| `LayoutValidationAndStoreTests` | `testStandaloneExportAndImportCreatesNewIDAndRejectsNameCollision` | `.tidy.json` export/import schema & name collision safety |
| `ZonePartitionEngineTests` | `testSplitAndRemoveMaintainGaplessPartition` | Splitting and merging zones preserves 100% gapless coverage |
| `ZonePartitionEngineTests` | `testNudgeSharedEdgeMaintainsGaplessPartitionAndRespectsMinimumSize` | Shared divider resizing clamps to minimum zone dimension (`12%`) |
| `ZonePartitionEngineTests` | `testAllPresetsAreValidGaplessPartitions` | `2 columns`, `Main + stack`, `3 columns`, `2×2 grid` presets validate |
| `ZonePartitionEngineTests` | `testAssigningAppMovesItBetweenZonesWithoutDuplicating` | Moving an app to a new zone clears its prior zone automatically |
| `WindowManagementAndFeaturesTests` | `testQuickPlacementHandlesPermissionDeniedNoWindowAndMoveSuccess` | Fake adapter verifies permission-denied, no-window, move, and rejection |
| `WindowManagementAndFeaturesTests` | `testSetupProfilesRouteLayoutToDifferentScreensInRegularVsWork` | `Regular` vs `Work` display mappings round-trip through `~/.config/tidy/` |
| `WindowManagementAndFeaturesTests` | `testCaptureFromScreenProducesValidGaplessLayoutDraft` | Live window frames snap into a valid gapless `SavedLayout` draft |
| `WindowManagementAndFeaturesTests` | `testScreenBlockPlannerShieldsOtherDisplaysAndBlockedZones` | `ScreenBlockPlanner` computes shields for secondary displays + blocked zones |
| `ApplyPreflightUndoAndShortcutTests` | `testPreflightFlagsMissingAndAmbiguousWindowsAndCancelHasNoSideEffects` | Preflight detects missing/ambiguous apps; cancel moves zero windows |
| `ApplyPreflightUndoAndShortcutTests` | `testConfirmPreflightAppliesSelectedAmbiguousWindowAndUndoRestoresPriorGeometry` | Confirmed apply moves windows and 1-step Undo restores exact prior frames |
| `ApplyPreflightUndoAndShortcutTests` | `testDisconnectedDisplayFallbackRemembersChoiceOnLayout` | Disconnected target display prompts fallback and persists remembered choice |
| `ApplyPreflightUndoAndShortcutTests` | `testShortcutValidatorRejectsReservedAndDuplicateChords` | Reserved OS hotkeys (`cmd+q`) and duplicate layout chords are rejected |

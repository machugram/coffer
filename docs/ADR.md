# Architecture Decision Records (ADRs) — Coffer for macOS

**Project:** Coffer (native macOS workspace & window manager)  
**Last updated:** 2026-11-07  
**Status:** Active (Phases 0–6 implemented)

---

## ADR-001 — Detachable Utility Window vs. MenuBarExtra Expand-in-Place

- **Status:** Accepted (Phase 0 spike, superseded initial 360×340 popover-expansion proposal)
- **Context:**
  - Initial planning documents proposed expanding the `MenuBarExtra` popover in place to a maximum of ~360×340 points.
  - Coffer’s core product thesis is a **canvas-first** editor where users visually split a scaled display preview, inspect assigned apps inside zones, and use an adjacent assignment tray.
  - On macOS 14+, `MenuBarExtra` with `.menuBarExtraStyle(.window)` behaves as a transient accessory: outside clicks dismiss it, drag-and-drop and confirmation sheets can prematurely close the popover, and a 360×340 budget leaves a postage-stamp canvas after header, toolbar, tray, and footer chrome.
- **Decision:**
  - Keep `MenuBarExtra` strictly compact (~316pt wide) for quick actions: setup switching (`Regular` / `Work`), saved workspace cards (`Preview` / `Apply`), 1-click Undo, a 3×3 focused-window snap grid, `Block Screen`, and `Capture`.
  - Present the Layout Editor in a dedicated utility `Window` scene (`id: "coffer.layoutEditor"`, min `680×580`, ideal `760×640`) with `LSUIElement = true` so the app remains a menu-bar agent without a Dock icon or document-window clutter.
- **Consequences:**
  - Drag-and-drop, modal preflight sheets, confirmation dialogs, and VoiceOver focus work reliably.
  - The canvas has room to render realistic display aspect ratios and a simulated macOS menu bar strip.

---

## ADR-002 — System Config File (`~/.config/coffer/`) as Single Source of Truth

- **Status:** Accepted (Phase 1)
- **Context:**
  - Power users dislike window managers that lock workspace definitions inside `NSUserDefaults`, binary plists, or opaque Settings tables that cannot be diffed, code-reviewed, or tracked in a dotfiles repository.
- **Decision:**
  - Store all preferences, global shortcuts, and layouts in human-readable JSON under `~/.config/coffer/` (with automatic fallback to `~/Library/Application Support/Coffer/` only if `~/.config/coffer/` is unwritable):
    - `~/.config/coffer/config.json` — schema version, preferences (`softFocusByDefault`, `launchAtLogin`, `activeSetupProfile`, `hasCompletedGuidedOnboarding`), global shortcuts, and `layoutOrder`.
    - `~/.config/coffer/layouts/<id>.json` — one file per `SavedLayout` so adding or editing a workspace produces a clean per-file git diff.
    - `~/.config/coffer/backups/last-known-good/` — automatic validated snapshot written after every successful load or save.
  - Use `JSONEncoder` with `[.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]` and `.iso8601` dates for zero external dependencies and deterministic diffs.
- **Consequences:**
  - GUI edits and external dotfiles edits operate on the exact same files.
  - External disk edits are detected via content signatures: valid edits reload automatically when the editor is clean, defer with a banner when the editor has unsaved changes, and retain `lastKnownGood` in memory if a hand-edited JSON file fails schema or geometry validation.

---

## ADR-003 — Gapless Partition Invariant & Normalized Display Coordinates

- **Status:** Accepted (Phases 1–2)
- **Context:**
  - Competing tools allow arbitrary pixel coordinates or overlapping presets that leave gaps on screen or break when switching between Retina laptops and external monitors.
- **Decision:**
  - Represent every `LayoutZone` in normalized `[0, 1] × [0, 1]` coordinates relative to the target display’s **usable frame** (`NSScreen.visibleFrame`, excluding the macOS menu bar and Dock).
  - Enforce a strict **gapless partition invariant** in `LayoutValidator`:
    1. Every zone has positive width/height and lies within `[0, 1] × [0, 1]`.
    2. No two zones overlap (`overlapWidth > ε && overlapHeight > ε`).
    3. The union of zones covers 100% of `[0, 1] × [0, 1]` (verified by testing every cell midpoint of the induced coordinate grid).
  - All editor operations in `ZonePartitionEngine` (`splitZone`, `addZone`, `removeZone` with neighbor expansion, `nudgeEdge`, and `applyPreset`) preserve this invariant by construction.
- **Consequences:**
  - Saved layouts never leave dead screen gaps and automatically adapt tousable areas on any display resolution or Dock position.

---

## ADR-004 — Setup Profiles (`Regular` vs. `Work`) & Display Identity Resolution

- **Status:** Accepted (Phases 3–4)
- **Context:**
  - Users routinely use the same logical workspace (e.g., Coding or Review) on different physical screens depending on whether they are on their laptop (`Regular`) or docked at a multi-monitor desk (`Work`).
  - macOS display IDs can change across docks/adapters.
- **Decision:**
  - Add `SetupProfile` (`regular` | `work`) persisted in `config.json` and switchable from both the menu bar popover and the editor header.
  - Store `SetupDisplayTargets` on each `SavedLayout` (`regularDisplay`, `workDisplay`, `regularRememberedFallback`, `workRememberedFallback`).
  - Resolve target displays in `DisplayGeometry.resolveDisplay` using a 3-tier hierarchy:
    1. Exact hardware UUID (`CGDisplayCreateUUIDFromDisplayID`)
    2. Localized display name + pixel resolution + backing scale factor
    3. User-confirmed remembered fallback for that setup profile (prompted in preflight when the target screen is disconnected; never silently retargeted without user awareness).
- **Consequences:**
  - Switching between `Regular` and `Work` routes every saved layout to its intended monitor for that environment.

---

## ADR-005 — Dual Apply Path: No-Side-Effect Preflight + Direct `Apply Now`

- **Status:** Accepted (Phase 4 & post-testing refinement)
- **Context:**
  - Applying a workspace blindly can surprise users when apps are closed or have multiple windows.
  - Conversely, requiring users to manually resolve every multi-window dropdown in a modal sheet before *any* window moves felt like "the app doesn't arrange apps" during fast interactive use.
- **Decision:**
  - Provide both paths backed by the same `LayoutApplyCoordinator` and `LayoutUndoTransaction`:
    1. **`Preflight…` / `Preview`**: Opens `ApplyPreflightSheetView` with zero side effects. Shows matched windows, missing apps, disconnected-display fallback picker, and per-zone window pickers for multi-window apps. Canceling moves nothing.
    2. **`Apply Now` (`⌘↩`) / Menu-Bar `Apply`**: Builds the preflight plan, automatically selects the largest/primary window for any multi-window app, captures pre-apply geometry for Undo, and executes immediately.
- **Consequences:**
  - Fast 1-click arrangement works out of the box while cautious inspection remains one click away.

---

## ADR-006 — Resilient Accessibility Window Placement (Fixed-Size Apps & Z-Order Focus)

- **Status:** Accepted (Post-Phase 6 bug fix)
- **Context:**
  - Real-world testing on macOS revealed two critical Accessibility (`AXUIElement`) edge cases:
    1. **Fixed-size / aspect-locked windows** (such as iOS `Simulator`, `com.apple.iphonesimulator`) allow `kAXPositionAttribute` changes but return an error or clamp on `kAXSizeAttribute`. Treating `sizeErr != .success` as a hard failure caused Coffer to abort the move and report failure even when the window could be positioned into the target zone.
    2. **Frontmost window detection from a menu-bar or utility window**: When Coffer’s own editor or popover is active, `NSWorkspace.shared.frontmostApplication` is Coffer itself. Relying solely on `didActivateApplicationNotification` missed the topmost external window if the user hadn't switched apps since launching Coffer.
- **Decision:**
  - In `AccessibilityWindowAdapter.setWindowFrame`:
    - Inspect `AXUIElementIsAttributeSettable(..., kAXSizeAttribute)`.
    - Exit native full-screen (`AXFullScreen = false`) before positioning if needed.
    - Apply `position → size → position` (to handle cross-display backing-scale transitions).
    - If `position` succeeds, treat non-resizable or size-clamped windows as a **successful move** (reading back the actual resulting frame) rather than aborting.
  - In `AccessibilityWindowAdapter.focusedEligibleWindow`:
    - Fall back to `CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)` layer-0 z-order to find the topmost visible external application window whenever Coffer itself is frontmost.
  - Broaden window eligibility from strict `kAXStandardWindowSubrole`-only to any standard `kAXWindowRole` ≥ `120×90` pts that is not minimized, capturing `kAXTitleAttribute` for human-readable disambiguation labels.
- **Consequences:**
  - iOS Simulator, Electron apps (Cursor), Safari, Finder, and custom-toolbar windows arrange reliably.

---

## ADR-007 — Non-Destructive Screen Blocking via Floating `NSPanel` Shields

- **Status:** Accepted (Phase 3)
- **Context:**
  - Users want to black out distracting secondary monitors or specific screen zones during deep focus or screen sharing without quitting, hiding, or minimizing apps.
- **Decision:**
  - Support both per-layout `blockOtherDisplays: Bool` and per-zone `isScreenBlocked: Bool`.
  - Render shields using borderless, non-activating `NSPanel` instances at `.floating` window level (`canJoinAllSpaces`, `fullScreenAuxiliary`) with configurable opacity (default `0.94`), an inline **Unblock screen** button, and instant `Esc` key dismissal.
- **Consequences:**
  - Zero destructive side effects on running apps; instant recovery via `Esc` or menu bar toggle.

---

## ADR-008 — Code Signing & macOS TCC Accessibility Persistence

- **Status:** Accepted (Operational / Build configuration)
- **Context:**
  - macOS Transparency, Consent, and Control (TCC) binds Accessibility approval (`kTCCServiceAccessibility`) to the app’s bundle identifier (`app.coffer.macos`) **and** its code requirement / CDHash.
  - Ad-hoc signing (`CODE_SIGN_IDENTITY = "-"`) makes every recompilation a new CDHash. TCC then reports the app as unchecked even when System Settings still shows the old toggle on.
- **Decision:**
  - Sign local Debug and Release builds with the stable Apple Development identity (`DEVELOPMENT_TEAM` `74V6ASRP4R`) so the designated requirement stays constant across rebuilds.
  - `scripts/package-release.sh` re-signs a Release build with Developer ID Application, builds `dist/Coffer.dmg`, and notarizes when `NOTARY_KEYCHAIN_PROFILE` is set.
  - Keep the 1-click **Reset & Re-Add** action in `AccessibilityPermissionBannerView` for the first grant and for any machine that still has a stale TCC entry.
  - Run a lightweight 1-second timer **only while `isAccessibilityTrusted == false`** so the warning banner disappears automatically the moment the user toggles Coffer on in System Settings (timer invalidates immediately once trusted, preserving zero idle polling during normal operation).

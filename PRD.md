# Product Requirements Document — Coffer

**Version:** 1.3  
**Status:** Draft for implementation  
**Platform:** macOS 14 Sonoma and later  
**Name:** Coffer (config stays `~/.config/coffer/`, bundle id `app.coffer.macos`, scheme `coffer://`)

## 1. Product overview

Coffer is a native macOS window manager for whole-screen workspaces power users can **see, version, and trust**. Users partition a display into gapless zones on a canvas, assign apps, optionally capture the current arrangement, save into a system config file, and reapply later—only after a no-side-effect preflight, with undo afterward.

**Positioning:** Rectangle is for throwing windows. Tiling WMs are for living inside a window manager. Coffer is for **named workspaces you own**.

Baseline snapping exists so day-one actions aren’t empty. It is not the reason to switch. See [SPEC.md](SPEC.md) for the power-user pain and competitive comparison.

### Why power users pick Coffer

1. Workspaces are real objects—not a Monday morning rebuild ritual
2. Canvas editor instead of Settings-form layouts
3. Gapless tiling that fills the usable display
4. Capture current screen → refine on canvas → save
5. Manual apply only—no plug-in / wake / window-open surprises
6. Preflight + undo for predictable, recoverable applies
7. **System config under `~/.config/coffer/`** for dotfiles, diffs, and git sync (GUI ↔ file)
8. Soft focus (optional): bring workspace apps forward without eviction
9. No SIP / always-on tiling-WM lifestyle required

## 2. Goals

- Make custom layout creation spatial and understandable.
- Make layouts and preferences ownable as a human-readable system config file.
- Make common window placements quick from keyboard or menu bar.
- Let users save and reliably reapply named gapless layouts.
- Let users start from the arrangement already on screen.
- Guide first-time users through creating and applying a layout.
- Make layout application understandable before execution and reversible afterward where possible.
- Keep the app fast to open and low-overhead while idle.
- Make system permission requirements and placement limitations clear.

## 3. Non-goals

- Syncing layouts between Macs via accounts or iCloud (dotfiles/git via the config file is the intended path).
- Launching closed apps as part of layout application.
- Ambient layout apply on display connect/disconnect, wake from sleep, or window open.
- Hiding, minimizing, or quitting apps that are not in the layout.
- Automatic rules or AI layout generation.
- Replacing macOS virtual desktops, Stage Manager, or a full tiling window manager.
- Always-on monitoring, background polling, or a sync/account platform.
- Minimize, hide, or quit actions for the focused window (deferred past MVP).
- Assigning multiple windows from one app to different zones in the same layout (deferred).
- Window-title substring/regex matching (deferred; MVP uses bundle ID + explicit choice).

## 4. Users and primary jobs

### Repeat-layout user

“When I start a work session, put my usual apps into the arrangement I prefer on the display I’m using—without guessing what will move.”

### Capture-and-keep user

“I already arranged my screen by hand; turn that into a named layout I can tweak and reuse.”

### Dotfiles power user

“Keep my workspaces in `~/.config` like the rest of my machine setup. Let me edit, diff, and sync them. The GUI should not be a prison.”

### Ad hoc organizer

“When I need to compare or reference two windows, place them in predictable regions without manually resizing.”

## 5. Core workflows

### A. First launch and permission

1. Coffer explains that macOS Accessibility access is required to move and resize windows.
2. The user opens the relevant macOS setting from Coffer.
3. Coffer refreshes permission status when the app becomes active again.
4. If permission is still missing, the app keeps non-window-control settings available and gives a clear retry action.
5. Once access is available, a short guided flow helps the user create a starter layout (blank split or capture-from-screen). If running apps are available, the user can assign them and apply once. If the app tray is empty, the flow still creates and saves zones, explains that assignments need open apps, and allows skipping apply.
6. First save creates the system config tree under `~/.config/coffer/` if it does not exist.

### B. Create a layout

1. Open the layout editor from the menu bar (larger editor surface; not the compact quick-action popover alone).
2. Create a new named layout, duplicate a starter layout, or **Capture current arrangement**.
3. Choose a display from the header.
4. Add, split, resize, and remove rectangular zones in the canvas. Zones must form a gapless partition of the usable display (no overlaps, no leftover gaps).
5. Select a zone and assign an app, or drag an app chip from the tray onto a zone. One app maps to at most one zone per layout. Zones may remain unassigned.
6. Save the layout to the system config; optionally set or edit its shortcut.

### C. Capture current arrangement

1. From the editor or guided flow, choose **Capture current arrangement** for the selected display.
2. Coffer reads eligible open windows on that display and proposes a gapless zone partition plus app assignments.
3. The result opens as an editable draft on the canvas—never as a silent overwrite of a saved layout without confirmation.
4. The user adjusts zones/assignments, then saves to the system config.

### D. Apply a layout

1. Select a saved layout from the menu bar or invoke its shortcut.
2. Coffer resolves the target display and current windows for assigned apps using the matching rules in §8.
3. Coffer shows an apply preview: target display, planned window-to-zone moves, missing apps/windows, and ambiguous matches. If soft focus is enabled, the preview notes that matched windows will be brought forward.
4. The user confirms or cancels without changing any windows. Ambiguous matches stay unmoved unless the user picks a window in preflight.
5. On confirmation, Coffer captures current geometry, places matching app windows into the saved zones, and optionally brings those windows forward. It does not launch missing apps and does not hide/minimize/quit other apps.
6. Coffer reports success or identifies windows it could not move. The user can undo the latest application to restore captured geometry where possible.

### E. Use a quick placement command

1. Invoke the picker or a direct shortcut.
2. Choose a standard region: left half, right half, top half, bottom half, one of four quarters, or centered (~60% of usable width and height, centered in the usable display area).
3. Coffer moves and resizes the focused window and gives a recoverable error if it cannot.

### F. Use the menu bar companion

1. Click Coffer's status item to open a compact popover for quick actions.
2. Choose a saved layout, open the layout picker, run a common placement, capture into a new draft, or select **Edit layouts**.
3. Edit layouts opens the canvas editor on a larger surface anchored to the menu bar when possible. If the Phase 0 spike shows expand-in-place is unreliable for focus, dismissal, or VoiceOver, use a detachable utility panel instead. Do not use a document-style main window.
4. Toggle the editor with the status item or the configurable **⌥⌘D** shortcut (proposed default).

### G. Own the system config file

1. Coffer persists layouts, shortcuts, and preferences in a versioned, human-readable config under `~/.config/coffer/`.
2. GUI saves write the same files a power user can open in an editor.
3. If the user edits the config externally, Coffer detects the change, validates it, and reloads on success—or keeps the last-known-good config and explains the validation error on failure.
4. Atomic writes prevent torn files. A backup of the last-known-good config is retained before replacing it with a newly validated version.

### H. Export or import a single layout (Should)

1. From the editor, export one saved layout to a standalone file for sharing.
2. Import a layout file into the library as a new layout (new ID); never silently overwrite—offer rename or cancel. Import updates the system config.

## 6. Functional requirements

### Window placement

| ID | Requirement | Priority |
|---|---|---|
| FR-01 | Provide left/right half, top/bottom half, four quarter, and centered placement actions. Centered uses ~60% of usable width and height, centered in the usable area. | Must |
| FR-02 | Apply a placement to the focused eligible window. | Must |
| FR-03 | Respect the usable display area, including system-reserved regions. | Must |
| FR-04 | Expose quick placement from a keyboard-accessible picker and the menu bar. | Must |
| FR-05 | If a window cannot be controlled, report the action and affected app/window where possible. | Must |

### Layout editor

| ID | Requirement | Priority |
|---|---|---|
| FR-06 | Show saved layouts and create, rename, duplicate, and delete actions. | Must |
| FR-07 | Show a scaled preview of the selected display and the layout's rectangular zones. | Must |
| FR-08 | Let users add, select, resize, split, and remove zones. Zones must remain a gapless partition (non-overlapping, no uncovered usable area). | Must |
| FR-09 | Give the selected zone a clear visual state and expose its dimensions or relative size. | Must |
| FR-10 | Let users assign an app to a zone by drag and drop. | Must |
| FR-11 | Provide click-to-select-zone then choose-app as a non-drag alternative. | Must |
| FR-12 | Show assigned app identity in the zone and in the app-assignment tray. | Must |
| FR-13 | Allow an app assignment to be cleared or moved to another zone. An app may occupy at most one zone per layout. | Must |
| FR-14 | Let the user choose which connected display the layout targets, including per-setup targets for **Regular** and **Work** setups. | Must |
| FR-15 | Provide a visible save action and indicate unsaved changes. | Must |
| FR-15a | Provide **Capture from screen** to record live window geometry on the selected display and snap it into a gapless, editable draft. | Must |
| FR-15b | Provide **Screen blocking** to shield non-target displays or designated blackout zones with a dismissible dark overlay (for focus or screen-sharing privacy) without quitting or minimizing apps. | Must |
| FR-16 | Before any saved layout changes windows, show a preflight with target display, planned window-to-zone moves, missing apps/windows, and ambiguous matches. | Must |
| FR-16a | Let the user cancel from preflight without moving any windows. | Must |
| FR-16b | For ambiguous multi-window apps, require an explicit window choice in preflight or leave that assignment unmoved. | Must |

### Applying and persistence

| ID | Requirement | Priority |
|---|---|---|
| FR-17 | Persist layouts and preferences in the system config under `~/.config/coffer/` across app launches. | Must |
| FR-17a | Use a versioned, human-readable format (JSON or TOML—pick one and document it) suitable for diffing in git. | Must |
| FR-17b | Detect external config changes; validate; reload on success; retain last-known-good and surface errors on failure. | Must |
| FR-17c | Write config updates atomically and keep a last-known-good backup. | Must |
| FR-18 | Apply an existing layout to matching open app windows on its target display. | Must |
| FR-19 | Do not launch applications that are not running. Do not apply layouts automatically on display connect/disconnect, wake, or window open. | Must |
| FR-20 | Report a summary of successful and failed window moves. | Must |
| FR-20a | Capture pre-apply geometry and offer a best-effort undo for the most recent layout application. | Must |
| FR-20b | Optionally bring matched layout windows forward on apply without hiding, minimizing, or quitting other apps (soft focus). | Should |
| FR-21 | Allow a configurable global shortcut for opening the picker and applying layouts. | Should |
| FR-22 | Refresh display mapping when screens are connected, disconnected, or rearranged. | Must |
| FR-22a | Resolve displays using the display-identity rules in §8; if unresolved, ask once and remember the choice on the layout. | Must |
| FR-22b | Export a saved layout to a standalone file and import a layout file as a new library entry without silent overwrite. | Should |

### Permission and settings

| ID | Requirement | Priority |
|---|---|---|
| FR-23 | Show Accessibility permission status and a direct route to macOS settings. | Must |
| FR-24 | Explain why permission is needed before the user grants it. | Must |
| FR-25 | Allow users to customize shortcuts and launch-at-login preference (stored in system config). | Should |
| FR-26 | Provide a compact menu bar popover with saved layouts, quick placements, layout picker, Capture, and Edit layouts. | Must |
| FR-27 | Open the canvas editor on a larger surface suitable for direct zone manipulation; do not confine editing to the compact quick-action popover size. Prefer menu-bar-anchored presentation; fall back to a detachable utility panel if expand-in-place fails the Phase 0 spike. | Must |
| FR-28 | Provide a configurable shortcut to open or close the editor; propose ⌥⌘D as the default. | Should |
| FR-29 | Reveal the system config folder from Settings / Help so power users can find it quickly. | Should |

## 7. Interaction and visual requirements

- The display canvas is the editor's dominant region—not a Settings table of rows.
- App assignments are adjacent to the canvas, in a tray below it.
- Zones are labeled with the assigned app and a zone identifier or position.
- Assignment is possible by drag and drop or by selecting a zone then choosing an app.
- The header carries layout name, display selector, and access to Capture; do not use a wide permanent sidebar that materially reduces canvas space.
- Keep the primary action (“Save layout”) visually clear.
- Provide visible focus and selection states, keyboard operation, and accessible labels for controls.
- Reflow the editor at smaller editor sizes; do not hide the only method to assign an app.
- Match native macOS conventions and support light and dark appearances.
- Keep the status item and quick-action popover visually compact (quick actions only).
- Size the layout editor for real canvas work: target about 520 × 560 points minimum content area, reflowing canvas and assignment tray. Do not treat ~360 × 340 as the editor budget.
- Keep the editor presentation utility-like (anchored or detachable panel), not a full document window.
- Config reload failures must be human-readable (path, schema issue, how to fix or restore).

## 8. Data model, config, and matching rules

### System config (MVP)

Canonical location:

```text
~/.config/coffer/
  config.<ext>          # preferences, shortcuts, schema version
  layouts/              # one file per layout OR a single layouts collection—pick one approach and keep it stable
  backups/              # last-known-good snapshots after successful validation
```

If `~/.config/coffer/` cannot be created, fall back to the app Application Support directory and surface the active path in Settings. Prefer `~/.config/coffer/` whenever possible for dotfiles conventions.

Config contents:

- Schema version for migration.
- Preferences (soft focus default, launch-at-login, UI prefs).
- Shortcut bindings.
- Saved layouts: stable IDs, names, timestamps, display references, normalized zones, app assignments (bundle IDs), optional per-layout shortcut / soft-focus flag.

Rules:

- GUI reads and writes this config; there is no second hidden source of truth.
- Human-readable format only (JSON or TOML). Document the choice in-repo.
- Stable key ordering / formatting where practical so git diffs stay reviewable.
- Invalid external edits never wipe a previously valid library: validate → swap, or keep last-known-good and report.

### Display identity (MVP)

1. Prefer a stable display UUID / system display identifier when available.
2. Else match on localized name + resolution + scale factor.
3. If still unresolved at apply time, ask the user to choose a display once, persist that choice on the layout, and use it until the original display returns or the user changes it.
4. Never silently retarget a layout to a different display without confirmation.

### App and window matching (MVP)

1. One app may be assigned to at most one zone per layout.
2. If the assigned app has exactly one eligible window on the target display, use that window.
3. If the assigned app has multiple eligible windows, treat the assignment as ambiguous: list candidates in preflight; move only after explicit user selection; otherwise leave that assignment unmoved. Do not silently prefer frontmost among many.
4. Do not match on window title substring or regex in MVP.
5. Do not support assigning multiple windows of the same app to different zones in MVP.
6. Do not persist transient window positions as user data unless required for capture drafts, undo, or restoring a deliberate layout-editing session.

### Zone geometry (MVP)

- Zones are axis-aligned rectangles in normalized usable-display coordinates.
- Zones must be non-overlapping, of nonzero size, and collectively cover the full usable display (gapless partition). Validation rejects overlaps, gaps, and out-of-bounds geometry.
- Unassigned zones are allowed; they simply do not move a window on apply.
- Capture must snap proposed window frames into a valid gapless partition before presenting the draft (best-effort; user can edit afterward).

## 9. Non-functional requirements

- **Reliability:** Window operations are best-effort and failures are visible; one failed window must not prevent other eligible windows from moving.
- **Privacy:** Layouts and settings are local in MVP. Do not collect window titles or usage analytics by default. Config and export files contain layout geometry and app identity, not window titles.
- **Performance:** Opening the menu bar picker and rendering the editor should feel immediate for typical use.
- **Low overhead:** Do not poll windows on a timer. Discover windows when the user opens the picker, requests an apply preview, captures, or invokes a placement action. Use system notifications for display or app lifecycle changes where useful—never to auto-apply layouts. File-system observation of the config directory is allowed. Keep launch-at-login off by default and optional.
- **Accessibility:** Main flows work with keyboard and VoiceOver labels; drag and drop has a non-drag alternative.
- **Compatibility:** Support macOS 14 Sonoma and later; degrade gracefully when a system API or app window cannot be controlled.
- **Recovery:** Keep a clear Undo action for the most recent saved-layout application, restoring prior geometry where the implementation can do so safely. Keep last-known-good config backups for file recovery.
- **Small footprint:** Keep undo to one in-memory layout-apply transaction; do not add a persistent history database in the MVP.
- **Safety:** A saved layout application is never committed without a preflight preview and user confirmation. Apply never launches, hides, minimizes, or quits unrelated apps.

## 10. Error and edge states

- Accessibility access not granted or revoked while Coffer is open.
- No eligible focused window.
- Target app is not running or has no eligible window.
- App has multiple windows and assignment is ambiguous.
- Target display disconnected or geometry changed.
- Shortcut registration conflict.
- A window refuses a position or size change.
- Partial layout success.
- Apply preflight contains missing or ambiguous windows.
- Undo is unavailable because prior geometry could not be captured or a window has since closed.
- Duplicate layout name.
- Unsaved edits when switching layouts or closing the editor.
- Guided setup with an empty app tray (no running apps to assign).
- Capture finds no eligible windows on the selected display.
- Capture cannot produce a clean partition without user edits.
- Config path missing or not writable; fallback path in use.
- External config edit failed validation (show path + reason; keep last-known-good).
- Concurrent GUI save vs external edit conflict (prefer documented resolution: reload prompt if editor dirty; auto-reload if clean).
- Import file invalid, wrong schema version, or name collision.
- Overlapping, gapped, or otherwise invalid zone geometry rejected on save.

Each state should explain what occurred, preserve the user's saved layout, and offer an appropriate next action.

## 11. MVP acceptance criteria

1. A user can create a named layout with at least three zones that gaplessly partition the display and save it.
2. A user can assign an app to a zone using both drag/drop and the non-drag flow.
3. The editor clearly shows zone geometry and app assignments before application.
4. A user can capture the current display arrangement into an editable canvas draft and save it as a layout.
5. Layouts and preferences persist in `~/.config/coffer/` (or the documented fallback) and reload after quit/relaunch.
6. An external valid config edit is picked up safely; an invalid edit does not destroy the last-known-good library.
7. A saved layout can be applied to supported open windows and the target display.
8. When some moves fail, successful moves remain applied and Coffer identifies the failures.
9. A user can choose standard halves, quarters, and centered (~60% usable area) for the focused window.
10. Missing Accessibility access is detected and explained without a dead-end flow.
11. A disconnected or changed display does not corrupt saved layouts; unresolved displays prompt for a choice that can be remembered.
12. The editor remains usable for canvas work (about 520 × 560 content area) and in light and dark appearance.
13. A first-time user can follow guided setup to create a starter layout; empty app tray still allows saving zones and skipping apply.
14. Before a layout is applied, the user can review planned moves, missing apps/windows, and ambiguous matches, then cancel without side effects.
15. Ambiguous multi-window assignments require an explicit preflight choice or remain unmoved.
16. After an application, the user can invoke Undo and Coffer restores captured prior geometry for windows that remain available.
17. Applying a layout never auto-launches apps and never hides/minimizes/quits unrelated apps; no ambient apply triggers exist.
18. The compact menu bar popover exposes primary quick actions and saved layouts.
19. Choosing Edit layouts opens the larger editor surface; the configured shortcut toggles the editor.

## 12. Deferred decisions

- Final product name and icon.
- JSON vs TOML for the canonical config format (decide in Phase 1; document in-repo).
- Single `layouts.json` vs one-file-per-layout under `layouts/` (decide in Phase 1; prefer whichever diffs cleaner).
- Whether post-MVP should add minimize/hide/quit quick actions or optional “evict others” modes.
- Whether a later release may assign multiple windows from one app to different zones.
- Whether title-based matching belongs in a power-user mode later.
- Whether ambient triggers belong behind an explicit advanced opt-in later (default remains off forever unless reconsidered).
- Whether initial release needs automatic launch-at-login (preference may exist; default remains off).
- Final default shortcut mappings for standard placement actions.
- Distribution and signing/notarization approach (document before packaging).
- Exact UI for remembering display fallback (inline preflight control vs settings).
- Capture algorithm details (how aggressively to snap irregular window frames into a tiling).

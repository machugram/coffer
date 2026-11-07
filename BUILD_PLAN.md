# Cursor Build Plan — Coffer for macOS

Use this document with [PRD.md](PRD.md) and [SPEC.md](SPEC.md) as the implementation brief. Build a lightweight native macOS MVP in small, reviewable steps.

**Product distinction:** canvas-first gapless workspaces power users can see, version (`~/.config/coffer/`), and trust (capture → refine, preflight, undo)—not snap density, ambient automation, or a full tiling-WM lifestyle. Do not build minimize/hide/quit, auto-apply triggers, title regex, or “evict other apps” in MVP.

## Instructions for Cursor

1. Inspect the repository and existing project instructions before changing files. The current workspace may be empty; if so, create a native macOS SwiftUI project in the repository root.
2. Keep the product native Swift/SwiftUI, using AppKit only where system integration requires it. Target **macOS 14 Sonoma** and later.
3. Implement the MVP in the sequence below. Keep each step buildable and describe changed files and known limitations at the end of each step.
4. Do not introduce cloud services, accounts, analytics, AI, minimize/hide/quit actions, ambient layout triggers, or launching assigned apps during layout application. Layouts stay local; applying layouts targets already-running apps. If launch-at-login is included, keep it optional and off by default.
5. Keep window-control failures explicit and recoverable. Never imply that every third-party app is controllable.
6. Preserve the non-drag app-assignment flow and keyboard access throughout editor implementation.
7. Use the PRD acceptance criteria as the completion checklist. Do not treat a visual mock as a finished window manager.
8. Keep runtime work event-driven and on-demand. Do not add recurring polling, background analytics, cloud sync, or a persistent undo history.
9. Follow locked matching rules from PRD §8: one app per zone; ambiguous multi-window apps require preflight choice; display identity UUID → name/resolution/scale → ask-and-remember; gapless zone partitions; no title regex.
10. Treat `~/.config/coffer/` as the source of truth for layouts and preferences. No second hidden store. Support atomic writes, last-known-good backups, and safe reload of external edits.

## Phase 0 — Repository skeleton and MenuBarExtra spike

- Inspect the repository, build setup, and any `AGENTS.md` or local instructions.
- If empty, create a macOS app target centered on a menu bar presence (macOS 14+).
- Implement a **compact** quick-action popover from the status item.
- Spike the layout editor presentation before locking UI code around it:
  - Prefer a menu-bar-anchored larger panel (~520 × 560 content area).
  - Verify focus, outside-click dismissal, keyboard, and VoiceOver behavior.
  - If expand-in-place is unreliable, switch to a detachable utility panel. Do not open a document-style main window.
  - Do **not** use ~360 × 340 as the editor size budget.
- Establish a small source layout such as:
  - `App/` — app lifecycle, menu bar, window scenes.
  - `Features/LayoutEditor/` — editor views and view models.
  - `Features/QuickActions/` — placement picker and standard actions.
  - `Features/Permissions/` — Accessibility status and onboarding.
  - `Core/Layouts/` — layout models, `~/.config/coffer` persistence, validation, import/export.
  - `Core/WindowManagement/` — display geometry and Accessibility window adapter.
- Use a single source of truth for app state; avoid putting window-management logic in SwiftUI view bodies.
- Keep the working product name configurable; “Coffer” is only a placeholder.

**Done when:** The app builds, launches as a menu bar utility, the compact popover works, and the editor presentation path (anchored or detachable) is chosen with spike notes recorded in the step summary.

## Phase 1 — Layout model and system config file

Implement versioned, human-readable models before building complex editor behavior. Decide JSON vs TOML and single-file vs `layouts/` directory in this phase; document the choice in-repo.

Suggested model responsibilities:

- `SavedLayout`: stable ID, name, target display reference, remembered display fallback, zones, app assignments, optional shortcut, optional soft-focus flag, schema version, timestamps.
- `LayoutZone`: stable ID, normalized rectangle, label/order.
- `AppAssignment`: zone ID and app identity (bundle identifier when available; retain a display label for UI). Enforce one assignment per app per layout.
- `DisplayReference`: stable UUID when available, plus name/resolution/scale fallback fields and optional user-confirmed remapping.
- `CofferConfig`: preferences, shortcuts, schema version, and layout collection references.

Requirements:

- Persist under `~/.config/coffer/` by default (`config.<ext>`, layouts, `backups/`). If unwritable, fall back to Application Support and expose the active path.
- Validate unique IDs, nonzero zone sizes, bounds within the unit display rectangle, **non-overlapping zones**, and **full coverage** of the usable unit rectangle (gapless partition within a small epsilon).
- Reject saving layouts that assign the same app to multiple zones.
- Atomic writes; retain last-known-good backups; never replace a valid library with an invalid parse.
- Watch or poll-on-activate the config path for external edits; validate; reload when the in-memory editor is clean; prompt when dirty.
- Add a schema version and a migration entry point even if the first version needs no migration.
- Cover model validation, config round-trips, invalid-reload retention of last-known-good, and duplicate-app / overlap / gap rejection with unit tests.
- Stub standalone export/import types early (same schema) even if UI lands in Phase 6.

**Done when:** Create, rename, duplicate, delete, save, and reload layouts persist via `~/.config/coffer/`; external valid edits reload; invalid edits keep last-known-good; validation tests pass.

## Phase 2 — Canvas-first layout editor

Build the editor interaction and model updates using preview/simulated display data before connecting live window placement.

UI structure:

- Header: layout name, compact display selector, Capture action, unsaved-change indication.
- Main canvas: scaled display preview with visible zone boundaries and assigned app names (dominant region).
- Zone tools: add zone, split/adjust selected zone, remove zone, reset. Keep these near the canvas. Split/resize must preserve a gapless partition.
- Assignment tray: app chips below the canvas, showing their zone assignment; include Add app and unassigned state. Empty tray must explain that running apps appear when available.
- Footer: Preview and Save layout actions; show shortcut if configured.
- Saved layout switching should use a compact picker or list that does not permanently narrow the canvas.

Interaction requirements:

- Create, select, resize, split, and remove zones. Store normalized geometry, not pixel coordinates. Editing operations maintain gapless coverage.
- Drag an app chip to a zone. Also support selecting a zone, then selecting an app chip to assign it. Moving an assignment clears the previous zone.
- Clearly mark the selected zone, drop target, unassigned app, and unsaved changes.
- Handle name collisions and confirm destructive deletion.
- Reflow for the larger editor size, light/dark appearance, keyboard navigation, and VoiceOver labels.

**Done when:** All layout editing and assignment flows work against local preview data, persist correctly, and satisfy PRD criteria 1–3 and 8.

## Phase 3 — Permission, adapter, setup profiles, capture, and first real window move

- Implement a focused Accessibility permission explainer with a button to open the relevant macOS privacy setting.
- Detect permission status on launch and refresh when the app becomes active again.
- Isolate system operations behind a small `WindowManaging` adapter/protocol so editor state does not depend on Accessibility API details.
- Add unit tests against a fake adapter for permission-denied, no-window, and move-failure outcomes.
- Support **Regular** and **Work** setup profiles so each layout can bind which screen it targets in each setup.
- Implement **Screen blocking**: allow blocking other displays or blackout-flagged zones with a clean, one-click / `Esc`-dismissible dark shield (focus + screen-sharing privacy without evicting apps).
- Enumerate eligible windows for running apps and capture enough identity to match assignments safely (bundle ID + window identity; not title matching).
- Implement **Capture from screen**: read live window geometry on the selected screen via Accessibility and snap it into a gapless editable draft on the canvas.
- Enumerate windows only when needed for a user-requested action, capture, or preflight. Do not run a periodic polling loop.
- Resolve display usable bounds and coordinate conversions in one place. Keep normalized model geometry separate from system screen coordinates.
- **Smoke-test Accessibility early:** wire standard focused-window placements (left/right/top/bottom half, quarters, centered) end-to-end.
- Apply window position and size changes one window at a time; collect per-window results and continue after an individual failure.
- Avoid collecting or logging window titles unless needed for an explicitly user-visible disambiguation label in preflight.

**Done when:** Permission states are understandable; Regular/Work screen mappings persist; Capture from screen builds a gapless draft; fake-adapter tests pass; the app moves the focused window with standard placements and reports failures without crashing.

## Phase 4 — Capture and apply saved layouts

- Implement **Capture current arrangement**:
  - Enumerate eligible windows on the selected display.
  - Propose a gapless zone partition and app assignments as an editable draft (never silent overwrite).
  - If no eligible windows exist, explain and leave the user on a blank/starter partition.
- Resolve the target display with UUID → name/resolution/scale → ask-and-remember. Never silently retarget.
- Find already-running windows for assigned apps. Do not launch missing apps.
- Build an apply preflight that maps each intended zone to its candidate window. Show the target display, planned moves, missing apps/windows, and ambiguous assignments.
- If an app has multiple candidate windows, require an explicit preflight selection or leave that assignment unmoved.
- Do not change any windows until the user confirms the preflight. Allow cancellation with no side effects.
- Convert each normalized zone to the selected display's usable screen rectangle.
- Immediately before moving anything, capture each eligible window's prior position and size as one undo transaction.
- Apply every eligible move and show a concise summary of successes, missing apps, ambiguous windows, and failures.
- Optional soft focus: after successful moves, bring matched windows forward without hiding/minimizing/quitting others.
- Preserve saved layout data on partial failure.
- Provide Undo for the most recent layout application. Restore captured geometry for windows that remain available and report any that could not be restored.
- Keep this undo transaction in memory only; do not build a history store for MVP.
- Confirm there is **no** code path that applies layouts on display connect, sleep wake, or window open.

**Done when:** Capture produces an editable draft; a saved layout has a no-side-effect preflight; apply reports partial failures and offers best-effort undo (PRD criteria 4–6, 10, 13–16).

## Phase 5 — Quick placement and menu bar flow

- Complete standard actions: left/right half, top/bottom half, four quarters, and centered (~60% usable width and height).
- Provide a compact keyboard-first picker with clear placement previews and shortcut hints.
- Keep the compact menu bar popover focused on layout picker, saved layouts, standard placements, Capture, and Edit layouts. Edit layouts opens the larger editor surface chosen in Phase 0.
- Add a configurable shortcut to toggle the editor; propose ⌥⌘D as the default and validate it for conflicts.
- Add configurable shortcuts, validate shortcut registration, and show conflicts or registration failures.
- Make the menu bar path usable when a global shortcut cannot be registered.
- Do **not** implement Minimize window or ambient triggers in MVP.

**Done when:** Standard placements work for the focused eligible window and saved layouts are discoverable from the menu bar (PRD criteria 7, 9, and 17–18).

## Phase 6 — Finish, share, compatibility, and release readiness

- Add a short guided first-run flow that offers blank split or capture-from-screen; lead to one successful apply when apps are available; if the app tray is empty, allow saving zones and skipping apply.
- Implement export/import of a single layout file (Should): new ID on import; name-collision handling; schema version check; writes through system config.
- Soft-focus toggle in settings or per-layout (Should) if not finished in Phase 4.
- Add Reveal Config Folder (Should) in Settings/Help.
- Keep launch-at-login optional and off by default. Avoid background services not required for menu bar actions.
- Complete empty, loading, permission, no-window, missing-app, ambiguous-match, display-disconnected, shortcut-conflict, unsaved-change, empty-tray, capture-empty, config-invalid, import-invalid, and partial-success states.
- Verify the create → capture → save → quit/reopen → apply → undo loop on macOS 14+.
- Verify a single display and a multi-display arrangement, including a display disconnect/reconnect and remembered fallback.
- Verify both drag and non-drag assignment, keyboard access, larger editor size, gapless editing, and light/dark appearance.
- Confirm app identity and display matching behavior in the UI where the app needs user choice.
- Document signing/notarization requirements and known limitations before packaging.
- Ensure `WindowManaging` fake-adapter tests and layout validation tests remain green.

**Done when:** The PRD MVP acceptance criteria are satisfied or explicitly marked with a concrete blocker and mitigation.

## Phase 7 — Performance hardening and zero-jank execution

- Set a strict per-app Accessibility Mach IPC timeout (`AXUIElementSetMessagingTimeout(..., 0.20)`) so an unresponsive or paused third-party app never blocks Coffer for macOS's default 6-second timeout.
- Scope `enumerateEligibleWindows(bundleIdentifiers:)` during preflight, apply, and undo so Coffer only queries the apps actually assigned in the active layout (cutting cross-process AX IPC calls by 85–90%).
- Keep canvas divider drag-resizing (`ZonePartitionEngine.setInteriorBoundary`) allocation-free and smooth at 120Hz ProMotion frame rates.
- Ensure 0% idle CPU when no menu-bar or editor action is running.

**Done when:** Scoped enumeration and 200ms AX timeout are active in `WindowManaging`, and all unit tests pass in under 150ms.

## Phase 8 — Student & Educator discount, licensing, and distribution

- Offer a **70% Student & Educator Discount** ($5 one-time Student License vs. $15 Standard Indie License for up to 3 Macs; free build-from-source remains open).
- Support automatic `.edu` / academic email and **GitHub Student Developer Pack** verification at checkout (Polar.sh / Lemon Squeezy).
- Add a clean in-app `License & Student Pass` sheet (`Config & Tools → Student & Indie License…`) and a Student Discount section on the marketing page (`site/index.html`).
- Package a Developer-ID-signed and notarized `.dmg` + Homebrew Cask (`brew install --cask coffer`) so users never encounter ad-hoc TCC CDHash resets.

**Done when:** Student discount pricing and verification flow are documented on the product page and in the project roadmap.

## Phase 9 — Next-generation fluid UI & UX polish

- Direct canvas divider drag handles (`CanvasDivider`) with live pixel + percentage readouts.
- Configurable inter-zone & screen-edge **breathing gap / padding** (`0pt`, `4pt`, `8pt`, `12pt`) for users who like subtle desktop margins around tiled windows while preserving gapless proportional math.
- Drag `.app` bundles directly from Finder/Dock onto canvas zones in addition to the running-app tray.
- Animated spring transitions on the canvas when switching presets, undoing, or triggering Smart Clamped-Window Reflow.
- Quick one-click **Flash on Monitor** & **Show on Monitor** live zone projection for multi-monitor setups.

**Done when:** Direct divider dragging, live physical monitor overlays, and visual polish are active in the editor.

## Phase 10 — Local MCP server (`coffer-mcp`) & AI / agentic workspace workflows

Keep the core macOS app lightweight and account-free while exposing Coffer to AI coding agents (Cursor, Claude Desktop, Windsurf, CLI agents) through a local **Model Context Protocol (MCP)** server (`coffer-mcp`) that reads/writes `~/.config/coffer/` and triggers Coffer actions locally:

- **MCP Tools (`coffer-mcp` over stdio, implemented in `Coffer/Core/MCP/CofferMCPTools.swift`):**
  - `coffer_inspect_desktop_topology` — returns the live multi-monitor map (left-to-right physical order, UUIDs, resolutions, active `Regular` / `Work` profile), visible apps on each monitor, and minimized apps in the Dock.
  - `coffer_tether_companion_window(anchorApp, companionApp, companionOnRight?, companionRatio?)` — docks a companion app (Simulator, Safari, Terminal) right beside the user's active anchor app (e.g. Cursor) on the same monitor without disturbing other monitors.
  - `coffer_stage_task_workspace(taskName, apps[], onScreen?, primaryRatio?)` — stages 1–4 apps into an optimal gapless partition for an agent task without requiring coordinate math from the LLM; unminimizes Dock windows and captures a restore checkpoint.
  - `coffer_diagnose_layout_fit(layout, screen)` — detects min-width clamping (e.g. OrbStack 600px vs 480px zone) and proposes auto-reflowed gapless splits.
  - `coffer_focus_session(keepVisibleApps[], shieldOtherDisplays?)` — stages only the needed apps for a recording, screen share, or deep-work session and raises non-destructive Screen Blocking shields on secondary monitors.
  - `coffer_snapshot_and_codify(name, profile)` — captures live window geometry on a display, snaps it into a validated gapless partition, and writes `~/.config/coffer/layouts/<id>.json`.
  - `coffer_restore_checkpoint()` — clears active Screen Blocking shields and restores exact pre-task window geometry across monitors.
- **AI-assisted workflows (zero cloud lock-in):**
  - **Natural-language → Validated Gapless Layout:** Ask Cursor or Claude *"Create a Coffer workspace for iOS debugging on my right Dell monitor: Cursor 50% left, Simulator 25% middle, Safari + Terminal stacked 25% right"* → validated and written straight to `~/.config/coffer/layouts/ios-debug.json`.
  - **Context-Aware Agent Stage Setting:** When a Cursor agent starts a `browser-use` or iOS Simulator verification task, it can call `coffer_apply_workspace` to put Cursor and the browser/Simulator side-by-side automatically, then `coffer_undo()` when finished.
  - **Smart Layout Recommender from Capture History:** Analyze local captured drafts on-device to suggest a `Regular` (laptop) vs. `Work` (dual-monitor) layout pair.

## Phase 11 — macOS Focus Mode & Time-of-Day Workspace Sync (`feature/focus-mode-and-time-sync`)

Sync workspaces with macOS Focus Modes (`Work`, `Deep Work`, `Do Not Disturb`, `Personal`, `Evening`) and Time-of-Day windows without adding background polling:

- **Per-Layout `FocusScheduleRule` in `~/.config/coffer/layouts/<id>.json`:**
  - `focusMode`: `.none | .work | .deepWork | .doNotDisturb | .personal | .evening`
  - `startHour` & `endHour` (`0...23`, supporting both daytime `09:00–17:00` and overnight `21:00–03:00` windows)
  - `preferredSetupProfile`: automatically switches `Regular` ↔ `Work` screen routing when triggered
  - `autoShieldOnFocus`: optionally raises Screen Blocking shields on secondary monitors when entering Focus
- **Zero-Polling On-Demand Recommendation:**
  - Opening the menu bar popover evaluates the current local hour and active Focus Mode on demand, badging the matching layout with **`RECOMMENDED NOW`**.
- **Native macOS Shortcuts & CLI Hook (`coffer://focus?mode=work` / `./scripts/coffer focus work`):**
  - Connects directly to macOS **Shortcuts → Personal Automation → When Focus Mode turns on** so toggling Work or Do Not Disturb in macOS Control Center stages your workspace and screen shields automatically.

## Phase 12 — Multi-Window Same-App Assignments & Repo / Title Matching (`feature/multi-window-and-project-matching`)

Solve the *"two Cursor windows (`door` and `api`) or two Terminal windows in one workspace"* problem highlighted in [docs/WORKSPACE_STATE_AND_COMPETITORS.md](docs/WORKSPACE_STATE_AND_COMPETITORS.md):

- **Optional `windowTitleHint` on `AppAssignment` (`~/.config/coffer/layouts/<id>.json`):**
  - Each zone assignment can optionally specify `windowTitleHint` (case-insensitive substring / project / repo hint, e.g. `"door"`, `"staging"`).
- **Disambiguated Multi-Zone Same-App Validation (`LayoutValidator`):**
  - Continue rejecting accidental duplicate bundle IDs across zones when no `windowTitleHint` is provided.
  - Allow the same `bundleIdentifier` across multiple zones when each assignment has a distinct non-empty `windowTitleHint` (e.g. Cursor `"door"` on Left + Cursor `"api"` on Right).
- **Repo-Aware Preflight & Apply Resolution (`LayoutApplyCoordinator`):**
  - Automatically match candidate windows whose `disambiguationLabel` (window title) contains `windowTitleHint`.
  - Guarantee that a single `DiscoveredWindow.id` is never claimed by two different zones in the same layout apply.

## Phase 13 — Per-Zone Launch Targets & Cold-Start Preflight Launch (`feature/launch-targets-and-cold-start`)

Bridge the Monday-morning post-reboot cold-start gap without violating Coffer's "no surprise auto-launch" guarantee:

- **Optional `launchTarget` on `AppAssignment` (`~/.config/coffer/layouts/<id>.json`):**
  - Each zone assignment can store an optional `launchTarget` (local folder/repo path such as `~/Documents/door` or URL such as `http://localhost:3000`).
- **Explicit Cold-Start Launch in Preflight & CLI (`WindowManaging.launchApplicationIfNeeded`):**
  - Regular `Apply Now` never launches closed apps unannounced.
  - `ApplyPreflightSheetView` exposes a 1-click **Launch Missing Apps** button whenever `plan.missingApps` is non-empty, launching closed apps (and opening their `launchTarget` folder/URL if set) and refreshing preflight in place.
  - CLI & URL router support opt-in `coffer://apply?name=<layout>&launch=true` (`./scripts/coffer apply <name> --launch`).

## Phase 14 — Complete `CofferMCPDispatcher` & `scripts/coffer-mcp` Stdio Server (`feature/mcp-stdio-and-agent-tools`)

Turn Coffer's internal agent dispatcher into a complete local MCP server for Cursor, Claude Code, and Codex:

- **Implement `diagnoseLayoutFit` (`coffer_diagnose_layout_fit`) & `snapshotAndCodify` (`coffer_snapshot_and_codify`):**
  - `diagnoseLayoutFit`: checks assigned apps against the target monitor's pixel dimensions, detecting minimum-width clamping overflow and computing recommended normalized zone widths.
  - `snapshotAndCodify`: captures live windows on the active monitor into a validated gapless `SavedLayout`, binds it to the active `SetupProfile`, and persists it to `~/.config/coffer/layouts/<id>.json`.
- **`coffer://mcp/...` URL Routing (`CofferURLCommandRouter`):**
  - Route `coffer://mcp/tether`, `coffer://mcp/stage`, `coffer://mcp/diagnose`, `coffer://mcp/snapshot`, and `coffer://mcp/restore`.
- **Standalone `scripts/coffer-mcp` Stdio JSON-RPC 2.0 Server:**
  - Zero-dependency MCP server over `stdin`/`stdout` implementing `initialize`, `tools/list`, and `tools/call` over `~/.config/coffer/` and `coffer://` URL commands, including `coffer_project_to_airplay_tv`.

## Recommended Backlog (Phases 15–23 — Noted, Not Yet Built)

High-leverage next milestones identified from live hardware testing, the competitive intelligence audit ([docs/WORKSPACE_STATE_AND_COMPETITORS.md](docs/WORKSPACE_STATE_AND_COMPETITORS.md)), and the `coffer-mcp` / AirPlay workflows:

1. **Phase 15 — Visual Zone Inspector UI for `windowTitleHint` & `launchTarget`**
   - *Why:* `AppAssignment` already supports `windowTitleHint` (e.g. `"door"` vs. `"payments-api"` for two Cursor windows) and `launchTarget` (e.g. `"~/Documents/door"` or `"http://localhost:3000"`) in the JSON schema and runtime engine, but currently requires editing `~/.config/coffer/layouts/*.json` by hand.
   - *Scope:* Add two inline fields (`Window / Repo Hint` and `Launch Path / URL` with a folder picker) in `LayoutEditorView`'s zone inspector bar whenever a zone has an assigned app, plus a 1-click *"Grab title from active window"* button.

2. **Phase 16 — Visual Multi-Monitor Spanning Canvas Editor (`secondaryScreenSlices` UI)**
   - *Why:* `SavedLayout.secondaryScreenSlices` and `LayoutApplyCoordinator.executeSpanningLayouts` already execute multi-screen workspaces and merge them into a single 1-click Undo transaction, but the canvas editor currently edits one target display per layout.
   - *Scope:* Allow toggling **"Span across monitors"** in the Connected Monitors Strip so clicking Monitor 1, Monitor 2, or an AirPlay TV edits that screen's slice directly inside a single unified workspace file.

3. **Phase 17 — Native System-Wide Global Hotkey Engine (`Carbon RegisterEventHotKey`)** ✅
   - *Shipped:* `GlobalHotkeyCenter` registers `opt+cmd+d` (editor), `opt+cmd+z` (undo), `opt+cmd+b` (screen blocking), and each layout chord with Carbon `RegisterEventHotKey`. No Accessibility event tap and no idle timer. Test: `testGlobalHotkeyPlanRegistersEditorUndoBlockAndLayoutChordsWithoutDuplicates`.

4. **Phase 18 — AirPlay TV Presenter Mode & Confidential App Guard**
   - *Why:* When projecting apps onto a conference-room or living-room AirPlay TV (`coffer_project_to_airplay_tv`), notifications or stray windows from Slack, Mail, iMessage, or 1Password can accidentally appear on the TV.
   - *Scope:* Add a `confidentialBundleIDs` guard list + **Presenter Split Mode**: automatically keep private comms apps pinned to the MacBook's built-in Retina display, project only the demo/dashboard zones onto the AirPlay TV, and optionally stage speaker notes + terminal on the laptop.

5. **Phase 19 — Non-Destructive "Clean Stage" (`otherWindows`: leave / park / shield)**
   - *Why:* Raycast Create Layout ships **Other Windows** (`None` / `Minimize Others` / `Close Others`) as a per-layout field that syncs and exports with the layout. Applying a 2-app Coffer workspace over 12 clutter windows still leaves the other 10 visible. Close Others is rejected (destructive; unsaved-document prompts). See [docs/WORKSPACE_STATE_AND_COMPETITORS.md §5](docs/WORKSPACE_STATE_AND_COMPETITORS.md).
   - *Scope:* Add per-layout `otherWindows: "leave" | "park" | "shield"` in `layouts/<id>.json`. `park` captures unassigned window frames/visibility into `LayoutUndoTransaction`, gently hides or minimizes them, and restores them on 1-click **Undo Apply**. `shield` reuses existing Screen Blocking.

6. **Phase 20 — Bidirectional Live WindowServer Bridge in `scripts/coffer-mcp`**
   - *Why:* `scripts/coffer-mcp` currently reads `~/.config/coffer/` directly and sends fire-and-forget `open -g "coffer://mcp/..."` commands to the app, but doesn't read back live `CGWindowList` / `NSScreen` frames or post-apply clamp diagnostics in the JSON-RPC response payload.
   - *Scope:* Have `CofferURLCommandRouter` write a lightweight atomic status/topology snapshot to `~/.config/coffer/.runtime-state.json` (or query CoreGraphics via `swift -e` fallback when `Coffer.app` isn't running) so `coffer_inspect_desktop_topology` and `coffer_diagnose_layout_fit` return live pixel coordinates, active AirPlay receivers, and exact `movedOutcomes` synchronously to the calling agent.

7. **Phase 21 — Typed `launch` on `AppAssignment` (folder / url / arguments)**
   - *Why:* Raycast's Argument dropdown is four kinds because they behave differently. Coffer's single `launchTarget` string cannot express `cursor -n ~/Documents/door --goto AppState.swift:10`, which is how you open the *right* window after a reboot when `windowTitleHint` has nothing to match yet.
   - *Scope:* Replace/extend `launchTarget` with `{ "kind": "folder" | "url" | "arguments", "value": "…" }` persisted on the assignment. `launchApplicationIfNeeded` uses `NSWorkspace.open([url], withApplicationAt:)` for folder/url and `OpenConfiguration.arguments` for CLI args. Keep Apply Now no-auto-launch; Preflight **Launch Missing Apps** and `coffer://apply?launch=true` remain the only opt-in paths.

8. **Phase 22 — Capture ceiling 8 + Add Visible Windows into the current draft** ✅
   - *Shipped:* `ScreenArrangementCapture.captureCeiling = 8` with validated 5–8 templates (main+2×2, 3×2, 3+4, 4×2). Editor **Add Visible Windows** fills empty zones without replacing the partition. MCP `coffer_stage_task_workspace` uses the same templates. Tests: `testCaptureCeilingEight…`, `testAddVisibleWindowsFillsEmptyZones…`. Canvas editor remains uncapped.

9. **Phase 23 — Relative `coffer://snap` geometry + post-apply live divider overlay**
   - *Why:* Raycast deeplinks accept `relativeWidth` / offsets, and adjacent tiles become a snap group whose shared edge stays draggable after apply. Absolute offsets and Apple snap-group APIs are rejected (they break the gapless invariant). Relative `0…1` snap URLs and a brief post-apply overlay *are* Coffer-shaped.
   - *Scope:* Support `coffer://snap?x=0&y=0&w=0.65&h=1` (normalized, usable-frame). After apply, flash/pin the physical-monitor overlay as live divider handles for ~3s and write nudged ratios back into the draft. Do not store per-window X/Y offsets.

## Architecture guidance

- **UI:** SwiftUI for compact popover and larger editor (anchored or detachable per Phase 0). Keep editor state in observable view models; avoid a document-style main editor window and avoid Settings-table layout editing.
- **System integration:** AppKit/Accessibility behind a `WindowManaging` abstraction with a fake test double. Keep the view model testable without moving real windows.
- **Geometry:** Use normalized rectangles in saved data; convert to display coordinates only at application time. Centralize display coordinate and usable-area calculations. Reject overlapping or gapped zones. Provide helpers that keep splits gapless.
- **Capture:** Pure function from enumerated window frames → proposed `SavedLayout` draft; unit-test with fixtures; always user-editable afterward.
- **Persistence:** Versioned human-readable models under `~/.config/coffer/` as source of truth (Application Support fallback only if needed). Atomic writes + last-known-good backups. Keep persistence behind a repository type. Reuse the same schema for standalone export files.
- **Errors and preflight:** Return typed per-window outcomes (moved, app not running, no eligible window, ambiguous match, permission missing, position rejected, size rejected, display unavailable). Use the same plan object to render preflight and execute only after confirmation.
- **Matching:** One app → one zone; multi-window apps are ambiguous until the user selects a candidate in preflight; no title regex.
- **Undo:** Capture prior geometry immediately before confirmed application and store a single local in-memory undo transaction. Invalidate or partially disable undo if windows close or become inaccessible; never claim guaranteed restoration.
- **Idle behavior:** Do not poll windows on a timer. Enumerate on user action and subscribe only to system events needed to keep display choices current—never to auto-apply.
- **Concurrency:** Keep UI updates on the main actor. If system calls or enumeration are moved off-main, isolate results and return them safely to UI state.

## Definition of done

- The app builds for macOS 14+.
- The canvas-first editor creates and persists a gapless custom layout on a usable larger surface.
- Layouts and preferences round-trip through `~/.config/coffer/`; invalid external edits keep last-known-good.
- Capture current arrangement produces an editable draft that can be saved.
- App-to-zone assignment works with drag and with click/select; one app per layout.
- A saved layout applies to supported open windows on the chosen display.
- A preflight shows planned moves and problems before changing windows; cancel has no side effects; ambiguous matches require a choice.
- Window discovery happens on demand; no recurring idle polling or ambient apply triggers are present.
- The latest layout application can be undone for windows whose prior geometry is available.
- Standard halves, quarters, and centered (~60%) operate on the focused window.
- The compact menu bar popover exposes saved layouts and primary quick actions; Edit layouts opens the larger editor; the configured shortcut toggles it.
- Permission, missing app/window, multi-display, empty-tray, capture-empty, and partial-failure states have useful user-facing recovery.
- No cloud, analytics, minimize/evict actions, auto-launch, or ambient layout triggers are present in the MVP.
- Layout validation tests and `WindowManaging` fake-adapter tests pass.
- Any incomplete PRD criterion is identified, with the implementation impact described.

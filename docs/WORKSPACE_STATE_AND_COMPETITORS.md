# 2026 Competitive Landscape & Workspace-Context Intelligence Report

**Product:** Coffer for macOS (`app.coffer.macos`)  
**Companion docs:** [Competitive Comparison](COMPETITIVE_COMPARISON.md) · [System Architecture](ARCHITECTURE.md) · [Engineering Blog](ENGINEERING_BLOG.md) · [ADRs](ADR.md) · [PRD](../PRD.md)

---

## 1. Market Segmentation: Three Jobs, Plus a New Layer Above

The macOS window and workspace management market splits into three traditional categories—plus a fourth **"workspace state & project context"** layer that has emerged around multi-repo development and AI coding agents:

| Layer | Job to be Done | Representative Products |
|---|---|---|
| **1. Single-Window Snappers** | Throw *one* focused window to a half, third, or quarter via hotkey or edge-drag | [Rectangle](https://rectangleapp.com/) (free/MIT), Magnet ($4.99), BetterSnapTool, Loop, macOS Sequoia+ built-in tiling |
| **2. Saved Multi-Window Layouts** | Arrange a named set of already-open windows into predefined zones on demand or display change | [Moom](https://manytricks.com/moom/) ($15), [Rectangle Pro](https://rectangleapp.com/pro/) (~$9.99), [Raycast Layouts](https://manual.raycast.com/window-management), [Panely](https://purplelink.llc/guides/best-window-managers-for-mac/) ($9.99), [BetterStage](https://betterstage.app/docs/workspaces), [Stay](https://cordlessdog.com/stay/) / [Putback](https://putback.app/mac-window-manager/) |
| **3. Always-On Tiling WMs** | Continuously tile every open window via tree/BSP rules and virtual workspaces | [AeroSpace](https://github.com/nikitabobko/AeroSpace) (TOML, no SIP), [yabai](https://github.com/koekeishiya/yabai) (BSP, partial SIP disable for advanced Spaces), [Amethyst](https://ianyh.com/amethyst/), Hammerspoon |
| **4. Workspace State & Project Context** *(Above the geometry layer)* | Rebuild project context across reboots or context switches: specific repo windows, launch arguments, browser profiles, Spaces, and coding-agent awareness | [TileOrg](https://www.tileorg.com/) ($29), [ShiftPlus](https://shiftplus.app/), [Cove](https://covemac.app/), [Ikuna](https://ikuna.app/), [Bunch](https://bunchapp.co/), [Raycast Layouts](https://manual.raycast.com/window-management) |

---

## 2. Deep Dive: Direct Layout Competitors

| Product | What It Does Well | Architectural & Product Gap vs. Coffer |
|---|---|---|
| **[Moom](https://manytricks.com/moom/)** ($15) | Classic layout snapshot memory; recalls window positions by hotkey/AppleScript; adapts across display sizes; custom grid + up to 61 chained actions | Layouts are configured in Settings forms or captured as raw coordinate snapshots—no visual gapless canvas editor, no `~/.config` git-diffable JSON, no preflight inspection, and no min-width neighbor reflow. |
| **[Rectangle Pro](https://rectangleapp.com/pro/)** (~$9.99) | Named app layouts, custom snap areas, title substring/regex matching, ambient triggers (display connect/disconnect, wake, window open), launch/hide/quit options | Settings-table configuration rather than a direct display canvas; stores state in `NSUserDefaults` plists / iCloud blobs rather than dotfiles; fire-and-forget apply with no preflight or multi-window undo transaction. |
| **[Raycast Window Management](https://manual.raycast.com/window-management)** (Free / Pro) | Built into a launcher developers already run; `Create Layout` arranges up to 8 windows per display; per-window **Argument** field (file/folder, URL, Quicklink, CLI args); shared-edge drag resize | Window management is one feature among hundreds inside a closed-source launcher; no gapless-partition invariant, no hardware-UUID Regular/Work setup profiles, no physical monitor zone overlay, and no non-destructive screen-blocking shields. |
| **[Panely](https://purplelink.llc/guides/best-window-managers-for-mac/)** ($9.99) | Lightweight snapping + saved layouts that restore when an external monitor reconnects | Restoration-first utility; lacks a visual partition editor, dotfiles persistence, or agent/CLI automation. |
| **[BetterStage](https://betterstage.app/docs/workspaces)** (Pro) | Stage Manager continuity across restarts, sleep, and display changes; named Saved Workspaces with optional "Open missing apps" | Coupled to Stage Manager workflows; continuity daemon model vs. Coffer's 0%-idle manual-intent architecture. |
| **[Stay](https://cordlessdog.com/stay/) / [Putback](https://putback.app/)** | Dedicated "restorers" that remember window coordinates per display topology and put windows back after unplugging/plugging monitors | Purely reactive restoration; not a workspace design tool. |

---

## 3. Deep Dive: The Layer Above Geometry (Project & Context Switchers)

These tools target a real pain point for software engineers: **a workspace isn't just *"Cursor on the left, Terminal on the right"*—it is *"which repo is open in Cursor, which terminal session belongs to this project, which URL or folder should open after a reboot, and which coding agent is running."***

| Product | Core Bet | Key Technical Mechanism |
|---|---|---|
| **[TileOrg](https://www.tileorg.com/)** ($29 once) | **Project-scoped window groups + coding-agent status** | Instead of matching only by app bundle ID, users group *specific windows* into named projects (`⌃⌥1…9`) and pane layouts that survive reboots. **Notable detail:** polls terminal process trees every 3s for `Claude Code`, `Codex`, `Gemini CLI`, `aider`, and `opencode`, displaying agent status in the menu bar (`⌃⌥A` jumps to the longest-waiting agent). |
| **[ShiftPlus](https://shiftplus.app/)** | **Apps + Spaces + Browser Profiles + Env** | Captures window geometry alongside macOS Space assignments (via private SkyLight APIs + synthetic Dock-swipe without disabling SIP), browser profiles (Chrome, Arc, Brave, Safari, Firefox), and per-workspace terminal env vars / AWS profiles. |
| **[Cove](https://covemac.app/)** | **`git stash` for the desktop** ("Capture / Park / Restore") | Saves apps, windows, browser tabs, open files, and Mission Control desktops into a Session, *closes* them when parked, and reopens them on restore. |
| **[Ikuna](https://ikuna.app/)** | **Deep app-state restore + Focus Shield** | Reopens apps, window positions, browser tabs, Finder folders, Terminal/iTerm2 working directories, and Zed projects/files; includes a Focus Shield similar to Coffer's screen blocker. |
| **[Bunch](https://bunchapp.co/)** (Free) | **Plain-text context files** | Declarative `.bunch` text files that launch/quit apps, open files/URLs, run shell/AppleScript hooks, and toggle Do Not Disturb / audio devices. |

---

## 4. Strategic Engineering Takeaways for Coffer

### Takeaway 1: Solve the "Two Cursor Windows / Two Terminal Windows" Problem (`feature/multi-window-and-project-matching`)
- **The Pain:** TileOrg's sharpest critique of app-based layout managers (Moom, Rectangle, Coffer MVP) is that a layout saying *"Cursor on the left, Terminal on the right"* breaks down when an engineer has two Cursor windows (`door` and `api`) or two Terminal windows open simultaneously, or wants two browser/editor windows side-by-side in the same layout.
- **Coffer's Response:**
  1. Add an optional **`windowTitleHint`** (case-insensitive substring / repo / project hint, e.g. `"door"`) on `AppAssignment` in `~/.config/coffer/layouts/<id>.json`.
  2. Keep `LayoutValidator`'s safety check that rejects accidental duplicate app assignments by default, **while allowing the same `bundleIdentifier` across multiple zones when disambiguated by distinct `windowTitleHint` values** (or explicit multi-window zone assignments).
  3. Upgrade `LayoutApplyCoordinator.buildPreflightPlan` so zones with a `windowTitleHint` automatically match the candidate window whose title contains that repo/project hint, and ensure no single `DiscoveredWindow` is ever claimed by two zones in the same apply pass.

### Takeaway 2: Bridge the Monday-Morning Cold-Start Gap Without Breaking the No-Surprise Rule (`feature/launch-targets-and-cold-start`)
- **The Pain:** Raycast Layouts and Bunch let a workspace specify *what folder or URL an app should open*. Pure window movers fail on Monday morning after a reboot (`0 moved · 4 not open`).
- **Coffer's Response:**
  1. Add an optional **`launchTarget`** (path such as `~/Documents/door` or URL such as `http://localhost:3000`) on `AppAssignment`.
  2. Preserve Coffer's core safety guarantee: regular `Apply Now` never launches closed apps behind the user's back.
  3. Add an explicit **"Launch Missing Apps"** action inside `ApplyPreflightSheetView` (and opt-in `coffer://apply?name=...&launch=true` / `./scripts/coffer apply <name> --launch`) that launches missing assigned apps via `NSWorkspace`, opens any configured `launchTarget` folder/URL, and refreshes the preflight plan in place.

### Takeaway 3: Turn `CofferMCPDispatcher` into a Real Local `coffer-mcp` Server (`feature/mcp-stdio-and-agent-tools`)
- **The Opportunity:** TileOrg proved that *"window management for developers running coding agents"* is a high-signal wedge—but TileOrg only polls process trees to watch agents. Coffer already has **intent-level spatial orchestration** (`CofferMCPDispatcher`).
- **Coffer's Response:**
  1. Complete all 7 tools in `CofferMCPDispatcher`, including concrete implementations for `coffer_diagnose_layout_fit` (`diagnoseLayoutFit`) and `coffer_snapshot_and_codify` (`snapshotAndCodify`).
  2. Expose `coffer://mcp/...` URL routing in `CofferURLCommandRouter`.
  3. Ship `scripts/coffer-mcp`—a zero-dependency stdio JSON-RPC 2.0 MCP server that Cursor, Claude Code, and Codex can register directly in `.cursor/mcp.json` to inspect desktop topology, tether Simulator/browser companions beside Cursor, diagnose min-width clamping, stage task workspaces, and restore checkpoints.

### Takeaway 4: What ShiftPlus's Release Notes Validate About Coffer's Architecture
ShiftPlus's 2026 release notes document real-world production failures that Coffer's architecture already prevents by construction:
1. **Accessibility Timeout Freeze:** ShiftPlus's launch HUD froze for nearly 60 seconds when Accessibility permission was missing or an app hung. Coffer gates on `AXIsProcessTrusted()` up front and enforces `AXUIElementSetMessagingTimeout(..., 0.20)` on every app element.
2. **Permission Step Data Loss:** Skipping permissions in ShiftPlus's onboarding discarded the user's configured workspace. Coffer's guided setup and canvas editor persist layouts to `~/.config/coffer/` independently of Accessibility trust.
3. **Loose App-Name Matching Bugs:** Matching app names by substring caused `"arc"` to match *Ledger Live* and mislabel Safari as Chrome. Coffer keys all assignments by canonical `bundleIdentifier`.

### Takeaway 5: What Coffer Should Deliberately *Never* Copy
1. **Private SkyLight Space APIs (`SLSManagedDisplaySetCurrentSpace` / `SLSRemoveWindowsFromSpaces`):** Break on macOS point releases (14.5 and 15+) and require synthetic Dock-swipe hacks.
2. **Per-App AppleEvents Tab Scraping:** Prompts the user with a separate macOS TCC Automation dialog for every browser and terminal (`" wants to control Google Chrome"`), eroding trust on first launch.
3. **3-Second Process-Tree Polling:** Violates Coffer's `0%` idle CPU contract. MCP tool calls from the coding agent itself are event-driven and zero-overhead when idle.

---

## 5. Raycast Create Layout — Steal / Adapt / Reject (2026-11-07)

Raycast's [Create Layout](https://manual.raycast.com/window-management) is **the same job Coffer already owns** — named multi-window apply — packaged as a launcher feature. The useful part is the **schema**, not the editor.

Source: [Raycast Manual → Window Management](https://manual.raycast.com/window-management) · [v1.80 Window Layout Improvements](https://www.raycast.com/changelog/1-80-0) · [v2.2 Create Layout From Current Windows + CLI args](https://www.raycast.com/changelog/windows/2-2) · [Cloud Sync](https://manual.raycast.com/cloud-sync)

### What Raycast actually ships

| Piece | Raycast's model |
|---|---|
| Ceiling | 8 windows per display |
| Geometry | Per-window **size + position + X/Y offset** (absolute points *or* % of display) |
| Cold start | Per-entry **Argument**: Quicklink / File or Folder / URL / CLI args |
| Clutter | **Other Windows**: `None` / `Minimize Others` / `Close Others` (close goes through the app so Save dialogs still appear) |
| After apply | Adjacent tiles become a **Windows-style snap group** — shared edge stays draggable |
| Capture | Save Current Layout + **Add Visible Windows** into an existing layout |
| Transport | Setting **syncs and exports with the layout**; Cloud Sync for Pro; `raycast://` deeplinks |

That last row is the real competitive move: a layout is no longer “geometry.” It is **geometry + what to open + what to do with everything else**, and that bundle travels with the layout.

### Steal (Coffer should take this)

**1. Typed launch arguments, not one string.**  
Coffer's `launchTarget` is already a path-or-URL string. Raycast split that into four kinds because they behave differently:

- folder → `NSWorkspace.open([url], withApplicationAt:)`
- URL → same, but scheme-based
- CLI args → `OpenConfiguration.arguments` (`cursor --goto file:line`, `code -n ~/repo`)
- Quicklink-equivalent → Coffer already has this as `coffer://`

Schema to add on `AppAssignment` (lives in `layouts/<id>.json`, not `config.json`):

```json
"launch": {
  "kind": "folder" | "url" | "arguments",
  "value": "~/Documents/door"
}
```

CLI args are the missing piece. `~/Documents/door` is not the same as `cursor -n ~/Documents/door --goto AppState.swift:10`. That is how you open the *right* Cursor window after a reboot, which `windowTitleHint` cannot do if the window does not exist yet.

**2. Other-windows policy as a per-layout field, not a global toggle.**  
Raycast proved this belongs on the layout. Coffer already planned it as Phase 19 (`parkUnassignedWindows`). Copy the *enum*, not the destructive options:

```json
"otherWindows": "leave" | "park" | "shield"
```

- `leave` — current default
- `park` — hide/minimize unassigned windows, restore on Undo (Raycast's Minimize Others, but reversible)
- `shield` — Coffer's existing Screen Blocking (Raycast has no equivalent)

Do **not** add Close Others. Raycast has to say “closing goes through the app so unsaved prompts still appear.” That is an admission it is dangerous. Coffer's PRD already rejected it.

**3. Raise Capture from 4 apps to 8.**  
Raycast's 8 is a product ceiling, not a technical one. Coffer's `ScreenArrangementCapture` currently caps at 4. Eight is the right “workspace” size (editor + terminal + browser + notes + simulator + two extras). Past that you are restoring a desktop dump, which is Cove/Ikuna's job.

**4. Add Visible Windows into an existing layout.**  
Capture today always creates a *new draft*. Raycast's “Add Visible Windows while editing” is better for “I already have Coding, now also put Simulator in the empty zone.” Cheap, high-leverage.

### Adapt (same idea, Coffer-shaped)

**Shared-edge drag after apply.**  
Raycast forms a native snap group so users can still drag the divider *after* the layout lands. Coffer applies once, then windows are independent. That is a real gap: users who nudge OrbStack after apply break the gapless partition with no way back except Undo + re-apply.

Coffer version: flash the existing physical-monitor overlay as **live divider handles** for ~3 seconds after apply (or pin it), writing the new ratios back into the draft. Do not try to join Apple's snap-group APIs — they are Windows-tiling imitation and fight the gapless invariant.

**Deeplinks with relative geometry.**  
Raycast's `raycast://customWindowManagementCommand?...relativeWidth=0.5&relativeXOffset=...` is a good agent/CLI primitive. Coffer already has `coffer://snap?placement=leftHalf`. Extend it:

`coffer://snap?x=0&y=0&w=0.65&h=1`

That is exactly what `coffer_tether_companion_window` needs without inventing a new protocol. Offsets stay relative (`0…1`), never absolute pixels, so Regular vs Work still works.

**Export includes the policy.**  
“The setting syncs and exports with the layout” is the right persistence rule. `launch` + `otherWindows` must live in `layouts/<id>.json`, not `config.json`. Git sync then replaces Raycast Cloud Sync for the audience Coffer actually wants.

### Reject

| Raycast piece | Why Coffer should not copy it |
|---|---|
| **Per-window X/Y offset** | Breaks the gapless invariant. Offsets are how you get 12px overlaps and leftover strips. Coffer already has `windowGapPoints` (projected: full at edges, `gap/2` inside). That is the breathing-room answer. |
| **Absolute point geometry** | Dies on display change. Coffer's UUID + Regular/Work + normalized rects exist specifically to not do this. |
| **Close Others** | Destructive; TCC/Automation prompts; unsaved-document landmines. Screen Blocking + Park cover the job. |
| **Account Cloud Sync** | Conflicts with `~/.config/coffer/` as source of truth. Dotfiles/git is the power-user sync. |
| **8 as a hard editor limit** | Fine as a capture default. Do not cap the canvas. A 34" ultrawide legitimately wants 6–10 zones. |
| **Distribution-by-launcher** | Coffer will not out-install Raycast. Do not compete on “already running.” Compete on canvas + invariant + preflight + MCP + shields. |

### What this confirms about Coffer's bet

Raycast just confirmed three things Phases 12–13 already aimed at:

1. **Same app, multiple windows in one layout** is now table stakes (`windowTitleHint` shipped).
2. **A layout must say what to open**, not only where it goes (`launchTarget` shipped; Raycast says *type* it).
3. **A layout must say what happens to everyone else** (shields exist; Park is still Phase 19).

The piece Raycast still does not have — and will not grow easily, because it lives inside a launcher — is Coffer's actual product: gapless canvas with a validated invariant, no-side-effect preflight + single-transaction undo, Regular/Work hardware-UUID routing, `~/.config` as the source of truth, and MCP tools that speak *intent* (`tether`, `stage`, `diagnose`) instead of coordinate math.

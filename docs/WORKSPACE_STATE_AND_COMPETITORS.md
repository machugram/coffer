# 2026 Competitive Landscape & Workspace-Context Intelligence Report

**Product:** Tidy for macOS (`app.tidy.macos`)  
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

| Product | What It Does Well | Architectural & Product Gap vs. Tidy |
|---|---|---|
| **[Moom](https://manytricks.com/moom/)** ($15) | Classic layout snapshot memory; recalls window positions by hotkey/AppleScript; adapts across display sizes; custom grid + up to 61 chained actions | Layouts are configured in Settings forms or captured as raw coordinate snapshots—no visual gapless canvas editor, no `~/.config` git-diffable JSON, no preflight inspection, and no min-width neighbor reflow. |
| **[Rectangle Pro](https://rectangleapp.com/pro/)** (~$9.99) | Named app layouts, custom snap areas, title substring/regex matching, ambient triggers (display connect/disconnect, wake, window open), launch/hide/quit options | Settings-table configuration rather than a direct display canvas; stores state in `NSUserDefaults` plists / iCloud blobs rather than dotfiles; fire-and-forget apply with no preflight or multi-window undo transaction. |
| **[Raycast Window Management](https://manual.raycast.com/window-management)** (Free / Pro) | Built into a launcher developers already run; `Create Layout` arranges up to 8 windows per display; per-window **Argument** field (file/folder, URL, Quicklink, CLI args); shared-edge drag resize | Window management is one feature among hundreds inside a closed-source launcher; no gapless-partition invariant, no hardware-UUID Regular/Work setup profiles, no physical monitor zone overlay, and no non-destructive screen-blocking shields. |
| **[Panely](https://purplelink.llc/guides/best-window-managers-for-mac/)** ($9.99) | Lightweight snapping + saved layouts that restore when an external monitor reconnects | Restoration-first utility; lacks a visual partition editor, dotfiles persistence, or agent/CLI automation. |
| **[BetterStage](https://betterstage.app/docs/workspaces)** (Pro) | Stage Manager continuity across restarts, sleep, and display changes; named Saved Workspaces with optional "Open missing apps" | Coupled to Stage Manager workflows; continuity daemon model vs. Tidy's 0%-idle manual-intent architecture. |
| **[Stay](https://cordlessdog.com/stay/) / [Putback](https://putback.app/)** | Dedicated "restorers" that remember window coordinates per display topology and put windows back after unplugging/plugging monitors | Purely reactive restoration; not a workspace design tool. |

---

## 3. Deep Dive: The Layer Above Geometry (Project & Context Switchers)

These tools target a real pain point for software engineers: **a workspace isn't just *"Cursor on the left, Terminal on the right"*—it is *"which repo is open in Cursor, which terminal session belongs to this project, which URL or folder should open after a reboot, and which coding agent is running."***

| Product | Core Bet | Key Technical Mechanism |
|---|---|---|
| **[TileOrg](https://www.tileorg.com/)** ($29 once) | **Project-scoped window groups + coding-agent status** | Instead of matching only by app bundle ID, users group *specific windows* into named projects (`⌃⌥1…9`) and pane layouts that survive reboots. **Notable detail:** polls terminal process trees every 3s for `Claude Code`, `Codex`, `Gemini CLI`, `aider`, and `opencode`, displaying agent status in the menu bar (`⌃⌥A` jumps to the longest-waiting agent). |
| **[ShiftPlus](https://shiftplus.app/)** | **Apps + Spaces + Browser Profiles + Env** | Captures window geometry alongside macOS Space assignments (via private SkyLight APIs + synthetic Dock-swipe without disabling SIP), browser profiles (Chrome, Arc, Brave, Safari, Firefox), and per-workspace terminal env vars / AWS profiles. |
| **[Cove](https://covemac.app/)** | **`git stash` for the desktop** ("Capture / Park / Restore") | Saves apps, windows, browser tabs, open files, and Mission Control desktops into a Session, *closes* them when parked, and reopens them on restore. |
| **[Ikuna](https://ikuna.app/)** | **Deep app-state restore + Focus Shield** | Reopens apps, window positions, browser tabs, Finder folders, Terminal/iTerm2 working directories, and Zed projects/files; includes a Focus Shield similar to Tidy's screen blocker. |
| **[Bunch](https://bunchapp.co/)** (Free) | **Plain-text context files** | Declarative `.bunch` text files that launch/quit apps, open files/URLs, run shell/AppleScript hooks, and toggle Do Not Disturb / audio devices. |

---

## 4. Strategic Engineering Takeaways for Tidy

### Takeaway 1: Solve the "Two Cursor Windows / Two Terminal Windows" Problem (`feature/multi-window-and-project-matching`)
- **The Pain:** TileOrg's sharpest critique of app-based layout managers (Moom, Rectangle, Tidy MVP) is that a layout saying *"Cursor on the left, Terminal on the right"* breaks down when an engineer has two Cursor windows (`door` and `api`) or two Terminal windows open simultaneously, or wants two browser/editor windows side-by-side in the same layout.
- **Tidy's Response:**
  1. Add an optional **`windowTitleHint`** (case-insensitive substring / repo / project hint, e.g. `"door"`) on `AppAssignment` in `~/.config/tidy/layouts/<id>.json`.
  2. Keep `LayoutValidator`'s safety check that rejects accidental duplicate app assignments by default, **while allowing the same `bundleIdentifier` across multiple zones when disambiguated by distinct `windowTitleHint` values** (or explicit multi-window zone assignments).
  3. Upgrade `LayoutApplyCoordinator.buildPreflightPlan` so zones with a `windowTitleHint` automatically match the candidate window whose title contains that repo/project hint, and ensure no single `DiscoveredWindow` is ever claimed by two zones in the same apply pass.

### Takeaway 2: Bridge the Monday-Morning Cold-Start Gap Without Breaking the No-Surprise Rule (`feature/launch-targets-and-cold-start`)
- **The Pain:** Raycast Layouts and Bunch let a workspace specify *what folder or URL an app should open*. Pure window movers fail on Monday morning after a reboot (`0 moved · 4 not open`).
- **Tidy's Response:**
  1. Add an optional **`launchTarget`** (path such as `~/Documents/door` or URL such as `http://localhost:3000`) on `AppAssignment`.
  2. Preserve Tidy's core safety guarantee: regular `Apply Now` never launches closed apps behind the user's back.
  3. Add an explicit **"Launch Missing Apps"** action inside `ApplyPreflightSheetView` (and opt-in `tidy://apply?name=...&launch=true` / `./scripts/tidy apply <name> --launch`) that launches missing assigned apps via `NSWorkspace`, opens any configured `launchTarget` folder/URL, and refreshes the preflight plan in place.

### Takeaway 3: Turn `TidyMCPDispatcher` into a Real Local `tidy-mcp` Server (`feature/mcp-stdio-and-agent-tools`)
- **The Opportunity:** TileOrg proved that *"window management for developers running coding agents"* is a high-signal wedge—but TileOrg only polls process trees to watch agents. Tidy already has **intent-level spatial orchestration** (`TidyMCPDispatcher`).
- **Tidy's Response:**
  1. Complete all 7 tools in `TidyMCPDispatcher`, including concrete implementations for `tidy_diagnose_layout_fit` (`diagnoseLayoutFit`) and `tidy_snapshot_and_codify` (`snapshotAndCodify`).
  2. Expose `tidy://mcp/...` URL routing in `TidyURLCommandRouter`.
  3. Ship `scripts/tidy-mcp`—a zero-dependency stdio JSON-RPC 2.0 MCP server that Cursor, Claude Code, and Codex can register directly in `.cursor/mcp.json` to inspect desktop topology, tether Simulator/browser companions beside Cursor, diagnose min-width clamping, stage task workspaces, and restore checkpoints.

### Takeaway 4: What ShiftPlus's Release Notes Validate About Tidy's Architecture
ShiftPlus's 2026 release notes document real-world production failures that Tidy's architecture already prevents by construction:
1. **Accessibility Timeout Freeze:** ShiftPlus's launch HUD froze for nearly 60 seconds when Accessibility permission was missing or an app hung. Tidy gates on `AXIsProcessTrusted()` up front and enforces `AXUIElementSetMessagingTimeout(..., 0.20)` on every app element.
2. **Permission Step Data Loss:** Skipping permissions in ShiftPlus's onboarding discarded the user's configured workspace. Tidy's guided setup and canvas editor persist layouts to `~/.config/tidy/` independently of Accessibility trust.
3. **Loose App-Name Matching Bugs:** Matching app names by substring caused `"arc"` to match *Ledger Live* and mislabel Safari as Chrome. Tidy keys all assignments by canonical `bundleIdentifier`.

### Takeaway 5: What Tidy Should Deliberately *Never* Copy
1. **Private SkyLight Space APIs (`SLSManagedDisplaySetCurrentSpace` / `SLSRemoveWindowsFromSpaces`):** Break on macOS point releases (14.5 and 15+) and require synthetic Dock-swipe hacks.
2. **Per-App AppleEvents Tab Scraping:** Prompts the user with a separate macOS TCC Automation dialog for every browser and terminal (`" wants to control Google Chrome"`), eroding trust on first launch.
3. **3-Second Process-Tree Polling:** Violates Tidy's `0%` idle CPU contract. MCP tool calls from the coding agent itself are event-driven and zero-overhead when idle.

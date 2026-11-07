# Coffer for macOS

**Coffer** is a native macOS menu-bar workspace & window manager built with Swift and SwiftUI (macOS 14 Sonoma+).

> **Positioning:** Rectangle is for throwing windows. Tiling WMs are for living inside a window manager. **Coffer is for named workspaces you can see on a canvas, version in `~/.config/coffer/`, and apply with confidence.**

---

## Key Capabilities

1. **Canvas-First Gapless Layout Editor (`760×640`)**
   - Visually split any display into non-overlapping, gapless rectangular zones (`Add`, `Split L/R`, `Split T/B`, `Merge`, shared divider `±5%` nudges, and `Presets`).
   - Assign apps by **dragging app chips** onto zones or **clicking a zone then clicking apps** in the tray (auto-advances to the next unassigned zone).
2. **Setup Profiles (`Regular` vs. `Work`)**
   - Bind which physical screen a layout targets when you are on your **Regular** setup (e.g., laptop) vs. your **Work** setup (e.g., external monitor such as `DELL P2419H` or `Studio Display`).
3. **Capture from Screen**
   - Snapshot the open windows on the target display into a gapless editable draft on the canvas (`Capture Screen` in the editor header or `Capture` in the menu bar).
4. **Screen Blocking (Focus & Screen-Sharing Privacy Shield)**
   - Mark specific zones with **Shield Zone** or check **Shield other displays** to cover non-target monitors / blocked zones with a borderless dark overlay—dismissible anytime with `Unblock` or `Esc`, without quitting or minimizing any app.
5. **Dual Apply Modes + 1-Click Undo**
   - **Apply Now (`⌘↩`)**: Arranges all assigned apps immediately (auto-selecting the primary window for multi-window apps) and records prior window frames for 1-click **Undo Apply**.
   - **Preflight…**: Opens a no-side-effect preview showing matched windows, missing apps, disconnected-display fallback selection, and per-zone window pickers for multi-window apps.
6. **First-Class System Config (`~/.config/coffer/`)**
   - Every layout, setup screen mapping, and preference lives in deterministic, git-diffable JSON files under `~/.config/coffer/` with automatic `last-known-good` backups.
7. **Wireless AirPlay TV / Apple TV / Sidecar Support + `coffer-mcp` Agentic TV Projection**
   - Automatically detects wireless AirPlay Extended Displays (`Apple TV`, AirPlay 2 Smart TVs, Mac-to-Mac AirPlay, and Sidecar iPads), tolerates ephemeral Wi-Fi session UUIDs and dynamic stream-resolution changes (`1080p` ↔ `720p` ↔ `4K`), and includes a `+180ms` wireless framebuffer settle pass.
   - Exposes an 8-tool local Model Context Protocol server (`scripts/coffer-mcp` + `CofferMCPDispatcher`) including **`coffer_project_to_airplay_tv`** (`coffer://mcp/airplay`), letting Cursor or Claude Code beam live browser previews, iOS Simulator, dashboards, or logs straight onto a TV over AirPlay while keeping your Mac coding screen untouched.

---

## System Config Structure (`~/.config/coffer/`)

```text
~/.config/coffer/
├── config.json                     # Schema version, activeSetupProfile, preferences, shortcuts, layoutOrder
├── layouts/
│   └── <layout-id>.json            # Individual gapless workspace definition (clean per-file git diffs)
└── backups/
    └── last-known-good/            # Validated backup snapshot restored if a hand-edit is malformed
```

- **External edits:** Edit any file in `~/.config/coffer/` with your editor or sync via dotfiles/git. Coffer reloads valid changes on activation or via `Config & Tools → Reload Config from Disk`, and keeps `last-known-good` if a hand-edit has a syntax or geometry error.
- **Standalone sharing:** Export or import individual `.coffer.json` layout files from `Config & Tools → Export / Import Layout File…`.

---

## Building, Testing & Running

### Requirements
- macOS 14.0 (Sonoma) or later
- Xcode 16+ and `xcodegen`

### Commands

```bash
# Regenerate Coffer.xcodeproj from project.yml
xcodegen generate

# Run the 20-test unit suite
xcodebuild -scheme Coffer -destination 'platform=macOS' -derivedDataPath build/DerivedData test

# Build and launch the app
xcodebuild -scheme Coffer -destination 'platform=macOS' -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Debug/Coffer.app
```

### Accessibility Permission
Local builds are signed with the stable **Apple Development** identity in `project.yml`, so rebuilding does not reset the Accessibility grant. The first launch still needs **System Settings → Privacy & Security → Accessibility** enabled for Coffer. If a grant ever goes stale, click **Reset & Re-Add** in Coffer’s banner (or run `tccutil reset Accessibility app.coffer.macos`) and toggle **Coffer** back on.

A disk image for other Macs is `scripts/package-release.sh`. That script re-signs with **Developer ID Application** and notarizes when that certificate and a `notarytool` keychain profile are on the machine. Without Developer ID, Gatekeeper still blocks the app on a Mac that is not yours.

---

## Repository Documentation

- [SPEC.md](SPEC.md) — Product bet & competitive wedge
- [BRD.md](BRD.md) — Business requirements & power-user pain analysis
- [PRD.md](PRD.md) — Functional requirements, data model, & acceptance criteria
- [BUILD_PLAN.md](BUILD_PLAN.md) — Phased implementation plan (Phases 0–14)
- [PHASE_0_SPIKE.md](PHASE_0_SPIKE.md) — Phase 0 spike notes on editor window presentation
- [docs/WORKSPACE_STATE_AND_COMPETITORS.md](docs/WORKSPACE_STATE_AND_COMPETITORS.md) — 2026 competitive landscape & "workspace state / project context" layer report (`TileOrg`, `ShiftPlus`, `Cove`, `Ikuna`, `Bunch`, `Raycast Layouts`, `Moom`, `Rectangle Pro`); **§5 steal/adapt/reject of Raycast Create Layout**
- [docs/COMPETITIVE_COMPARISON.md](docs/COMPETITIVE_COMPARISON.md) — Feature-by-feature competitive matrix & architectural differentiators
- [docs/ENGINEERING_BLOG.md](docs/ENGINEERING_BLOG.md) — Engineering blog, Part 1: canvas, `~/.config/coffer/`, cautious apply, Accessibility quirks
- [docs/ENGINEERING_BLOG_PART2.md](docs/ENGINEERING_BLOG_PART2.md) — Part 2: multi-window matching, MCP agents, AirPlay, capture ceiling 8 + Add Visible Windows, `LSUIElement`/TAL/TCC tax
- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — System architecture diagram, component inventory, and sequence diagrams (apply/preflight, undo, capture, config reload, quick placement)
- [docs/ADR.md](docs/ADR.md) — Architecture Decision Records (`ADR-001` through `ADR-008`)
- [docs/ENGINEERING_REPORT.md](docs/ENGINEERING_REPORT.md) — Implementation summary, live-testing root-cause report, and test matrix
- [community-notes/README.md](community-notes/README.md) — Deep technical field notes, X/Twitter threads, LinkedIn posts, and from-scratch engineering playbook

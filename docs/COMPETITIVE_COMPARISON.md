# Competitive Comparison — Why Coffer Beats Every Alternative

**Companion intelligence report:** [2026 Competitive Landscape & Workspace-Context Report](WORKSPACE_STATE_AND_COMPETITORS.md) (`TileOrg`, `ShiftPlus`, `Cove`, `Ikuna`, `Bunch`, `Raycast Layouts`, `Panely`, `BetterStage`, `Moom`, `Rectangle Pro`, `AeroSpace`, `yabai`)

**Raycast Create Layout (2026-11-07):** Steal typed `launch` args + per-layout `otherWindows` (`leave`/`park`/`shield`) + capture-8 + Add Visible Windows. Adapt relative `coffer://snap` + post-apply live dividers. Reject offsets, Close Others, and Cloud Sync. Full steal/adapt/reject: [§5](WORKSPACE_STATE_AND_COMPETITORS.md).

**Positioning:** Rectangle is for throwing one window. Tiling WMs (`yabai`, `Aerospace`) are for living inside an always-on window manager. **Coffer is for named multi-app workspaces you can design on a visual canvas, version in `~/.config/coffer/`, and apply without overlap or surprises.**

---

## 11 Reasons Power Users Choose Coffer Over Competitors

1. **Visual Display Canvas vs. Settings Forms**
   - *Competitors:* Rectangle Pro and Moom configure saved layouts inside Settings tables, preset dropdowns, and coordinate fields. Tiling WMs have no visual editor at all.
   - *Coffer:* The scaled display preview *is* the editor—with direct drag handles on shared interior dividers and a live Connected Monitors Strip in physical left-to-right order.
2. **Smart Minimum-Width Neighbor Reflow (Zero Overlap)**
   - *Competitors:* If you assign OrbStack (`600px` hard minimum width) to a `25%` (`480px`) left zone on a 1080p monitor next to Obsidian (`768px`), Rectangle, Magnet, and Raycast let OrbStack silently overlap `120px` of Obsidian.
   - *Coffer:* Sorts moves left-to-right, reads back the actual post-move `kAXSizeAttribute` frame, and automatically shifts abutting right/bottom neighbors (`600px + 648px + 672px = 1920px`) so nothing overlaps.
3. **First-Class `~/.config/coffer/` Dotfiles (GUI ↔ File in Sync)**
   - *Competitors:* Snap tools store layouts in `NSUserDefaults` plists or iCloud blobs that are painful to diff or code-review.
   - *Coffer:* Every workspace is a deterministic, sorted-key JSON file in `~/.config/coffer/layouts/<id>.json` with automatic `last-known-good` backup recovery if a hand-edit is invalid.
4. **Built-In `Regular` vs. `Work` Setup Profiles**
   - *Competitors:* Require duplicating layouts for laptop vs. desk monitors or maintaining shell scripts.
   - *Coffer:* Each layout stores both a `Regular` target display and a `Work` target display, switchable in one click from the menu bar or editor.
5. **Identical Dual-Monitor Hardware UUID Sync**
   - *Competitors:* Break or show stale display names when you unplug one of two identical monitors (`DELL P2419H (2)`) and macOS renames the remaining one from `DELL P2419H (1)` to `DELL P2419H`.
   - *Coffer:* Matches by `CGDisplayCreateUUIDFromDisplayID` first and automatically syncs renamed display labels on `didChangeScreenParametersNotification`.
6. **Live Physical Monitor Zone Overlay**
   - *Competitors:* Leave you guessing which external monitor is `(1)` vs. `(2)` and where zones will land.
   - *Coffer:* Selecting a monitor flashes a translucent full-screen labeled zone preview directly onto that physical monitor (or pins it while you edit).
7. **Non-Destructive Screen Blocking (Focus & Screen-Share Privacy Shield)**
   - *Competitors:* Offer destructive "Hide / Minimize / Quit apps not in layout" options.
   - *Coffer:* Covers secondary displays or designated blackout zones with a borderless dark floating shield (`NSPanel`)—reversible anytime with `Esc` or one click without quitting or hiding a single app.
8. **Automatic Dock Unminimize & Native Full-Screen Exit**
   - *Competitors:* Ignore minimized Dock windows or fail when a target browser window is in a macOS Full Screen Space.
   - *Coffer:* Automatically unhides apps, unminimizes Dock windows (`kAXMinimizedAttribute = false` + `kAXRaiseAction`), exits native `AXFullScreen`, and runs post-animation settle passes (`+0.20s .. +1.05s`) so the window opens and resizes into its zone.
9. **No-Side-Effect Apply Preflight + 1-Click Workspace Undo**
   - *Competitors:* Fire-and-forget layout execution with no preview of missing or multi-window apps.
   - *Coffer:* Offers both 1-click **Apply Now** (`⌘↩`) and a zero-side-effect **Preflight** sheet, plus 1-click **Undo Apply** that restores the pre-apply frames of every moved window.
10. **Wireless AirPlay TV / Apple TV Adaptation + MCP Agentic TV Projection (`coffer_project_to_airplay_tv`)**
    - *Competitors:* Treat AirPlay TVs as disconnected when macOS rotates the virtual display UUID across Wi-Fi sessions or renegotiates stream resolution (`1080p` ↔ `720p`), and offer zero MCP tools for AI coding agents to project apps onto a TV.
    - *Coffer:* Automatically matches wireless AirPlay / Sidecar displays across stream-resolution changes (`DisplayReference.isAirPlayOrWireless`), runs a `+180ms` Wi-Fi framebuffer settle pass, and exposes `coffer_project_to_airplay_tv` so Cursor or Claude Code can beam Safari previews, iOS Simulator, or dashboards onto an AirPlay TV without disturbing your Mac coding screen.
11. **Zero Background Polling & No SIP Modification**
    - *Competitors:* Tiling WMs run continuous background hooks/daemons (and `yabai` requires disabling SIP for advanced space/window control).
    - *Coffer:* Uses standard macOS Accessibility strictly on user action (`0%` idle CPU).

---

## Feature-by-Feature Comparison Matrix (20 Dimensions)

| Feature | Rectangle Pro | Magnet / Moom | Raycast WM | yabai / Aerospace | **Coffer for macOS** |
|---|---|---|---|---|---|
| **1. Visual Display Canvas Editor** | ❌ Settings forms | ⚠️ Mini grid (Moom) | ❌ Command list | ❌ Text config only | ✅ **Dominant canvas + draggable dividers** |
| **2. Guaranteed Gapless Partition** | ❌ Manual coords | ❌ Can gap/overlap | ❌ Per-window | ✅ BSP / tree tiling | ✅ **100% coverage invariant validated** |
| **3. Live Physical Monitor Zone Overlay** | ⚠️ Single footprint | ❌ No | ❌ No | ❌ No | ✅ **Full-screen labeled overlay on monitor** |
| **4. Connected Monitors Topology Strip** | ❌ No | ❌ No | ❌ No | ❌ No | ✅ **Left-to-right physical strip + mini maps** |
| **5. `Regular` vs. `Work` Setup Profiles** | ❌ Separate layouts | ⚠️ Display count | ❌ No | ⚠️ Shell scripts | ✅ **Per-layout Regular & Work screen targets** |
| **6. Identical Dual-Monitor UUID Sync** | ⚠️ Name/order | ❌ No | ❌ No | ✅ Display ID | ✅ **UUID-first + auto-rename sync on hotplug** |
| **7. AirPlay TV / Sidecar Stream Adaptation** | ⚠️ Breaks on resize | ❌ Fixed coords | ❌ No | ⚠️ Static rules | ✅ **Tolerates Wi-Fi UUID & `720p`/`1080p` shifts** |
| **8. MCP Agentic TV Projection (`AirPlay`)** | ❌ No MCP | ❌ No MCP | ❌ No TV MCP | ❌ No MCP | ✅ **`coffer_project_to_airplay_tv` + 1-call restore** |
| **9. Capture Screen → Editable Canvas** | ⚠️ Saves to form | ⚠️ Snapshot coords | ❌ No | ❌ No | ✅ **Snaps live windows into gapless draft** |
| **10. Smart Min-Width Neighbor Reflow** | ❌ Overlaps | ❌ Overlaps | ❌ Overlaps | ⚠️ Clips / forces | ✅ **Reads actual AX size & shifts neighbors** |
| **11. Unminimize Dock Windows into Zone** | ⚠️ Opt-in setting | ❌ No | ❌ No | ❌ No | ✅ **Unhides, unminimizes, raises + settle pass** |
| **12. Exit Full Screen & Place in Zone** | ❌ Ignored in FS | ❌ No | ❌ No | ⚠️ Space rules | ✅ **Exits FS + post-animation placement passes** |
| **13. Electron `AXUnknown` + Ghost Filter** | ✅ Yes | ✅ Yes | ✅ Yes | ⚠️ Needs rules | ✅ **Handles `AXUnknown` + off-screen filter** |
| **14. Fixed-Aspect Apps (iOS Simulator)** | ✅ Yes | ⚠️ Partial | ✅ Yes | ⚠️ Float rule | ✅ **Positions cleanly when size is locked** |
| **15. Screen Blocking (Privacy Shield)** | ❌ Hides/quits | ❌ No | ❌ No | ❌ No | ✅ **Shields zones or other screens (`Esc` clear)** |
| **16. No-Side-Effect Apply Preflight** | ❌ Immediate fire | ❌ Immediate fire | ❌ Immediate fire | ❌ Continuous | ✅ **Inspect matches/missing/ambiguous first** |
| **17. 1-Click Full Workspace Undo** | ❌ Single window | ✅ Revert state | ❌ No | ❌ No | ✅ **Restores pre-apply geometry of all windows** |
| **18. Git-Diffable `~/.config` Dotfiles** | ❌ Plist / export | ❌ Plist | ❌ Cloud / opaque | ✅ `~/.config` | ✅ **`~/.config/coffer/` live two-way sync** |
| **19. Automatic `last-known-good` Backup** | ❌ No | ❌ No | ❌ No | ❌ No | ✅ **Bad hand-edits never wipe your library** |
| **20. Zero Idle CPU / No SIP Disable** | ✅ Yes | ✅ Yes | ✅ Yes | ❌ Daemon / SIP | ✅ **0% idle CPU · on-demand Accessibility** |

# Business Requirements Document — Coffer

**Version:** 1.3  
**Status:** Draft for product alignment  
**Product:** Native macOS window manager  
**Name:** Coffer (config stays `~/.config/coffer/`, bundle id `app.coffer.macos`, scheme `coffer://`)  
**Platform baseline:** macOS 14 Sonoma and later

## 1. Executive summary

Coffer helps Mac power users own named, whole-screen workspaces they can see, version, and trust. It combines a canvas-first gapless layout editor with a first-class system config file, capture-from-screen, explicit apply preflight, and undo.

Coffer does not try to out-feature Rectangle on hotkeys or yabai on always-on tiling. It occupies the missing middle: visual enough to design, textual enough for dotfiles, cautious enough to apply on purpose.

## 2. Business need — why this hurts power users

Fast snapping is a solved problem. The remaining pain is **workspace ownership**:

| Pain | What happens today |
|---|---|
| Rebuilding the same setup | Coding / Review / Writing layouts are rebuilt by hand or recalled from opaque saved states. |
| GUI lock-in | Layouts live in Settings forms and preference databases—hard to diff, review, or keep in git. |
| Config-as-code tax | Tiling WMs offer text config, but often require SIP changes, always-on management, and a steep keybind lifestyle. |
| Untrustworthy apply | Multi-window apps, missing apps, and wrong displays make “restore layout” feel risky; some tools also launch or evict apps. |
| Capture without craft | “Save current layout” rarely becomes a spatial map the user can refine and keep. |

Coffer’s job is to make a workspace a **real, portable object**: designed on a canvas, stored as config, applied only after confirmation.

## 3. Business objectives

1. Make multi-window workspaces cheap to create, refine, and reapply.
2. Make layout setup spatial (canvas) and ownable (system config file).
3. Provide transparent placement across common Mac display setups.
4. Differentiate on trust and ownership—not snap-action count or tiling-WM completeness.
5. Validate the safer-workspace wedge before adding automation or sync accounts.
6. Keep the product low-overhead: on-demand work, minimal idle cost, narrow MVP.

## 4. Competitive framing

### Win themes (reasons to choose Coffer)

1. **Canvas over forms** — design the screen map directly.
2. **Gapless tiling** — layouts fill the usable display by construction.
3. **Capture → refine** — turn the current arrangement into an editable layout.
4. **Explicit apply** — no surprise triggers on cable plug-in, wake, or new windows.
5. **Preflight + undo** — see matches/problems first; reverse the last apply.
6. **System config file** — layouts and preferences live under `~/.config/coffer/`, git-friendly, GUI ↔ file in sync.
7. **Soft focus** — bring workspace apps forward without evicting everything else.
8. **No tiling-WM lifestyle** — Accessibility-based, on-demand; not SIP-dependent continuous management.

### Deliberate non-compete

- Maximum shortcut density and window-throw gestures (Rectangle / Magnet)
- Ambient display/sleep/window-open layout triggers
- Title regex matching
- Launch closed apps / hide-minimize-quit apps not in layout
- Full tiling WM replacement (yabai / Aerospace / Amethyst)
- Account-based cloud sync

## 5. Stakeholders and users

- **Primary users:** Power users who keep 2+ windows in recurring named arrangements and care about reproducibility.
- **Dual-use users:** People who keep a snap utility for throws and want Coffer for workspaces + config.
- **Dotfiles users:** People who expect important Mac setup to live in `~/.config` and sync via git.
- **Product owner / Engineering / Design:** Scope, build, and refine editor + onboarding + error states.

## 6. Business requirements

| ID | Requirement | Priority |
|---|---|---|
| BR-01 | Users can place the active window into common screen regions using menu commands or shortcuts. | Must |
| BR-02 | Users can create named layouts as a gapless partition of rectangular display zones. | Must |
| BR-03 | Users can assign apps to zones and understand assignments before applying a layout. One app maps to at most one zone per layout. | Must |
| BR-04 | Users can save and reapply layouts. | Must |
| BR-05 | Users can choose the display a layout targets; unresolved displays require confirmation and may remember that choice. | Must |
| BR-06 | The app explains and verifies Accessibility access required for window control. | Must |
| BR-07 | The app gives useful feedback when only some windows can be moved. | Must |
| BR-08 | Users can invoke important actions with configurable keyboard shortcuts. | Should |
| BR-09 | Layouts and preferences are stored in a versioned system config file under `~/.config/coffer/`, readable and editable outside the GUI. | Must |
| BR-10 | First-time users can complete a guided first-layout workflow, including when no apps are running yet. | Must |
| BR-11 | Users can preview planned window moves and resolve missing or ambiguous assignments before applying a saved layout. | Must |
| BR-12 | Users can undo the most recent layout application when prior window geometry was captured. | Must |
| BR-13 | Coffer performs window discovery and layout work on demand, without periodic idle polling. | Must |
| BR-14 | The MVP has no accounts, cloud sync, analytics, ambient layout triggers, auto-launch of apps, or hide/minimize/quit-eviction behavior. | Must |
| BR-15 | A compact menu bar popover provides quick actions; Edit layouts opens a larger canvas editor suitable for direct manipulation. | Must |
| BR-16 | Users can capture the current display arrangement into the canvas editor and refine it before saving. | Must |
| BR-17 | Users can optionally bring matched layout windows forward on apply without hiding, minimizing, or quitting other apps. | Should |
| BR-18 | Users can export and import a single layout file for sharing; the system config remains the library source of truth. | Should |
| BR-19 | External edits to the system config can be reloaded safely without corrupting valid data. | Must |

## 7. Scope boundaries

### Included

- macOS menu bar utility and native canvas editor on a larger editing surface.
- Standard region snapping (halves, quarters, centered).
- Gapless custom zone layouts, app assignment, persistence, and application.
- Capture current arrangement → refine on canvas.
- Versioned system config under `~/.config/coffer/` as source of truth.
- Safe reload when the config changes on disk.
- One or more displays, with display selection and remembered fallback when needed.
- Permission onboarding and operational status.
- Shortcut configuration and basic conflict/error feedback.
- Guided first-layout creation, apply preflight, and recovery for the last layout application.
- On-demand window discovery; idle between user actions.
- Explicit window choice for ambiguous multi-window apps.
- Optional soft focus; optional single-layout export/import.

### Excluded

- Cloud accounts or synchronization services.
- Automatically launching apps that are not running.
- Ambient apply on display connect/disconnect, wake from sleep, or window open.
- Hide/minimize/quit of apps not in the layout.
- AI-generated or natural-language layouts.
- Cross-platform support.
- Title-based regex matching.
- Always-on background monitoring or telemetry.
- Minimize/hide/quit quick actions for the focused window.
- Multiple windows from one app assigned to different zones in one layout.
- Replacing a full tiling window manager.

## 8. Constraints and assumptions

- The first release targets macOS 14 Sonoma and later.
- Window movement depends on macOS Accessibility permission and on the target app exposing controllable windows.
- Some windows may refuse resizing or positioning; the product must report partial success rather than promise universal control.
- App identity should be stored using a stable identifier such as bundle identifier where available, not only a display name.
- Display identity should prefer a stable system UUID, then name + resolution + scale, then an explicit user choice persisted on the layout.
- The system config format must be human-readable, schema-versioned, and stable enough to diff in git (JSON or TOML; pick one in implementation and document it).
- Gapless tiling may leave a zone unassigned; unassigned zones simply do not move a window into that region.
- The product name is provisional.

## 9. Measures of success

### MVP acceptance measures

- A user can create and save a three-zone gapless layout and apply it to matching open windows.
- A user can capture the current screen into the editor and refine it before saving.
- Layouts round-trip through `~/.config/coffer/` and remain valid after a quit/relaunch.
- A power user can edit the config file, reload, and see the change reflected without data loss.
- A user sees missing or ambiguous windows before committing a layout application.
- A user can restore the previous window arrangement after a layout application when the system permits it.

### Post-MVP measures (consent + privacy policy required)

- First layout creation completion rate; capture-to-save rate; repeat apply rate.
- Config-file / dotfiles adoption among interviewed power users.
- Qualitative dual-use with Rectangle vs full switch; qualitative “vs tiling WM” for mid-weight users.

## 10. Risks and mitigations

| Risk | Mitigation |
|---|---|
| macOS permission flow interrupts first use. | Explain before opening System Settings; refresh status on return. |
| Apps expose different window behavior. | Best-effort placement; identify failures per window. |
| Display geometry changes after save. | Normalized zones; UUID → name/geometry → ask-and-remember. |
| Capture produces messy zones. | Snap into a gapless partition; user edits before save. |
| Config file hand-edits break the library. | Schema validation; reject invalid reload; keep last-known-good backup. |
| Concurrent GUI and file edits conflict. | Atomic writes; reload prompt or auto-merge policy documented in PRD. |
| Users compare shortcut count to Rectangle and bounce. | Market workspaces-you-own; snaps are baseline only. |
| Users expect full tiling WM power. | Clear non-goals; soft focus instead of eviction; no ambient management. |

## 11. Approval criteria

Must-have requirements implemented; capture-refine-save-apply-undo works on single- and multi-display setups; system config round-trips and survives invalid external edits safely; ambiguous matches require explicit choice; canvas editor remains usable on the larger surface.

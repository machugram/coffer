# Coffer — Product Spec (brief)

**Status:** MVP direction locked for implementation  
**Platform:** macOS 14 Sonoma and later  
**Name:** Coffer (config stays `~/.config/coffer/`, bundle id `app.coffer.macos`, scheme `coffer://`)

This brief states the product bet only. Detailed requirements live in [PRD.md](PRD.md). Implementation sequence lives in [BUILD_PLAN.md](BUILD_PLAN.md). Business context lives in [BRD.md](BRD.md).

## The power-user pain

Power users already solved “put this window on the left half.” What still hurts:

1. **Workspaces aren’t real objects.** Every Monday they rebuild the same Coding / Review / Writing arrangement by hand, or they fire a saved layout they can’t *see* and don’t fully trust.
2. **GUI layout tools trap state.** Rectangle, Magnet, and similar apps bury arrangements in Settings panes and proprietary preferences. You can’t meaningfully diff them, code-review them, or keep them in a dotfiles repo next to your shell and editor config.
3. **Tiling WMs demand a lifestyle.** yabai, Aerospace, Amethyst and friends give config-as-code—but often with SIP tradeoffs, always-on window management, steep keybind grammars, and little visual authoring. Great for some; overkill and brittle for “I just want three named layouts I control.”
4. **Apply is a leap of faith.** Multi-window apps, missing apps, and the wrong display turn “restore my workspace” into surprise reshuffles. Aggressive tools may also launch, hide, or quit things you didn’t ask to touch. Undo is rare.
5. **Capture doesn’t become a craftable layout.** Saving “what’s on screen” usually dumps coordinates into a form—not a spatial map you can refine and keep.

**The missing middle:** a workspace tool that is visual to design, textual to own, and cautious to apply.

## Why Coffer over anything out there

| Need | Snap utilities (Rectangle, Magnet, …) | Tiling WMs (yabai, Aerospace, …) | **Coffer** |
|---|---|---|---|
| Fast one-window throws | Strong | Indirect | Baseline only |
| See the whole workspace while editing | Weak (forms / presets) | Weak (text rects / rules) | **Canvas is the editor** |
| Gapless full-display layouts | Uncommon | Strong | **Required** |
| Start from what’s already arranged | Partial | Rare | **Capture → refine** |
| Predictable apply | Fire-and-forget / ambient triggers | Continuous management | **Preflight + cancel + undo** |
| Own config in git / dotfiles | Weak | Strong | **First-class system config file** |
| Avoid SIP / always-on tiling lifestyle | Easy | Often hard | **On-demand, Accessibility only** |
| Destructive “clean up other apps” | Available (Pro) | Common via rules | **Refused in MVP; soft focus instead** |

**Positioning line:** Rectangle is for throwing windows. Tiling WMs are for living inside a window manager. Coffer is for **named workspaces you can see, version, and trust**.

## Product bet

1. Guided first layout on a real canvas  
2. Gapless zone tiling with visible app-to-zone mapping  
3. Capture current windows → refine on canvas → save  
4. No-side-effect preflight → confirm → apply → undo  
5. **System config file as source of truth** (GUI reads/writes the same file power users edit and sync)

Explicitly refuse ambient automation and destructive “evict other apps” behavior in MVP.

## Locked MVP decisions

| Topic | Decision |
|---|---|
| macOS baseline | 14 Sonoma and later |
| Quick actions | Compact menu bar popover |
| Layout editor | Larger surface (~520 × 560 content area); anchored if reliable, else detachable utility panel |
| Zones | Gapless partition of usable display (non-overlapping, no leftover gaps) |
| App → zone | One app per zone per layout; no multi-window-per-app assignments |
| Window matching | Single eligible window → use it; multiple → preflight choice or leave unmoved (no silent frontmost; no title regex in MVP) |
| Display identity | UUID → name + resolution + scale → ask once and remember on layout |
| Setup profiles | Must: per-layout target display mapping for **Regular** (laptop / home) vs **Work** (desk / multi-monitor) setups |
| Capture from screen | Must: record/snapshot the live windows on a chosen screen into a gapless canvas draft (Accessibility geometry; no pixel video recording) |
| **Screen blocking** | **Must:** blackout / shield non-target displays or designated blackout zones during focus or screen sharing—reversible with one click or `Esc`, without quitting or minimizing any apps |
| Apply triggers | Manual only—no apply on display connect/disconnect, sleep wake, or window open |
| Centered snap | ~60% of usable width and height, centered |
| Soft focus | Should: bring matched layout windows forward without hiding/quitting others |
| **System config** | **Must:** versioned config file under `~/.config/coffer/` (layouts, shortcuts, preferences); GUI and file stay in sync; safe reload on external edit |
| Share | Should: export/import one layout file; full library lives in the system config |
| Idle behavior | On-demand window discovery; no polling; no analytics; no auto-launch of apps |
| Minimize / hide / quit | Out of MVP (including “evict apps not in layout”) |

## Principles

- Show the result on a real canvas, not a Settings table.
- Fill the display; don’t leave mystery gaps.
- Start from what the user already arranged when that helps.
- Never move windows from a saved layout without preflight confirmation.
- Prefer reversible focus over destructive cleanup.
- Treat the config file as something a power user can read, diff, and commit.
- Stay quiet when idle; keep user data local.

## Success signal

A power user can say: “I design layouts on the canvas, keep `~/.config/coffer` in my dotfiles, and only apply when the preflight looks right—without adopting a full tiling WM.”

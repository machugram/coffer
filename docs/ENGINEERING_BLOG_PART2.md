# Building Coffer, Part 2: Matching, Agents, and the Rest of the macOS Tax

*Engineering blog · Coffer for macOS · Rexford · companion to [Part 1](ENGINEERING_BLOG.md)*

> **TL;DR** — Part 1 was the bet: a canvas, a file, a cautious apply. Part 2
> is what that bet *forced* once real desks, real agents, and real AppKit
> showed up. A workspace is not “Cursor on the left.” It is *which* Cursor
> window, *whether* Simulator is in the Dock, *which* Apple TV is on Wi-Fi,
> and *what happens* when you minimize the editor of a menu-bar agent.
> Also: raising a capture ceiling without new partitions is silent data
> loss. We grew the canvas from 4 captured apps to 8, and we added
> **Add Visible Windows** so Capture is no longer the only way in.

Field notes: [community-notes/01-technical-field-notes.md](../community-notes/01-technical-field-notes.md)
(Findings 12–22). Competitive steal/adapt/reject:
[WORKSPACE_STATE_AND_COMPETITORS.md §5](WORKSPACE_STATE_AND_COMPETITORS.md).
Architecture: [ARCHITECTURE.md](ARCHITECTURE.md).

---

## 1. What changed after Part 1

Part 1 stopped at “one app per zone, cap capture at 4, MCP as in-app
intents.” That was honest MVP. It was also exactly the critique
[TileOrg](https://www.tileorg.com/) levels at every bundle-ID layout
manager, and exactly the schema Raycast’s Create Layout already ships:
a layout is geometry **plus** what to open **plus** what to do with
everyone else.

Since then Coffer grew four layers *on top of the same apply engine*:

| Layer | What shipped | Finding |
|---|---|---|
| Same-app multi-window | `windowTitleHint` + `claimedWindowIDs` | 16 |
| Cold start | opt-in `launchTarget` in preflight / `coffer://apply?launch=true` | — |
| Agents | 8-tool `CofferMCPDispatcher` + `scripts/coffer-mcp` stdio JSON-RPC | 11, 18 |
| Focus / time | modular `Z_24` schedules + `open -g` Shortcuts | 14 |
| AirPlay TV | session-UUID-tolerant match + `coffer_project_to_airplay_tv` | 18 |
| Canvas capture | ceiling **8**, 5–8 gapless templates, Add Visible Windows | **22** |
| Agent window | deminiaturize + disable TAL; XCTest overlay guard; dirty-picker guard | 19–21 |

The apply coordinator did not fork. Every path still builds a
`LayoutApplyPreflightPlan` and executes `executeConfirmedPlan`. Growth
is matching, staging, and *not* wrecking the editor while you preview.

## 2. Matching is bipartite, not a dictionary

The naive model is `bundleIdentifier → zoneID`. That dies the moment
you have `Cursor (door)` and `Cursor (payments-api)` on the same
monitor. Relax the unique-bundle check without extra state and both
zones claim `"cursor-door"`: one window moves twice (`X = 0` then
`X = 756`), the other repo never moves.

Two invariants, both enforced:

1. **Schema:** a `bundleIdentifier` may appear twice **iff** every
   assignment for that bundle has a non-empty, case-insensitively unique
   `windowTitleHint`. `"door"` and `"DOOR"` collide.
2. **Runtime:** `buildPreflightPlan` carries `claimedWindowIDs`. Once a
   `DiscoveredWindow.id` is taken, later zones cannot see it.

Verified: three Cursor windows (`cursor-payments`, `cursor-door`,
`cursor-scratch`) → `door` to `(0, 25, 756×957)`, `payments` to
`(756, 25, 756×957)`, `scratch` left at `900×700`.

Cold start is the dual of that problem. `windowTitleHint` cannot match a
window that does not exist yet. Regular Apply still never launches
(Part 1’s no-surprise rule). Preflight **Launch Missing Apps** and
`coffer apply <name> --launch` are the only opt-in paths. Raycast’s
lesson, which we have not fully copied yet: type the launch
(`folder` / `url` / `arguments`) instead of one string — `cursor -n
~/Documents/door --goto AppState.swift:10` is how you get the *right*
window after a reboot.

## 3. Agents speak intent. Capture has to keep up.

CRUD tools (`create_layout(x,y,w,h)`) force the LLM to guess which of
three monitors holds Cursor. The dispatcher now exposes topology,
tether, stage, diagnose, snapshot, focus, AirPlay project, restore.
Tether is still the money tool: locate Cursor’s monitor, 65/35 split
(`983×957` + `529×957` on the 1512-pt usable Retina frame), unminimize
Simulator, leave the other two Dells alone, one undo checkpoint.

That only works if capture and stage can *describe* a 6-app desk.
They could not.

```mermaid
flowchart LR
    subgraph Before["Capture, cap 4"]
        W6["6 visible apps"] --> P4["prefix(4)"]
        P4 --> G22["default: 2×2"]
        G22 --> Drop["apps 5–6 dropped"]
    end
    subgraph After["Capture, ceiling 8"]
        W8["8 unique apps"] --> T{"count"}
        T -->|5| M["0.34 main + 2×2"]
        T -->|6| G32["3×2  0.33/0.34/0.33"]
        T -->|7| G34["3 top + 4 bottom"]
        T -->|8| G42["4×2"]
        M --> V["LayoutValidator 100% coverage"]
        G32 --> V
        G34 --> V
        G42 --> V
    end
```

Raising `4` to `8` in `prefix` without new templates still ran every
`count >= 4` through `grid2x2`. Finding 22. The canvas editor was never
capped — you could split to 10 zones by hand — Capture just refused to
author them.

What shipped:

- 5 = full-height `0.34` column + 2×2 on the remaining `0.66`
- 6 = 3×2 with `0.33 / 0.34 / 0.33` so the union is exactly `1.0`
- 7 = 3 across the top, 4 across the bottom
- 8 = 4×2
- **Add Visible Windows** (`plus.square.on.square` next to Capture)
  fills empty, non-blocked zones of the *current* draft. Zone rects do
  not change. “Coding already exists; put Simulator in the empty right
  zone” no longer means Capture-and-rebuild.
- A 9th unique app (`com.apple.Music` in the test) stays out. Eight is
  a workspace. Nine is Cove/Ikuna’s job.

MCP `coffer_stage_task_workspace` uses the same 5–8 templates
(`prefix(8)`). One partition function, two doors.

## 4. The AppKit tax on a menu-bar agent

WindowServer quirks (Part 1) were about *other* apps. These three are
about Coffer itself.

**Minimize is not Close.** `openWindow(id: "coffer.layoutEditor")` is a
no-op when that window already exists with `isMiniaturized == true`.
`LSUIElement` hides the Dock icon, so the user is stranded except for a
miniature tile on the right of the Dock. Five seconds later AppKit logs
`_kLSApplicationWouldBeTerminatedByTALKey=1` — a `MenuBarExtra` is not
a window for Transparent App Lifecycle. Fix: `deminiaturize(nil)` +
`makeKeyAndOrderFront(nil)` ourselves, and
`ProcessInfo.disableAutomaticTermination("Coffer menu-bar agent")` at
launch. (Finding 19)

**Hosted tests are a second Coffer.app.** `xcodebuild test` against the
same DerivedData rewrites the live Mach-O, TCC compares CDHashes
(`-67050`, `H"6eabac8a…"` vs `H"0c6a8eb0…"`), and `TEST_HOST` flashed a
real `1920×1080` overlay onto `DELL P2419H (1)`. Guard overlays with
`XCTestConfigurationFilePath`. Do not let tests overwrite the binary
you are clicking. (Finding 20; this is Finding 8’s cousin.)

**Preview is not an edit.** `hasUnsavedChanges` is `draft !=
savedBaseline`. Stamping `updatedAt` on a monitor-strip click — even
when the display was already the target — blocked workspace switches
with an unsaved-changes sheet. Guard `resolvedTargetDisplay != display`
before mutating. (Finding 21)

## 5. What we will not copy from Raycast

Raycast Create Layout confirmed three things we already aimed at
(same-app windows, launch targets, other-windows policy) and one thing
we just shipped (capture 8 + add visible). The rest of [§5](WORKSPACE_STATE_AND_COMPETITORS.md)
is a reject list with reasons:

| Raycast piece | Why not |
|---|---|
| Per-window X/Y offsets | Breaks the gapless invariant. We project `windowGapPoints` instead. |
| Absolute point geometry | Dies on display change. Normalized + UUID + Regular/Work exist specifically not to do this. |
| Close Others | Destructive; unsaved-document landmines. Shield or (later) Park. |
| Cloud Sync | Conflicts with `~/.config/coffer/` as source of truth. |
| 8 as a *canvas* limit | Fine as a capture default. A 34" ultrawide legitimately wants 6–10 zones. |

Still open, and we are honest about it: **Finding 15 is diagnosed, not
shipped.** `HEAD` still calls `activate(options: [.activateAllWindows])`
after apply (`SLSSetFrontProcessWithInfo` `0x100 allWindows`), which
orders unplaced sibling Terminal/iTerm2 windows across Spaces. The
targeted `kAXRaiseAction` path belongs next.

Park (`otherWindows: leave | park | shield`) and typed `launch`
arguments are the next schema moves. They live on the layout file, not
in `config.json`, so git keeps being the sync story.

## 6. Lessons, continued from Part 1

6. **Matching is stateful.** A dictionary of bundle IDs is not a
   matching algorithm. Claim IDs as you go.
7. **Ceilings need templates.** `prefix(N)` is not a partition. Every
   count you allow needs a gapless construction you can prove.
8. **Add ≠ Replace.** Capture authors a new partition. Filling empty
   zones of an existing one is a different verb, and users need both.
9. **Your own window is in the threat model.** `LSUIElement`, TAL,
   `openWindow`, hosted `TEST_HOST`, and dirty-state equality will
   surprise you as hard as Safari’s 90-pt companion bar.
10. **Steal the schema, reject the geometry.** Raycast’s layout-as-
    geometry-plus-launch-plus-others is right. Their offsets and Close
    Others are how you get 12-px overlaps and lost documents.

---

## Try it

```bash
xcodegen generate
xcodebuild -scheme Coffer -destination 'platform=macOS' -derivedDataPath build/DerivedData test
# 40 tests, including capture ceiling 8 and Add Visible Windows
```

- [Part 1](ENGINEERING_BLOG.md) · [Architecture](ARCHITECTURE.md)
- [Field notes 1–22](../community-notes/01-technical-field-notes.md)
- [Raycast steal / adapt / reject](WORKSPACE_STATE_AND_COMPETITORS.md)
- [Engineering report, incidents A–F](ENGINEERING_REPORT.md)

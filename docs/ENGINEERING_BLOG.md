# Building Coffer: A macOS Workspace Manager You Can See, Version, and Trust

*Engineering blog · Coffer for macOS (Swift / SwiftUI, macOS 14+) · Rexford*

> **TL;DR** — Rectangle is for throwing windows. Tiling window managers are
> for living inside a window manager. Coffer is for **named workspaces you can
> see on a canvas, version in `~/.config/coffer/`, and apply with confidence.**
> This post is about the engineering that makes those three verbs — *see,
> version, trust* — literal: a gapless-partition geometry engine, a
> git-diffable config store that can survive bad hand-edits, and an apply
> pipeline that previews everything, moves nothing without confirmation, and
> can undo what it did. Plus the pile of macOS Accessibility-API quirks we
> hit along the way, because that's where the real engineering lived.

Full diagrams live in [ARCHITECTURE.md](ARCHITECTURE.md); decisions in
[ADR.md](ADR.md); the gory field notes in
[`community-notes/01-technical-field-notes.md`](../community-notes/01-technical-field-notes.md).

---

## 1. The problem nobody had solved well

Every power user I know has the same Monday-morning ritual: reopen the
Coding layout, the Review layout, the Writing layout — by hand, dragging
windows into the same arrangement for the hundredth time.

The existing tools each solve a slice of this and strand you on the rest:

- **Snap utilities** (Rectangle, Magnet) are great at "put this window on
  the left half" and weak at everything above one window. Saved layouts, if
  they exist, hide in Settings forms and plist blobs you can't diff.
- **Tiling WMs** (yabai, Aerospace, Amethyst) give you config-as-code and
  total automation — at the cost of an always-on daemon lifestyle, keybind
  grammars, and in yabai's case, SIP trade-offs. Wonderful if you want to
  *live* in a window manager. Heavy if you just want three named layouts
  you control.
- **Almost everything** applies layouts as a leap of faith. Multi-window
  apps, missing apps, the wrong display — "restore my workspace" becomes a
  surprise reshuffle, with no undo.

So Coffer's bet, from [SPEC.md](../SPEC.md):

1. Design layouts on a **real canvas**, not a Settings table.
2. Keep them as **files you own** in `~/.config/coffer/`.
3. Apply them **cautiously**: preflight → confirm → apply → undo.
4. Refuse, on principle, ambient automation (no apply on plug/wake/open)
   and destructive cleanup (never launch, hide, minimize, or quit apps
   that aren't in the layout).

Those four product sentences became four hard engineering constraints, and
most of the architecture falls out of them.

## 2. System architecture

Coffer is a menu-bar agent (`LSUIElement`, no Dock icon) with exactly two
side-effect seams: a JSON store on disk, and one protocol in front of the
Accessibility API. Everything else is presentation, orchestration, or pure
domain logic.

```mermaid
flowchart TB
    subgraph Actors["External actors"]
        User["User"]
        CLI["CLI · Raycast · Alfred<br/>scripts/coffer"]
        Agent["AI agent<br/>MCP-style intents"]
        Dotfiles["Dotfiles editor / git"]
    end

    subgraph macOS["macOS platform"]
        TCC["TCC<br/>Accessibility trust"]
        WS["WindowServer + other apps<br/>AXUIElement · CGWindowList"]
        Screens["NSScreen / NSWorkspace<br/>display hot-plug notifications"]
    end

    subgraph Coffer["Coffer.app — LSUIElement menu-bar agent, @MainActor"]
        subgraph Presentation["Presentation — SwiftUI"]
            Popover["MenuBarExtra<br/>QuickActionsPopover"]
            Editor["Layout Editor Window<br/>760×640 · LayoutEditorView"]
            Sheets["Sheets<br/>ApplyPreflight · GuidedSetup<br/>QuickPlacementPicker"]
        end

        subgraph Orchestration["Orchestration"]
            AppState["AppState<br/>@Observable · single source of truth"]
            EditorVM["LayoutEditorViewModel<br/>draft vs baseline · dirty tracking"]
            URLRouter["CofferURLCommandRouter<br/>coffer://apply · span · rotate · snap · shield · undo"]
            MCP["CofferMCPDispatcher<br/>topology · tether · stage · focus · restore"]
        end

        subgraph Domain["Domain core — pure, testable"]
            Models["LayoutModels<br/>SavedLayout · LayoutZone · NormalizedRect"]
            Engine["ZonePartitionEngine<br/>split · merge · nudge · presets · assign"]
            Validator["LayoutValidator<br/>gapless-partition invariant"]
            Capture["ScreenArrangementCapture"]
            Geometry["DisplayGeometry<br/>normalized ↔ screen · display identity"]
        end

        subgraph Apply["Apply engine"]
            Coordinator["LayoutApplyCoordinator<br/>preflight · execute · undo · spanning"]
        end

        subgraph Platform["Platform adapters"]
            WinMgr["WindowManaging protocol"]
            AXAdapter["AccessibilityWindowAdapter<br/>AXUIElement · 200ms timeout"]
            Blocker["ScreenBlockerController<br/>NSPanel shields · Esc"]
            Overlay["ScreenOverlayPreviewController<br/>physical-monitor preview"]
        end

        ConfigStore["CofferConfigStore<br/>validate → atomic write → last-known-good"]
    end

    subgraph Disk["~/.config/coffer/"]
        ConfigJSON["config.json"]
        LayoutJSON["layouts/&lt;id&gt;.json"]
        Backup["backups/last-known-good/"]
    end

    User --> Popover
    User --> Editor
    CLI -->|"open -g coffer://…"| URLRouter
    Agent --> MCP
    Dotfiles -.->|"external edit"| LayoutJSON

    Popover --> AppState
    Editor --> EditorVM
    Sheets --> AppState
    EditorVM --> Engine
    URLRouter --> AppState
    MCP --> AppState
    AppState --> Coordinator
    AppState --> ConfigStore
    AppState --> WinMgr
    Coordinator --> Geometry
    Coordinator --> WinMgr
    WinMgr -.->|"implemented by"| AXAdapter
    AXAdapter --> WS
    AXAdapter --> Screens
    AXAdapter --> TCC
    AppState --> Blocker
    AppState --> Overlay
    ConfigStore --> ConfigJSON
    ConfigStore --> LayoutJSON
    ConfigStore --> Backup
    LayoutJSON -.->|"reload on activation"| ConfigStore
```

Three structural choices do most of the work:

**A compact popover, a real editor window.** The first design tried to
expand the `MenuBarExtra` popover into the editor. Transient popovers
dismiss on outside clicks, fight drag-and-drop and modal sheets, and leave
a postage-stamp canvas. So the popover stays at quick-actions size, and the
editor is a detachable utility window (760×640) — ADR-001. The product
thesis is "the canvas *is* the editor"; the window architecture had to
protect that.

**A pure domain core.** `ZonePartitionEngine`, `LayoutValidator`,
`ScreenArrangementCapture`, and the preflight planner take values in and
return values out. They never touch Accessibility. That's what makes the
interesting logic — geometry, matching, reflow — unit-testable with a fake
`WindowManaging` instead of a rack of real windows.

**`AppState` as the only orchestrator.** The SwiftUI views, the `coffer://`
URL router, and the agent dispatcher all call the same `AppState` methods
a button click calls. Automation can't bypass permission checks, undo
capture, or outcome reporting, because there's no second path to the
window manager.

## 3. The gapless invariant: geometry you can prove

A Coffer layout is a set of zones in **normalized coordinates** (`0…1` in
both axes) over the display's *usable* frame — the area left after the
menu bar and Dock. Normalized geometry is what lets one layout survive a
move from a 1512pt laptop panel to a 1920×1080 Dell: the layout describes
proportions, and `DisplayGeometry.screenRect` projects them onto whatever
usable frame is connected, with optional breathing-gap insets.

The invariant is strict: zones must be in-bounds, non-overlapping, and
collectively cover 100% of the display. No gaps, no overlaps, ever. It's
enforced twice, for two different reasons:

- **By construction** in the editor. Split, add, remove (neighbours expand
  to fill), shared-edge nudge, divider drag, and presets are all written
  to preserve the partition, with a 12% minimum zone dimension so you
  can't drag a zone into oblivion.
- **By validation** at every trust boundary. `LayoutValidator` checks the
  pairwise-overlap condition and then verifies full coverage by testing
  the midpoint of every cell in the grid induced by all zone edges —
  an exact check, not an area approximation. It runs on every GUI save
  *and* every disk load, so a hand-edited JSON file gets the same scrutiny
  as the canvas.

That second enforcement is what makes the dotfiles story below safe to
offer at all.

## 4. Your workspaces, as files: `~/.config/coffer/`

```text
~/.config/coffer/
├── config.json            # preferences, shortcuts, layout order, active setup
├── layouts/<id>.json      # one file per workspace
└── backups/last-known-good/
```

One file per layout was a deliberate choice: edit one workspace, get a
one-file git diff. Encoding is deterministic (pretty-printed, sorted keys,
ISO-8601 dates), writes are atomic, and after every successful load or
save the whole library is snapshotted to `backups/last-known-good/`.

The interesting part is the *inbound* direction. Power users will edit
these files in their editor and `git pull` them on another machine, and
some of those edits will be wrong. So external changes are picked up on
app activation through a small state machine in `CofferConfigStore`:

- **Unchanged** — a 16-byte-per-file signature (byte count + FNV-1a-64
  over a memory-mapped read) says nothing moved. No buffers retained, no
  work done.
- **Valid, editor clean** — decode, validate geometry, swap the library,
  refresh the backup.
- **Valid, editor dirty** — defer and tell the user, instead of silently
  clobbering the layout they're mid-edit on.
- **Invalid** — keep the last-known-good library live, leave the disk
  alone, and surface *what* is wrong. A typo in a JSON file can never wipe
  your workspaces.

GUI and file are two views of one source of truth — there is no hidden
`UserDefaults` shadow copy to drift out of sync.

## 5. Displays are flaky; identity has to be layered

A layout that says "the Dell on my desk" has to survive docks, adapters,
and macOS whims. Coffer stores a `DisplayReference` (hardware UUID, name,
pixel size, scale) per layout — actually two, because each layout carries
a **Regular** target (laptop at home) and a **Work** target (desk setup),
switchable in one click. Resolution at apply time is a three-tier ladder:

1. Exact hardware UUID (`CGDisplayCreateUUIDFromDisplayID`).
2. Localized name + resolution + scale factor.
3. A *remembered fallback* the user confirmed in preflight when the
   target was disconnected — persisted on the layout, never chosen
   silently.

Tier 1 exists because of a bug we watched happen: unplug one of two
identical `DELL P2419H` monitors and macOS renames the survivor from
`DELL P2419H (1)` to `DELL P2419H` while keeping its UUID. Name-based
matching sees a brand-new display; UUID matching doesn't blink. (Coffer
also listens for `didChangeScreenParametersNotification` so the UI never
offers you a monitor you just unplugged.)

## 6. Apply: preflight, confirm, undo — and a fast lane

This is the flow the whole product is named for. Here it is end to end:

```mermaid
sequenceDiagram
    autonumber
    actor User
    participant UI as Editor / Menu bar UI
    participant AS as AppState
    participant Coord as LayoutApplyCoordinator
    participant WM as WindowManaging<br/>(AccessibilityWindowAdapter)
    participant AX as macOS AX / WindowServer
    participant Store as CofferConfigStore

    User->>UI: Click "Preflight…"
    UI->>AS: beginApplyPreflight(layout)
    AS->>WM: isAccessibilityTrusted()
    WM->>AX: AXIsProcessTrusted()
    Note over AS,Coord: Plan building has zero side effects
    AS->>Coord: buildPreflightPlan(layout, profile)
    Coord->>WM: connectedDisplays()
    Coord->>Coord: resolveDisplay: UUID → name+res+scale → remembered fallback
    Coord->>WM: enumerateEligibleWindows(bundleIDs: assigned only)
    WM->>AX: AXUIElement per assigned app (200ms timeout)
    Coord->>Coord: classify zones: matched · missing · ambiguous<br/>compute target frames
    Coord-->>AS: LayoutApplyPreflightPlan
    AS-->>UI: Show preflight sheet
    User->>UI: Resolve ambiguous apps / fallback display — or Cancel
    alt Cancel
        UI->>AS: cancelApplyPreflight()
        Note over AS: Nothing ever moved
    else Confirm
        UI->>AS: confirmAndExecutePreflight()
        opt Remember fallback
            AS->>Store: saveLayout(with rememberedFallback)
        end
        AS->>Coord: executeConfirmedPlan(plan)
        Coord->>WM: re-enumerate assigned apps (fresh frames)
        Coord->>Coord: snapshot prior frames → undo transaction<br/>sort moves left→right, top→bottom
        loop Each planned move
            Coord->>WM: setWindowFrame(window, target)
            WM->>AX: unhide / unminimize / exit full-screen
            WM->>AX: position → size → position → size
            AX-->>WM: actual frame (possibly min-size clamped)
            Coord->>Coord: reflow abutting neighbours if clamped
        end
        opt Soft focus
            Coord->>WM: bringApplicationToFront per moved app
        end
        Coord-->>AS: report + undoTransaction
        AS-->>UI: "Applied 'Coding': 4 moved · 1 not open"
    end
```

Key properties, each one a reaction to a real failure mode:

- **Building the plan moves nothing.** It resolves the display, enumerates
  only the assigned apps' windows, and classifies every zone: *matched*,
  *missing* (app closed — reported, never launched), or *ambiguous*
  (multi-window app — you pick, or it stays put). Cancel is free.
- **Prior geometry is captured before the first move**, into a single
  in-memory undo transaction. Undo re-discovers the windows and puts
  every frame back; windows that closed in the meantime are reported,
  not treated as fatal. One apply, one undo — deliberately no history
  database.
- **Partial failure is a report, not a rollback.** Moves execute one at a
  time and continue past failures; the summary tells you exactly what
  moved, what wasn't open, and what refused.
- **There's also a fast lane.** `Apply Now (⌘↩)` builds the *same* plan,
  auto-selects the largest window for ambiguous apps, and executes. Early
  testing taught us that forcing every user through every dropdown felt
  like "the app doesn't arrange apps"; the answer wasn't to delete the
  preflight, it was to make it optional (ADR-005).
- **Soft focus, not eviction.** Optionally, moved apps are brought
  forward. Apps outside the layout are never hidden, minimized, or quit.
  For actual privacy — screen sharing, focus sessions — Coffer instead
  raises non-destructive dark `NSPanel` shields over other displays or
  marked zones, dismissible with `Esc` (ADR-007).

The same coordinator also powers multi-monitor spanning applies (one
workspace across all connected screens, one combined undo) and the
capture flow (live windows → deduped, spatially sorted, snapped into a
validated gapless draft you then refine on the canvas — never a silent
overwrite).

## 7. The Accessibility API is where good plans go to be humbled

Everything above is clean. Everything below is what macOS actually does.
These are condensed from our [field notes](../community-notes/01-technical-field-notes.md);
each one shipped as a fix in `AccessibilityWindowAdapter` or the coordinator.

**A hung app can freeze you for six seconds.** `AXUIElement` calls are
synchronous cross-process IPC, and the default messaging timeout is 6.0s.
Enumerate every running app — including the one sitting paused in a
debugger — and your apply stalls. Two defences: scope enumeration to the
layout's bundle IDs (for a 4-app layout, ~92% fewer AX round-trips), and
cap every element's timeout at 200ms.

**Electron apps lie about what they are.** Obsidian and Cursor report
`AXUnknown` subroles and keep hidden off-screen helper windows alive.
Filter strictly for `AXStandardWindow` and you skip them entirely; accept
everything and a ghost 500×500 window competes with the real one. Coffer
rejects only system-dialog/floating subroles, enforces a 160×140 floor
(which also filters Safari's 90pt full-screen companion window), and
cross-checks against on-screen `CGWindowList` windows.

**Apps clamp silently.** Give a 600px-minimum app a 480px zone and macOS
clamps it — no error, just a window now overlapping its neighbour. So the
coordinator sorts moves left-to-right/top-to-bottom, reads back the
*actual* frame after each move, and reflows abutting neighbours to start
where the clamped window really ended. Overlap becomes impossible by
construction rather than by hope.

**One `position` + one `size` is not a move.** Cross-display, a still-wide
window straddles the seam and gets clamped mid-flight; Electron runloops
coalesce rapid writes. The reliable sequence is
`position → size → position → size`, plus a +75ms settle pass that
re-applies if the frame drifted more than 2pt.

**Animations eat your writes.** Unminimizing or exiting full-screen hands
the window to a Dock/Space animation for a few hundred milliseconds, and
geometry writes during it are discarded. Coffer unhides, unminimizes, exits
`AXFullScreen`, then re-applies on a short schedule (+0.20s…+1.05s) so the
window lands in its zone when the animation lets go.

**When Coffer is frontmost, "the focused window" is Coffer.** Clicking a snap
button in our own popover made `NSWorkspace.frontmostApplication` useless.
Focus resolution falls back through the last active external app to the
topmost layer-0 window in `CGWindowList` z-order.

And the operational favourite: **ad-hoc signing invalidates your TCC
grant on every rebuild.** macOS binds Accessibility trust to the binary's
CDHash; recompile and Settings still shows the toggle on while
`AXIsProcessTrusted()` returns false. Coffer ships a one-click
*Reset & Re-Add* (`tccutil reset …`) and a permission watch that runs
only while untrusted (ADR-008). If you develop AX tooling on macOS, you
will meet this bug; budget for it.

None of these defences live in the domain core. They're quarantined in
the adapter, behind `WindowManaging`, which is exactly why the core
stayed testable.

## 8. Automation without a second-class citizen problem

Two automation surfaces ride on the same core:

- **`coffer://` URLs + `scripts/coffer`** — `coffer apply "Code Review" work`,
  `coffer span`, `coffer rotate`, `coffer snap leftHalf`, `coffer shield on`,
  `coffer undo`. Raycast, Alfred, Stream Deck, and git hooks all get window
  management without shelling out to AppleScript geometry math.
- **Intent-level agent tools** (`CofferMCPDispatcher`) — built around how
  coding agents actually work. An agent mid-task doesn't know which of
  three monitors holds Cursor or how to compute gapless coordinates, and
  shouldn't have to. So instead of CRUD-over-rectangles it gets
  `coffer_inspect_desktop_topology` (the physical monitor map + what's
  where), `coffer_tether_companion_window` (dock Simulator beside the
  active editor at 65/35), `coffer_stage_task_workspace` (stage 1–4 apps
  into a valid partition, no coordinate math), focus sessions with
  shields, and `coffer_restore_checkpoint` (put every window back). Every
  staged apply captures the same undo transaction a human apply does —
  "restore checkpoint" *is* Undo.

The design rule: agents express *intent and relative placement*; Coffer
owns topology, geometry, and reversibility.

## 9. Testing the parts that can be tested

The test suite (`CofferTests`, four suites, 29 tests — all passing) is
concentrated where determinism lives: validator and store round-trips, external-edit reload
(clean/dirty/invalid), export/import collisions, partition-engine
operations and presets, setup-profile routing, capture, screen-block
planning, preflight classification, undo restoration, min-width reflow,
spanning applies, URL routing, and shortcut validation — all against a
fake `WindowManaging`, no real windows harmed.

What unit tests can't cover is WindowServer behaviour, which is why the
[field notes](../community-notes/01-technical-field-notes.md) exist:
every live-testing surprise (dual identical Dells, Simulator's locked
aspect ratio, TCC staleness) is written down with its root cause and fix,
and most became regression tests at the layer where they *can* be
expressed.

## 10. What we deliberately didn't build

- No ambient apply, ever. Plugging in a monitor changes nothing until
  you ask.
- No launching closed apps, no hiding/quitting bystanders.
- One window per app per layout; no title-regex matching (MVP scope —
  ambiguity is resolved by a human in preflight, not a heuristic).
- One-step, in-memory undo. No history database, no accounts, no sync
  service — git on `~/.config/coffer/` is the sync story.
- No polling, no analytics. Idle Coffer does nothing, measurably.

## 11. Lessons, if you're building macOS window tooling

1. **Put a protocol between you and Accessibility on day one.** The AX
   API's failure modes are per-app and per-animation; you'll be swapping
   strategies for months. A seam keeps that churn out of your geometry
   code — and makes the geometry code testable.
2. **Read back every frame you set.** Half the bugs above are invisible
   if you trust return codes. The actual frame is the only truth, and
   it's what makes downstream reflow possible.
3. **Design the file format like someone will `git blame` it.** Because
   your best users will. Deterministic encoding and one-file-per-entity
   cost nothing and buy you the dotfiles crowd.
4. **Make the cautious path and the fast path the same path.** Preflight
   and one-click apply share one plan type and one executor; they differ
   only in who resolves ambiguity. Two engines would have diverged.
5. **Write down the platform quirks as you find them.** macOS window
   behaviour is folklore-grade knowledge. Our field notes have saved
   more debugging time than any single abstraction in the codebase.

---

## Try it / read more

```bash
xcodegen generate
xcodebuild -scheme Coffer -destination 'platform=macOS' -derivedDataPath build/DerivedData test
xcodebuild -scheme Coffer -destination 'platform=macOS' -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Debug/Coffer.app
```

- [System architecture & sequence diagrams](ARCHITECTURE.md)
- [Architecture decision records](ADR.md)
- [Engineering implementation & incident report](ENGINEERING_REPORT.md)
- [Part 2: matching, agents, canvas growth](ENGINEERING_BLOG_PART2.md)
- [Technical field notes (22 macOS findings)](../community-notes/01-technical-field-notes.md)
- [Product spec](../SPEC.md) · [PRD](../PRD.md) · [README](../README.md)

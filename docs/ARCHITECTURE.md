# Coffer — System Architecture

**Product:** Coffer for macOS — a native menu-bar workspace & window manager  
**Platform:** macOS 14 Sonoma+, Swift / SwiftUI, XcodeGen (`project.yml`)  
**Status:** Implemented (Phases 0–6) · Bundle ID `app.coffer.macos`  
**Companion docs:** [README](../README.md) · [Contributing](../CONTRIBUTING.md)

> **One-sentence architecture:** A menu-bar agent with a canvas editor and a
> purely functional gapless-layout core, whose only side effects flow through
> two narrow seams — a validated JSON store under `~/.config/coffer/` and a
> `WindowManaging` protocol over the macOS Accessibility API — so that every
> window move is previewed, confirmed, and reversible.

---

## 1. System context

Coffer is deliberately *not* a daemon and *not* a tiling window manager. It
does nothing while idle: no window polling, no analytics, no ambient apply on
display-connect, wake, or window-open. All work is triggered by an explicit
user (or agent/CLI) action.

External actors and systems:

| Actor / system | How it talks to Coffer |
|---|---|
| User | Menu-bar popover (quick actions, or the layout editor once opened), global shortcut (`⌥⌘D`), preflight sheets |
| CLI / Raycast / Alfred / git hooks | `scripts/coffer` → `coffer://` URLs → `CofferURLCommandRouter` |
| AI coding agents | 10 tools in `scripts/coffer-mcp`. The dispatcher owns topology, tethering, staging, focus, and checkpoint restore. `coffer_build_screen` places named apps on one display. `coffer_list_windows` reads titles inside the trusted app (`coffer://mcp/windows`) |
| macOS WindowServer / other apps | Accessibility (`AXUIElement`) attributes, `CGWindowList`, `NSScreen`, `NSWorkspace` |
| macOS TCC | Accessibility trust (`AXIsProcessTrusted`). Local builds use a stable Apple Development identity so the grant survives rebuilds — see ADR-008 |
| Dotfiles / git | Human-edited JSON under `~/.config/coffer/`, reloaded and validated on activation |

## 2. System architecture diagram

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
            Popover["MenuBarExtra<br/>QuickActionsPopover<br/>~316pt, quick actions only"]
            Editor["Layout Editor (in the popover)<br/>620×470<br/>LayoutEditorView"]
            Sheets["Sheets<br/>ApplyPreflight · GuidedSetup<br/>QuickPlacementPicker"]
            Banner["AccessibilityPermissionBanner"]
        end

        subgraph Orchestration["Orchestration"]
            AppState["AppState<br/>@Observable · single source of truth<br/>library · selection · undo · permission"]
            EditorVM["LayoutEditorViewModel<br/>draft vs savedBaseline<br/>dirty tracking · app tray"]
            URLRouter["CofferURLCommandRouter<br/>coffer://apply · span · rotate<br/>snap · shield · undo"]
            MCP["CofferMCPDispatcher<br/>inspect · tether · stage<br/>list windows · restore"]
        end

        subgraph Domain["Domain core — pure, testable, no live AX calls"]
            Models["LayoutModels<br/>SavedLayout · LayoutZone<br/>NormalizedRect · SetupProfile"]
            Engine["ZonePartitionEngine<br/>split · merge · nudge · presets<br/>assign · swap · rotate"]
            Validator["LayoutValidator<br/>gapless-partition invariant"]
            Capture["ScreenArrangementCapture<br/>live frames → gapless draft"]
            BlockPlanner["ScreenBlockPlanner<br/>shield regions"]
            Geometry["DisplayGeometry<br/>normalized ↔ screen rects<br/>UUID → name+res+scale → fallback"]
        end

        subgraph Apply["Apply engine"]
            Coordinator["LayoutApplyCoordinator<br/>buildPreflightPlan<br/>executeConfirmedPlan · executeUndo<br/>executeSpanningLayouts"]
        end

        subgraph Platform["Platform adapters"]
            WinMgr["WindowManaging protocol"]
            AXAdapter["AccessibilityWindowAdapter<br/>AXUIElement · 200ms timeout<br/>CGWindowList z-order fallback"]
            Blocker["ScreenBlockerController<br/>borderless NSPanel shields · Esc"]
            Overlay["ScreenOverlayPreviewController<br/>physical-monitor zone preview"]
        end

        subgraph Persistence["Persistence"]
            ConfigStore["CofferConfigStore<br/>validate → atomic write<br/>last-known-good backup<br/>FNV-1a disk signature"]
        end
    end

    subgraph Disk["~/.config/coffer/ — single source of truth"]
        ConfigJSON["config.json<br/>prefs · shortcuts · layoutOrder"]
        LayoutJSON["layouts/&lt;id&gt;.json<br/>one file per layout"]
        Backup["backups/last-known-good/"]
    end

    User --> Popover
    User --> Editor
    User --> Sheets
    CLI -->|"open -g coffer://…"| URLRouter
    Agent --> MCP
    Dotfiles -.->|"external edit"| LayoutJSON
    Dotfiles -.->|"external edit"| ConfigJSON

    Popover --> AppState
    Editor --> EditorVM
    Sheets --> AppState
    EditorVM --> Engine
    EditorVM --> Validator
    URLRouter --> AppState
    MCP --> AppState

    AppState --> EditorVM
    AppState --> Coordinator
    AppState --> ConfigStore
    AppState --> WinMgr
    AppState --> Blocker
    AppState --> Overlay
    AppState --> Capture

    Coordinator --> Geometry
    Coordinator --> Engine
    Coordinator --> WinMgr
    Capture --> Validator
    BlockPlanner --> Geometry

    WinMgr -.->|"implemented by"| AXAdapter
    AXAdapter --> WS
    AXAdapter --> Screens
    AXAdapter --> TCC
    Blocker --> Screens
    Overlay --> Screens

    ConfigStore --> ConfigJSON
    ConfigStore --> LayoutJSON
    ConfigStore --> Backup
    LayoutJSON -.->|"reloadIfChangedOnDisk<br/>on app activation"| ConfigStore
```

### Reading the diagram

- **Arrows point at dependencies.** Presentation depends on orchestration;
  orchestration depends on the domain core and on *protocols*, never directly
  on Accessibility. The only concrete AX code lives in
  `AccessibilityWindowAdapter`.
- **Two side-effect seams only.** (1) `CofferConfigStore` writes files;
  (2) `WindowManaging` moves windows. Everything between them — geometry,
  validation, preflight planning — is value-in/value-out and unit-tested with
  a fake window manager.
- **Automation re-enters through the front door.** The CLI and the MCP-style
  dispatcher do not reach around `AppState`; they call the same
  `applyLayoutImmediately`, `performQuickPlacement`, `undoLastLayoutApplication`
  paths a button click calls, so permission checks, undo capture, and
  reporting behave identically.

## 3. Component inventory

| Layer | Type / file | Responsibility |
|---|---|---|
| App entry | `Coffer/App/CofferApp.swift` | `MenuBarExtra` whose popover switches between quick actions and the editor (`MenuBarRoot`); `coffer://` URLs arrive through the app delegate; `LSUIElement` agent, no Dock icon (ADR-001) |
| Identity | `Coffer/App/ProductIdentity.swift` | Display name, config dir name, menu-bar symbol |
| Orchestration | `Coffer/App/AppState.swift` | Library snapshot, selected layout, active `SetupProfile`, permission state, preflight plan, single in-memory undo transaction, display-change observer |
| Editor state | `Coffer/Features/LayoutEditor/LayoutEditorViewModel.swift` | Draft vs. saved baseline (dirty tracking), zone selection, app tray, target-display resolution per profile |
| Domain models | `Coffer/Core/Layouts/LayoutModels.swift` | `SavedLayout`, `LayoutZone`, `NormalizedRect` (`0…1`), `DisplayReference`, `SetupDisplayTargets`, `CofferConfig`; schema v1 |
| Geometry engine | `Coffer/Core/Layouts/ZonePartitionEngine.swift` | Split/add/remove-merge, shared-edge nudge, divider drag, presets, assignment invariants (min zone `0.12`) |
| Validation | `Coffer/Core/Layouts/LayoutValidator.swift` | Gapless invariant: in-bounds, non-overlapping, 100% coverage via induced-grid midpoints; assignment checks |
| Shortcuts | `Coffer/Core/Layouts/ShortcutValidator.swift` | Reserved-chord and duplicate-chord rejection |
| Persistence | `Coffer/Core/Layouts/CofferConfigStore.swift` | Bootstrap, atomic writes, per-layout files, `last-known-good`, external-edit reload (16-byte FNV-1a stamp per file) |
| Window seam | `Coffer/Core/WindowManagement/WindowManaging.swift` | `WindowManaging` protocol, `DisplayGeometry`, `AccessibilityWindowAdapter`, `WindowMoveOutcome` |
| Apply engine | `Coffer/Core/WindowManagement/LayoutApplyCoordinator.swift` | Preflight planning, confirmed execution, min-size neighbour reflow, spanning multi-monitor apply, undo |
| Capture | `Coffer/Core/WindowManagement/ScreenArrangementCapture.swift` | Live windows → deduped (≤4 apps) gapless draft; never overwrites a saved layout silently |
| Shields | `Coffer/Core/WindowManagement/ScreenBlockerController.swift` | `ScreenBlockPlanner` + borderless non-activating `NSPanel` shields (ADR-007) |
| Monitor preview | `Coffer/Core/WindowManagement/ScreenOverlayPreviewController.swift` | Translucent zone overlay flashed/pinned on the physical target display |
| Automation | `Coffer/Core/MCP/CofferURLCommandRouter.swift`, `CofferMCPTools.swift` | `coffer://` commands; intent-level agent tools over `AppState` |
| Tests | `CofferTests/` (4 suites, 40 tests, all passing) | Validator/store, partition engine, window management/features, preflight/undo/shortcuts — all against fakes, no live windows |

## 4. Core invariants

1. **Gapless partition.** Zones are normalized rects in the display's *usable*
   frame (`NSScreen.visibleFrame`). Their union must cover `[0,1]×[0,1]`
   exactly — no overlaps, no gaps. Every editor operation preserves this *by
   construction*; `LayoutValidator` re-checks it on every save and load, so a
   hand-edited file can never smuggle in broken geometry.
2. **One app ↔ one zone per layout.** Enforced in `ZonePartitionEngine.assignApp`
   (assigning moves the app, clearing its old zone) and re-validated on disk load.
3. **No apply without a plan.** A `LayoutApplyPreflightPlan` is a pure value:
   building it moves nothing. Execution only happens from
   `executeConfirmedPlan` (or the direct-apply path, which builds the same
   plan and auto-resolves ambiguity — ADR-005).
4. **Undo is captured before movement.** `executeConfirmedPlan` snapshots
   prior frames into a single in-memory `LayoutUndoTransaction` *before* the
   first `setWindowFrame`. One transaction, one undo — no history database.
5. **Config is validated before it is trusted.** Disk state is only swapped
   in after decode + geometry validation; otherwise the in-memory
   last-known-good library stays live and the error is surfaced.
6. **Discovery is on-demand and scoped.** Windows are enumerated only when
   the user opens the picker, previews, captures, or applies — and then only
   for the bundle IDs in the layout (see §7).

## 5. Sequence diagrams

### 5.1 Apply a layout with preflight (the cautious path)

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
    AX-->>WM: true
    Note over AS,Coord: Plan building has zero side effects
    AS->>Coord: buildPreflightPlan(layout, profile)
    Coord->>WM: connectedDisplays()
    WM-->>Coord: [ConnectedDisplay] (UUID, usableFrame)
    Coord->>Coord: resolveDisplay: UUID → name+res+scale → remembered fallback
    Coord->>WM: enumerateEligibleWindows(bundleIDs: assigned only)
    WM->>AX: AXUIElement per assigned app (200ms timeout)
    AX-->>WM: windows (role, frame, title, minimized)
    WM-->>Coord: [DiscoveredWindow]
    Coord->>Coord: classify each zone:<br/>matched · missing · ambiguous (default = largest)<br/>targetFrame = screenRect(zone, usableFrame)
    Coord-->>AS: LayoutApplyPreflightPlan
    AS-->>UI: Show ApplyPreflightSheetView
    User->>UI: Pick window for ambiguous app /<br/>fallback display / soft focus — or Cancel
    alt User cancels
        UI->>AS: cancelApplyPreflight()
        Note over AS: plan discarded — nothing ever moved
    else User confirms
        UI->>AS: confirmAndExecutePreflight()
        opt Remembered fallback chosen
            AS->>Store: saveLayout(layout + rememberedFallback)
            Store->>Store: validate → atomic write → backup
        end
        AS->>Coord: executeConfirmedPlan(plan)
        Coord->>WM: enumerateEligibleWindows(assigned) — fresh frames
        Coord->>Coord: snapshot priorFrames → LayoutUndoTransaction<br/>sort moves left→right, top→bottom
        loop Each planned move
            Coord->>WM: setWindowFrame(window, targetFrame)
            WM->>AX: unhide / unminimize / exit full-screen if needed
            WM->>AX: position → size → position → size
            AX-->>WM: actual frame (may be clamped to app min-size)
            WM-->>Coord: .moved(actualFrame) or failure outcome
            Coord->>Coord: if actual overflows zone edge,<br/>reflow abutting neighbours
        end
        opt Soft focus enabled
            Coord->>WM: bringApplicationToFront(pid) per moved app
        end
        Coord-->>AS: LayoutApplyExecutionReport + undoTransaction
        AS->>AS: lastUndoTransaction = undoTransaction
        opt Layout has screen blocking
            AS->>AS: ScreenBlockPlanner → ScreenBlockerController.activate()
        end
        AS-->>UI: "Applied 'Coding': 4 moved · 1 not open"
    end
```

The direct **Apply Now (`⌘↩`)** path is the same diagram with the sheet
collapsed: `AppState.applyLayoutImmediately` builds the identical plan,
auto-selects the largest/primary window for ambiguous apps, and calls
`confirmAndExecutePreflight()` immediately. One engine, two levels of ceremony.

### 5.2 Undo the last apply

```mermaid
sequenceDiagram
    autonumber
    actor User
    participant AS as AppState
    participant Coord as LayoutApplyCoordinator
    participant WM as WindowManaging
    participant AX as macOS AX / WindowServer

    User->>AS: Undo Apply (menu bar / coffer://undo)
    AS->>Coord: executeUndo(lastUndoTransaction)
    Coord->>WM: enumerateEligibleWindows(bundleIDs: undo set)
    WM->>AX: query assigned apps only
    AX-->>WM: current windows
    loop Each PriorWindowState
        Coord->>Coord: match live window by id,<br/>else by pid + bundle ID
        alt Window still exists
            Coord->>WM: setWindowFrame(liveWindow, priorFrame)
            WM->>AX: position → size → position → size
            AX-->>WM: outcome
        else Window closed
            Coord->>Coord: record app as unavailable
        end
    end
    Coord-->>AS: LayoutUndoExecutionReport
    AS->>AS: lastUndoTransaction = nil (single-step)
    AS-->>User: "Undid 'Coding': restored 4 window(s)"
```

### 5.3 Capture current screen into an editable draft

```mermaid
sequenceDiagram
    autonumber
    actor User
    participant AS as AppState
    participant WM as WindowManaging
    participant Capture as ScreenArrangementCapture
    participant VM as LayoutEditorViewModel

    User->>AS: Capture Screen
    AS->>WM: connectedDisplays() + resolveDisplay(layout, profile)
    AS->>WM: enumerateEligibleWindows()
    WM-->>AS: [DiscoveredWindow] on all displays
    AS->>Capture: captureDraft(windows, display, profile)
    Capture->>Capture: keep windows ≥35% on target display<br/>dedupe by bundle ID (largest wins), cap 8<br/>5–8 get dedicated gapless templates (not 2×2)
    Capture->>Capture: sort by centre (left→right, top→bottom)<br/>infer split ratios → snap to gapless zones
    Capture-->>AS: SavedLayout draft (validated partition)
    AS->>VM: loadCapturedDraft(draft)
    Note over User,VM: Draft only — user edits on canvas,<br/>then Save writes via CofferConfigStore
```

### 5.4 External config edit (dotfiles round-trip)

```mermaid
sequenceDiagram
    autonumber
    actor User
    participant Disk as ~/.config/coffer/*.json
    participant AS as AppState
    participant Store as CofferConfigStore

    User->>Disk: edit layouts/<id>.json in editor / git pull
    User->>AS: Coffer becomes active (or "Reload Config from Disk")
    AS->>Store: reloadIfChangedOnDisk(isEditorDirty)
    Store->>Disk: computeDiskSignature (byteCount + FNV-1a per file)
    alt Signature unchanged
        Store-->>AS: .unchanged
    else Changed — decode + validate all files
        alt Valid and editor clean
            Store->>Store: lastKnownGood = snapshot; write backup
            Store-->>AS: .reloaded(snapshot)
            AS->>AS: swap library; reload selected layout into editor
        else Valid but editor has unsaved changes
            Store-->>AS: .deferredBecauseEditorDirty
            AS-->>User: "External change detected — Save or Revert to reload"
        else Invalid JSON / geometry
            Store->>Store: keep lastKnownGood in memory; disk untouched
            Store-->>AS: .rejectedInvalidExternalEdit(message)
            AS-->>User: "Kept last-known-good config; disk edit invalid: …"
        end
    end
```

### 5.5 Quick placement (focused-window snap)

```mermaid
sequenceDiagram
    autonumber
    actor User
    participant AS as AppState
    participant WM as AccessibilityWindowAdapter
    participant AX as macOS AX / CGWindowList

    User->>AS: Snap focused window (popover grid / picker / coffer://snap)
    AS->>WM: focusedEligibleWindow()
    WM->>AX: frontmost app → lastActiveExternalPID →<br/>CGWindowList z-order topmost external app
    AX-->>WM: DiscoveredWindow
    WM-->>AS: window + frame
    AS->>AS: display(containing: frame); normalizedRect(placement)<br/>→ screenRect in usableFrame
    AS->>WM: setWindowFrame(window, targetRect)
    WM->>AX: position → size → position → size (+75ms settle re-check)
    AX-->>WM: .moved(actualFrame)
    AS-->>User: outcome summary (or typed failure: no window, permission…)
```

## 6. Data architecture

```text
~/.config/coffer/
├── config.json                  # schemaVersion, preferences, shortcuts, layoutOrder
├── layouts/
│   └── <layout-id>.json         # one SavedLayout per file → clean per-file git diffs
└── backups/
    └── last-known-good/         # validated snapshot, rewritten after every good load/save
```

- **Format:** JSON, `JSONEncoder` with `[.prettyPrinted, .sortedKeys,
  .withoutEscapingSlashes]`, ISO-8601 dates. No third-party dependencies;
  diffs are deterministic.
- **Writes:** atomic (`Data.write(options: [.atomic])`) per file, after
  `LayoutValidator` passes. A failed validation writes nothing.
- **Fallback:** if `~/.config/coffer/` is not writable, Coffer falls back to
  `~/Library/Application Support/Coffer/` and surfaces the active path in the UI.
- **Change detection:** a `DiskSignature` of 16-byte stamps
  (`byteCount + FNV-1a-64`) per file over memory-mapped reads — no retained
  file buffers.
- **Layout files contain** geometry + bundle IDs only. No window titles, no
  usage data, nothing leaves the machine.

## 7. Platform seam: living with the Accessibility API

`AccessibilityWindowAdapter` is where every macOS quirk is quarantined:

| Quirk | Defence (in the adapter / coordinator) |
|---|---|
| Default AX IPC timeout is 6s; one hung app freezes the caller | `AXUIElementSetMessagingTimeout(..., 0.20)` on every app element |
| Enumerating all 25–35 running apps to move 2–4 windows | Bundle-scoped enumeration (`enumerateEligibleWindows(bundleIdentifiers:)`) — ~92% fewer AX round-trips |
| Electron apps report subrole `AXUnknown`; hidden 500×500 helper windows pollute `kAXWindows` | Only reject system-dialog/floating subroles; ≥160×140 size floor; cross-check against on-screen `CGWindowList` layer-0 rects |
| Fixed-size / aspect-locked windows (iOS Simulator) reject `kAXSize` | Position-first; if position succeeds, read back actual frame and report `.moved` |
| App min-width larger than its zone (e.g. 600px app in a 480px zone) | Coordinator reads back actual frames and reflows abutting neighbours — zero overlap by construction |
| Cross-display moves clamp mid-flight | `position → size → position → size`, plus a +75ms settle pass that re-applies if drift > 2pt |
| Minimized / full-screen windows ignore geometry during Dock/Space animations | Unhide, unminimize, exit `AXFullScreen`, then timed re-apply passes (+0.20s…+1.05s) |
| Coffer itself is frontmost when the user clicks its popover | Focus resolution falls back through `lastActiveExternalPID` to `CGWindowList` z-order |
| Two identical monitors; macOS renames `DELL P2419H (1)` → `DELL P2419H` on hot-plug | UUID-first display matching (`CGDisplayCreateUUIDFromDisplayID`), `didChangeScreenParametersNotification` refresh |
| AppKit (bottom-left) vs AX (top-left) coordinate origins | `ConnectedDisplay` stores both `usableFrame`/`fullFrame` (AX) and `appKitFrame`; AX moves use the former, `NSPanel` shields the latter |

## 8. Concurrency & lifecycle

- Everything UI- and AX-facing is `@MainActor`; domain value types are
  `Sendable`. There are no background queues to reason about.
- The only timers that exist are bounded and self-cancelling: the 1-second
  Accessibility-permission watch (only while untrusted, ADR-008) and the
  short settle/animation re-apply passes after a move.
- Display changes arrive via `NSApplication.didChangeScreenParametersNotification`;
  app-focus tracking via `NSWorkspace.didActivateApplicationNotification`.
  Neither ever triggers a layout apply.

## 9. Decision log

Architecture decisions (referenced above as ADR-001…ADR-008):
editor inside the menu bar popover, config-as-source-of-truth, gapless invariant,
setup profiles & display identity, dual apply paths, resilient AX placement,
non-destructive screen blocking, and TCC/signing behaviour.

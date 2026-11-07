# What a Junior / Mid-Level Engineer Would Learn From Scratch Today

**Context:** Building **Coffer for macOS** — a native Swift/SwiftUI menu-bar workspace manager, multi-monitor layout engine, dotfiles config store, and Model Context Protocol (MCP) server — from line 1 to live hardware verification on a 3-monitor Apple Silicon setup.

If you walked in this morning knowing basic programming (variables, functions, structs, UI views) but **nothing** about macOS internals, WindowServer, Inter-Process Communication (IPC), multi-monitor coordinate geometry, OS security/TCC, or AI agent tool design, here is the complete mental model you now own—complete with official documentation, local macOS SDK header paths, CLI debugging commands, and open-source references.

---

## Layer 1 — How a macOS Utility App Actually Works Under the Hood

### 1.1 Not Every App Lives in the Dock (`LSUIElement`)
- **What you might assume:** Every macOS app has an icon in the Dock and takes over the top menu bar when you click it.
- **How macOS actually works:** Setting `LSUIElement = true` in `Info.plist` registers the process with `LaunchServices` as an **agent / accessory app**. It runs in the top-right status bar (`MenuBarExtra`), never clutters `⌘Tab` or the Dock, and can still open full native SwiftUI windows on demand.

### 1.2 Why Menu-Bar Popovers Make Terrible Complex Editors (`ADR-001`)
- **What you might assume:** Put your entire UI inside the `MenuBarExtra` popover and just make it bigger when the user clicks "Edit".
- **What breaks:** On macOS 14+, `.menuBarExtraStyle(.window)` creates a transient panel. Clicking anywhere outside dismisses it, modal confirmation sheets or drag-and-drop gestures can accidentally close the popover mid-action, and a `360×340` popover leaves almost no room for a visual display canvas.
- **The architectural pattern:** Split the UI by interaction speed:
  1. **Transient Quick Popover (`~316pt` wide):** 1-click workspace Apply, `Regular`/`Work` toggle, 3×3 quick-snap grid, Rotate Apps, Undo, and Screen Block.
  2. **Detachable Utility Window (`760×640`):** Opened via `openWindow(id: "coffer.layoutEditor")` for deep visual editing, drag-and-drop zone assignment, and preflight inspection.

### 1.3 Drawing Over Physical Monitors Without Stealing Focus (`NSPanel`)
- **The problem:** How do you project a live translucent zone preview onto a second monitor—or black out a distracting monitor during a screen share—without deactivating the user's code editor?
- **The mechanism (`ScreenOverlayPreviewController.swift` & `ScreenBlockerController.swift`):**
  - Use an AppKit `NSPanel` configured with `styleMask: [.borderless, .nonactivatingPanel]`.
  - Set `level = .floating` (or `.statusBar`), `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]`, and `hidesOnDeactivate = false`.
  - For passive previews, set `ignoresMouseEvents = true` so mouse clicks pass straight through the overlay to the apps underneath.

### Resources for Layer 1
- **Apple Docs — `LSUIElement` (LaunchServices Agent App):** [Information Property List Key Reference: LSUIElement](https://developer.apple.com/documentation/bundleresources/information_property_list/lsuielement)
- **Apple Docs — SwiftUI `MenuBarExtra` & `.menuBarExtraStyle(.window)`:** [MenuBarExtra](https://developer.apple.com/documentation/swiftui/menubarextra) · [OpenWindowAction](https://developer.apple.com/documentation/swiftui/openwindowaction)
- **Apple Docs — Non-Activating Floating Panels (`NSPanel`):** [NSPanel](https://developer.apple.com/documentation/appkit/nspanel) · [NSWindow.StyleMask.nonactivatingPanel](https://developer.apple.com/documentation/appkit/nswindow/stylemask/nonactivatingpanel) · [NSWindow.CollectionBehavior](https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior) · [NSWindow.Level](https://developer.apple.com/documentation/appkit/nswindow/level)

---

## Layer 2 — How One App Controls Another App’s Windows (IPC & WindowServer)

### 2.1 Process Isolation & the Two Halves of macOS Window Inspection
Because every app runs in its own isolated virtual memory space, you cannot directly mutate another app's `NSWindow`. macOS provides two completely separate C APIs that you must combine:

1. **CoreGraphics Window List (`CGWindowListCopyWindowInfo`):**
   - Talks directly to the system `WindowServer`.
   - **Pros:** Extremely fast single-call snapshot of every window on screen, ordered front-to-back (Z-order), with owner `PID`, window layer (`kCGWindowLayer == 0` for normal app windows), and pixel bounds.
   - **Cons:** **Read-only.** It cannot move, resize, or unminimize a window, and with `.optionOnScreenOnly` it cannot see windows minimized to the Dock.
2. **Accessibility (`AXUIElement`):**
   - Uses **Mach Inter-Process Communication (IPC)** (`AXUIElementCreateApplication(pid)`) to send messages directly into the target application's main runloop.
   - **Pros:** Can read and write `kAXPositionAttribute`, `kAXSizeAttribute`, `kAXMinimizedAttribute`, and `"AXFullScreen"`, and trigger `kAXRaiseAction`.
   - **Cons:** Every attribute lookup is a synchronous cross-process network call over Mach ports.

### 2.2 The 6.0-Second Mach IPC Timeout Trap (and How to Cut IPC by 92%)
- **The trap:** By default, `AXUIElementCopyAttributeValue` waits up to **6.0 seconds** for a target app to reply. If *any* app on the user's Mac is beachballing or paused at an `lldb` breakpoint, scanning all 30 running apps freezes your own app's `@MainActor` main thread for 6 full seconds.
- **The two-part engineering fix (`WindowManaging.swift`):**
  1. **In-Process Bundle Filtering (92% IPC Reduction):** When applying or undoing a layout that only assigns 2 apps, filter `NSWorkspace.shared.runningApplications` by `bundleIdentifiers: Set<String>` *in memory* before creating any `AXUIElement` handle—dropping cross-process inspections from `50` app scans down to `4`.
  2. **Per-Handle Timeout Clamping:** Immediately call `AXUIElementSetMessagingTimeout(appElement, 0.20)` (`200ms`) on every `AXUIElement` handle so a hung background process can never stall the UI.

### Resources for Layer 2
- **Apple Docs — Quartz Window Services (`CGWindowList`):** [CGWindowListCopyWindowInfo](https://developer.apple.com/documentation/coregraphics/1455137-cgwindowlistcopywindowinfo) · [CGWindowListOption](https://developer.apple.com/documentation/coregraphics/cgwindowlistoption) · [Required Window List Keys (`kCGWindowLayer`, `kCGWindowBounds`, `kCGWindowOwnerPID`)](https://developer.apple.com/documentation/coregraphics/quartz_window_services/required_window_list_keys)
- **Apple Docs — `AXUIElement` & Messaging Timeouts (`ApplicationServices` / `HIServices`):** [AXUIElement.h Reference](https://developer.apple.com/documentation/applicationservices/axuielement_h) · [AXUIElementCreateApplication](https://developer.apple.com/documentation/applicationservices/1462085-axuielementcreateapplication) · [AXUIElementSetMessagingTimeout](https://developer.apple.com/documentation/applicationservices/1459055-axuielementsetmessagingtimeout) · [AXValue.h](https://developer.apple.com/documentation/applicationservices/axvalue_h)
- **Read the Unabridged C Headers Directly on Your Mac** (Apple's web docs leave out many comments that exist in the SDK headers):
  ```bash
  # Open the authoritative AXUIElement and CGWindow C headers in Cursor/Xcode:
  SDK=$(xcrun --show-sdk-path)
  ls "$SDK/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/Headers/"
  # Key files: AXUIElement.h, AXAttributeConstants.h, AXRoleConstants.h, AXActionConstants.h, AXValue.h, AXError.h
  ```
- **Visual GUI Tool — Xcode Accessibility Inspector:** Launch **Xcode → Open Developer Tool → Accessibility Inspector** to hover over any window on macOS and inspect its live `AXRole`, `AXSubrole`, `AXPosition`, `AXSize`, and actions in real time.

---

## Layer 3 — The Two Coordinate Systems of macOS (`AppKit` vs. `AXUIElement`)

### 3.1 Why `(0, 0)` Means Two Opposite Corners on the Same Mac
One of the biggest shocks in macOS development is that Apple uses two incompatible global coordinate systems simultaneously:

1. **AppKit (`NSScreen`, `NSWindow`, `NSPanel`):**
   - Origin `(0, 0)` is at the **bottom-left** corner of the primary display.
   - `+Y` points **upward** toward the sky.
2. **Accessibility (`AXUIElement`) & CoreGraphics (`CGWindow`):**
   - Origin `(0, 0)` is at the **top-left** corner of the primary display (right under the Apple menu icon).
   - `+Y` points **downward** toward the floor.

### 3.2 What Happens on Multi-Monitor Setups with Negative Coordinates
On our 3-display test bench:
- Primary MacBook Retina display (`3024×1964` / `1512×982pt`) is at `X = 0`.
- `DELL P2419H (1)` (`1920×1080`) sits to the left at `X = -1920`.
- `DELL P2419H (2)` (`1920×1080`) sits further left at `X = -3840`.

Because the MacBook screen (`982pt` high) and Dell monitors (`1080pt` high) have different heights and vertical alignment offsets, passing an `NSScreen.visibleFrame` directly to `AXUIElement` shifts windows vertically by hundreds of pixels!

### 3.3 The Exact Conversion Formula
To convert any AppKit rectangle `(x, y, width, height)` into Accessibility top-left coordinates using the primary screen's height `primaryHeight`:
```swift
let axY = primaryHeight - appKitRect.origin.y - appKitRect.height
```
In `ConnectedDisplay`, we explicitly store **both**:
- `usableFrame` and `fullFrame` (converted to top-left `AX` coordinates for moving app windows), and
- `appKitFrame` (raw bottom-left `AppKit` coordinates for placing `NSPanel` overlays and privacy shields).

### Resources for Layer 3
- **Apple Docs — `NSScreen` Frames & Usable Area:** [NSScreen](https://developer.apple.com/documentation/appkit/nsscreen) · [NSScreen.frame](https://developer.apple.com/documentation/appkit/nsscreen/1388387-frame) · [NSScreen.visibleFrame](https://developer.apple.com/documentation/appkit/nsscreen/1388369-visibleframe) · [NSScreen.backingScaleFactor](https://developer.apple.com/documentation/appkit/nsscreen/1388388-backingscalefactor)
- **Apple Archive — Cocoa Drawing & Coordinate Systems Guide:** [Cocoa Drawing Guide: Coordinate Systems and Transforms](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/CocoaDrawingGuide/Transforms/Transforms.html)
- **Apple Docs — Quartz Display Services (Top-Left Global Display Space):** [Quartz Display Services](https://developer.apple.com/documentation/coregraphics/quartz_display_services)

---

## Layer 4 — Why Real-World Apps Don’t Behave Like Textbook Examples

When you test a window manager against dummy test windows, everything works on the first try. When you test against real developer apps (Cursor, Obsidian, Safari, iOS Simulator, OrbStack), five hidden behaviors surface immediately:

### 4.1 Electron’s `"AXUnknown"` Subrole & Invisible Ghost Windows
- **The naive filter:** Only move windows where `kAXSubroleAttribute == "AXStandardWindow"`.
- **What happens:** Electron apps (Obsidian, Cursor, VS Code) draw custom frameless traffic lights, which causes macOS Accessibility to report `kAXSubroleAttribute = "AXUnknown"`. Filtering for `"AXStandardWindow"` skips every Electron app!
- **The twist:** If you simply accept all windows, inspecting Obsidian (`PID 77216`) reveals **14 windows at layer 0**: twelve `30px`-tall titlebar strips across all monitors, one hidden `500×500` off-screen helper window (`kCGWindowIsOnscreen` absent), and one real vault window.
- **The solution:** Never reject `"AXUnknown"` (only reject `kAXSystemDialogSubrole` and `kAXFloatingWindowSubrole`), require a minimum controllable size of `160×140pt` (eliminating `30px` strips and Safari's `1920×90` full-screen companion bar), and cross-check `AXWindows` against `CGWindowListCopyWindowInfo([.optionOnScreenOnly])` so off-screen ghost windows are ignored.

### 4.2 Cross-Display Straddle Clamping (`pos → size → pos → size`)
- **What happens:** You move a `1920×1080` Safari window from Monitor 1 (`X = -1920`) into a `672px`-wide right-hand zone on Monitor 2 (`X = -2592`) by setting `position` then `size`.
- **Why it fails:** The moment `position = -2592` is applied, the window is still `1920px` wide (`-2592 .. -672`), meaning **65% of the window (`1248px`) is still on Monitor 1**. `WindowServer` clamps the subsequent resize against Monitor 1's boundary or backing scale factor.
- **The solution:** Execute the 4-step sequence **`position → size → position → size`** followed by a **`+75ms` verification pass** on `@MainActor` that reads back `readAXFrame` and re-applies if any edge drifted by `> 2pt`.

### 4.3 Fighting macOS Animations (Dock Unminimize & Full-Screen Exit)
- **What happens:** If a window is minimized in the Dock (`kAXMinimizedAttribute == true`) or in a native Full Screen Space (`"AXFullScreen" == true`), setting `kAXMinimizedAttribute = false` and immediately setting `position`/`size` on the next line of code does nothing—the window lands back at its old size.
- **Why:** During the `~0.35s` Dock genie animation or `~0.70s` Full Screen Space transition, `WindowServer` locks the window's geometry transform and discards incoming `AX` frame mutations.
- **The solution:** Unhide the app (`app.unhide()`), unminimize (`kAXMinimizedAttribute = false`), fire `kAXRaiseAction`, and schedule follow-up frame-enforcement passes at **`+0.20s`, `+0.45s`, `+0.75s`, and `+1.05s`** so the window snaps into its target zone the instant the animation releases it.

### 4.4 Fixed-Size Windows (iOS Simulator) vs. Minimum-Width Clamping (OrbStack)
- **Fixed-Size (iOS Simulator):** Simulator locks its window size to the simulated iPhone/iPad bezel (`kAXSizeAttribute` is not settable). If you treat a failed resize as an error, Simulator never moves. Instead, check `AXUIElementIsAttributeSettable(..., kAXSizeAttribute)`—if `position` succeeds, record the move as `.moved` with its actual frame.
- **Minimum-Width Cascade (OrbStack `600px` vs. `480px` Zone):**
  - On a `1920px` monitor, a `25%` left zone is `480px` wide.
  - OrbStack enforces `NSWindow.minSize.width = 600px`. When told to resize to `480px`, macOS silently clamps OrbStack to `600px`, causing its right edge (`-3240`) to overlap the left `120px` of Obsidian (`-3360`)!
  - **The reflow algorithm (`LayoutApplyCoordinator.swift`):** Sort planned moves left-to-right (`minX`), then top-to-bottom (`minY`). After moving each window, read back its **actual** `AX` frame (`readAXFrame`). If `actualFrame.maxX > adjustedTarget.maxX + 4`, record the boundary shift (`-3360 → -3240`) and automatically shift and narrow all vertically overlapping right-hand neighbors (`Obsidian` becomes `648px` wide at `X = -3240`: `600 + 648 + 672 = 1920px`, zero overlap).

### Resources for Layer 4
- **Electron Custom Frameless Windows & macOS Subroles:** [Electron Docs: Custom Window Interactions & `titleBarStyle` on macOS](https://www.electronjs.org/docs/latest/tutorial/custom-window-interactions)
- **Open-Source macOS Window Managers (See How Others Handle `AXUIElement` Quirks):**
  - [**Rectangle** (`rxhanson/Rectangle` — Swift)](https://github.com/rxhanson/Rectangle) — Look at `AccessibilityElement.swift` and `WindowCalculation.swift` for cross-display `position → size → position` handling.
  - [**AeroSpace** (`nikitabobko/AeroSpace` — Swift)](https://github.com/nikitabobko/AeroSpace) — Modern tree-based tiling WM in Swift; documents macOS Accessibility limitations and Electron window heuristics in detail.
  - [**Amethyst** (`ianyh/Amethyst` — Swift)](https://github.com/ianyh/Amethyst) & [**Silica** (`ianyh/Silica`)](https://github.com/ianyh/Silica) — Accessibility wrapper layer for macOS windows.
  - [**yabai** (`koekeishiya/yabai` — C)](https://github.com/koekeishiya/yabai) — Deep reference on macOS `WindowServer`, Spaces, layers, and subroles.
  - [**Hammerspoon `hs.window`** (`Hammerspoon/hammerspoon` — Objective-C / Lua)](https://github.com/Hammerspoon/hammerspoon/blob/master/extensions/window/libwindow.m) — Classic reference for `AXUIElement` window manipulation workarounds.

---

## Layer 5 — Hardware Display Identity & Hotplug State Machines

### 5.1 Why `NSScreen.localizedName` Is a Lie When You Have Two Identical Monitors
- **What we observed live:** With two identical Dell monitors connected, macOS names them `"DELL P2419H (1)"` and `"DELL P2419H (2)"`.
- **The hotplug surprise:** The instant you unplug `"DELL P2419H (2)"`, macOS dynamically strips the `" (1)"` suffix from the still-connected first monitor, renaming it **`"DELL P2419H"`**!
- **Why naive code breaks:** Any UI dropdown or saved layout that keys displays by `localizedName` suddenly thinks `"DELL P2419H (1)"` was unplugged too.
- **The fix:**
  1. Extract the hardware UUID from CoreGraphics: `CGDisplayCreateUUIDFromDisplayID(screenNumber)`.
  2. Match displays using a 3-tier hierarchy: **Hardware UUID first** → **Name + Pixel Resolution + Scale Factor second** → **User-confirmed remembered fallback per `SetupProfile` (`Regular` vs. `Work`) third**.
  3. Observe `NSApplication.didChangeScreenParametersNotification` and automatically update stored display names whenever a UUID match is found with a newly stripped/added `(1)` suffix.

### 5.2 AirPlay TVs, Sidecar iPads & Why Wireless Displays Break Naive Matchers
- **How macOS treats AirPlay modes differently:**
  - **AirPlay Extended Display ("Use as Separate Display") & Sidecar:** `WindowServer` mounts a real virtual `NSScreen` with its own `visibleFrame`, `CGDirectDisplayID`, and `didChangeScreenParametersNotification` hotplug events. Full `AXUIElement` window tiling, live zone overlays, and `NSPanel` privacy shields work directly on the TV!
  - **AirPlay Screen Mirroring ("Mirror Built-in Display"):** Mirrors the primary `NSScreen` and often changes the aspect ratio from `16:10` (`1512×982pt` MacBook) to `16:9` (`1920×1080pt` Apple TV). Because Coffer stores zones in normalized `[0, 1] × [0, 1]` coordinates rather than hardcoded pixels, layouts adapt automatically.
  - **In-App Video AirPlay & Universal Control:** In-app video streaming only beams a single media buffer, and Universal Control forwards HID cursor/keyboard events to a separate OS kernel (`iPadOS` / remote `macOS`)—neither mounts an `NSScreen` in the local `WindowServer`.
- **The Wireless Reconnect Trap (Ephemeral UUIDs + Dynamic `720p`/`1080p` Stream Negotiation):**
  - Unlike a wired DisplayPort monitor with a burned-in hardware EDID, an AirPlay TV (`"Living Room Apple TV"`) can receive a new `displayUUID` on a later Wi-Fi session *and* renegotiate stream dimensions (`1920×1080` → `1280×720` when Wi-Fi bandwidth drops or when switching *"Optimize for Apple TV"*).
  - **The Fix (`DisplayGeometry.matchDisplay` & `AccessibilityWindowAdapter`):** Add a **Tier 2b Wireless Display Name-Affinity Match** (`DisplayReference.isAirPlayOrWireless`) so `"Living Room Apple TV"` matches even when its session UUID or stream resolution changes, plus a second **`+180ms` settle pass** alongside `+75ms` to absorb `30–60ms` Wi-Fi virtual framebuffer latency.

### Resources for Layer 5
- **Apple Docs — Hardware Display UUIDs (`ColorSync` / `CoreGraphics`):** [CGDisplayCreateUUIDFromDisplayID](https://developer.apple.com/documentation/colorsync/1458822-cgdisplaycreateuuidfromdisplayid) · [CGDisplayGetDisplayIDFromUUID](https://developer.apple.com/documentation/colorsync/1458812-cgdisplaygetdisplayidfromuuid)
- **Apple Docs — Hotplug Notification:** [NSApplication.didChangeScreenParametersNotification](https://developer.apple.com/documentation/appkit/nsapplication/1428473-didchangescreenparametersnotific)
- **CLI Command — Inspect Connected Display EDIDs, Resolutions & UUIDs:**
  ```bash
  system_profiler SPDisplaysDataType
  ```

---

## Layer 6 — macOS Security, TCC, and Why Recompiling Breaks Permissions

### 6.1 The Mystery of the "ON" Toggle That Returns `false`
- **The symptom:** You grant Coffer Accessibility permission in **System Settings → Privacy & Security → Accessibility**. The switch is visibly **ON**. You edit one line of Swift, recompile, and suddenly `AXIsProcessTrusted()` returns `false`.
- **The root cause (Mach-O `CDHash`):**
  - macOS **TCC (Transparency, Consent, and Control)** protects Accessibility (`kTCCServiceAccessibility`).
  - When you build locally with ad-hoc code signing (`CODE_SIGN_IDENTITY = "-"`), there is no stable Apple Developer certificate authority. So TCC binds your permission grant to the exact cryptographic **Code Directory Hash (`CDHash`)** of the compiled binary.
  - Recompiling changes the binary's `CDHash`. System Settings still shows the toggle **ON** for the *previous* binary hash, while the kernel blocks the *new* binary!
- **The fix:** Run `/usr/bin/tccutil reset Accessibility app.coffer.macos` (wired up to a 1-click **Reset & Re-Add** button in the app banner) and poll `AXIsProcessTrusted()` on a 1-second timer *only* while untrusted so the warning banner vanishes the instant the user flips the switch.

### Resources for Layer 6
- **Apple Docs — Checking & Prompting for Accessibility Trust:** [AXIsProcessTrusted](https://developer.apple.com/documentation/applicationservices/1460720-axisprocesstrusted) · [AXIsProcessTrustedWithOptions](https://developer.apple.com/documentation/applicationservices/1459186-axisprocesstrustedwithoptions)
- **Apple Tech Note — Inside Code Signing, Requirements, and `CDHash`:** [TN3126: Inside Code Signing: Requirements](https://developer.apple.com/documentation/technotes/tn3126-inside-code-signing-requirements) · [macOS Code Signing In Depth](https://developer.apple.com/documentation/security/code_signing_services)
- **CLI Commands — Inspect Binary `CDHash` and Reset TCC Permissions:**
  ```bash
  # 1. Inspect the Mach-O CDHash and designated code requirement of your built app:
  codesign -dvvv build/DerivedData/Build/Products/Debug/Coffer.app
  codesign -d -r- build/DerivedData/Build/Products/Debug/Coffer.app

  # 2. Reset stale Accessibility TCC entries for a bundle identifier:
  tccutil reset Accessibility app.coffer.macos
  ```

---

## Layer 7 — Computational Geometry & Fault-Tolerant Dotfiles Persistence

### 7.1 Proving a Layout Is 100% Gapless (`LayoutValidator.swift`)
- **Why normalize to `[0, 1] × [0, 1]`?** Storing zones as percentages of the screen's `usableFrame` means a layout created on a `1512×982` MacBook works seamlessly on a `1920×1080` external monitor or with any Dock size. Visual breathing gaps (`0–14pt`) are applied purely at render/apply time (`DisplayGeometry.screenRect(for:in:gapPoints:)`), keeping the underlying math cleanly normalized.
- **How do you prove `N` rectangles cover `[0, 1] × [0, 1]` with zero gaps and zero overlaps?**
  1. **Pairwise Overlap Check:** For every pair `(A, B)`, verify `min(A.maxX, B.maxX) - max(A.minX, B.minX) <= ε` or `min(A.maxY, B.maxY) - max(A.minY, B.minY) <= ε`.
  2. **The Induced Coordinate Grid Midpoint Proof:** Collect `0.0`, `1.0`, and every zone's `minX`, `maxX`, `minY`, `maxY` into sorted unique arrays `xs` and `ys`. This slices `[0, 1] × [0, 1]` into elementary grid cells. Test the center point `(midX, midY)` of every cell—if any cell midpoint is not covered by a zone, you not only know there is a gap, you can report the **exact uncovered coordinate `(uncoveredPointX, uncoveredPointY)`**!

### 7.2 Two-Way Dotfiles Sync (`~/.config/coffer/`) & 16-Byte FNV-1a Stamps
- **Why files instead of `NSUserDefaults`?** Power users track `~/.config/` in Git. Storing one file per workspace (`~/.config/coffer/layouts/<id>.json`) using `JSONEncoder` with `[.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]` produces deterministic, human-readable Git diffs.
- **Detecting external edits without wasting RAM:**
  - *Naive approach:* Keep `[String: Data]` in memory holding the full raw JSON bytes of every file to check if the user edited a file in Vim/Cursor.
  - *Systems approach (`CofferConfigStore.swift`):* Read files with `Data(contentsOf: url, options: .mappedIfSafe)` (virtual memory mapping) and compute a **64-bit FNV-1a hash** + byte count (`FileStamp`, just **16 bytes per file**).
  - Always write files atomically (`options: [.atomic]`) and maintain `~/.config/coffer/backups/last-known-good/` so a syntax typo in a hand-edited JSON file never wipes the user's workspaces.

### Resources for Layer 7
- **XDG Base Directory Specification (`~/.config/` convention):** [freedesktop.org XDG Base Directory Specification](https://specifications.freedesktop.org/basedir-spec/latest/)
- **FNV-1a 64-Bit Non-Cryptographic Hash Specification:** [Fowler–Noll–Vo Hash Function (IETF Draft & Constants `14695981039346656037` / `1099511628211`)](https://datatracker.ietf.org/doc/html/draft-eastlake-fnv)
- **Apple Docs — Memory-Mapped Reads & Atomic File Writes:** [Data.ReadingOptions.mappedIfSafe](https://developer.apple.com/documentation/foundation/nsdata/readingoptions/mappedifsafe) · [Data.WritingOptions.atomic](https://developer.apple.com/documentation/foundation/nsdata/writingoptions/atomic) · [JSONEncoder.OutputFormatting.sortedKeys](https://developer.apple.com/documentation/foundation/jsonencoder/outputformatting/sortedkeys)

---

## Layer 8 — How to Design MCP Tools for AI Coding Agents

### 8.1 Why CRUD Wrappers Fail for LLMs
- **The naive MCP design:** Expose your internal database operations as tools: `create_layout(zones: [{x, y, width, height}])`, `apply_layout(id)`.
- **Why agents fail with CRUD:** When an AI agent in Cursor or Claude Code launches iOS Simulator or a browser to test your app, the LLM does **not** know:
  - Which of your 3 monitors currently holds the active `Cursor` window,
  - Whether `Simulator` is minimized in the Dock, or
  - How to calculate normalized coordinates without disturbing your other two monitors.

### 8.2 Intent & Relative Spatial Tethering (`CofferMCPTools.swift`)
Instead of forcing the LLM to do geometry math, design tools around **agent intent and relative anchors**:
- `coffer_inspect_desktop_topology` — Returns the physical left-to-right screen map (`orderLeftToRight`, `displayUUID`, `originX/Y`, `isAirPlayOrWireless`, `visibleApps`) plus `minimizedAppsInDock`.
- `coffer_tether_companion_window(anchorApp: "Cursor", companionApp: "Simulator", companionRatio: 0.35)` — Automatically finds whichever monitor holds `Cursor`, gives `Cursor` `65%` on the left, unminimizes `Simulator` from the Dock into the right `35%`, and records an undo checkpoint.
- `coffer_project_to_airplay_tv(apps: ["Safari", "Simulator"], primaryRatio: 0.50)` — Locates a connected AirPlay TV, Apple TV, or Sidecar iPad (`isAirPlayOrWireless`), unminimizes and tiles the specified apps onto the TV in a validated gapless split (`640×720` each on a 720p stream or `960×1080` on 1080p), and leaves your primary Mac coding display untouched.
- `coffer_focus_session(keepVisibleApps, shieldOtherDisplays: true)` — Stages the needed apps and raises `ScreenBlockerController` privacy shields before an agent records a browser demo or screen capture.
- `coffer_restore_checkpoint()` — Clears shields and restores every window (including windows projected onto an AirPlay TV) to its exact pre-task pixel frame in one call.

### Resources for Layer 8
- **Model Context Protocol (MCP) Official Specification & Tool Design:** [Model Context Protocol Introduction](https://modelcontextprotocol.io/introduction) · [MCP Tools Architecture & Best Practices](https://modelcontextprotocol.io/docs/concepts/tools)
- **Anthropic Engineering Guide — Building Effective Agents & Tool Interfaces:** [Building Effective Agents (Tool Design & Poka-Yoke Principles)](https://www.anthropic.com/research/building-effective-agents)
- **Swift Official MCP SDK:** [`modelcontextprotocol/swift-sdk`](https://github.com/modelcontextprotocol/swift-sdk)

---

## Appendix — Hands-On Terminal One-Liners to Explore macOS Window Internals Yourself

Any engineer can run these commands right now in Terminal on macOS to see everything described above in action:

```bash
# 1. Dump every visible layer-0 window on screen (Owner App, PID, Window ID, and Top-Left Bounds) via CoreGraphics:
swift -e '
import CoreGraphics, Foundation
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
for w in list where (w[kCGWindowLayer as String] as? Int) == 0 {
    let owner = w[kCGWindowOwnerName as String] ?? "?"
    let pid = w[kCGWindowOwnerPID as String] ?? 0
    let bounds = w[kCGWindowBounds as String] ?? [:]
    print("\(owner) (PID \(pid)): \(bounds)")
}
'

# 2. Compare AppKit bottom-left frames vs. Accessibility top-left frames across all connected monitors:
swift -e '
import AppKit
let screens = NSScreen.screens
let primaryH = screens.first?.frame.height ?? 0
for s in screens {
    let f = s.frame
    let axY = primaryH - f.origin.y - f.height
    print("\(s.localizedName): AppKit=\(f)  -->  AX=(\(f.origin.x), \(axY), \(f.width)x\(f.height))")
}
'

# 3. Read the raw Apple HIServices Accessibility C headers on your machine:
open "$(xcrun --show-sdk-path)/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/Headers"
```

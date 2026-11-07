# Community Notes & Engineering Findings — Building Coffer for macOS

Recovered and structured using the [`recover-community-findings`](../.cursor/skills/recover-community-findings/SKILL.md) skill from building, optimizing, and live-testing **Coffer** on a 3-monitor Apple M3 Pro setup (`Built-in Liquid Retina XDR` + two identical `DELL P2419H` 1080p monitors).

## Contents

1. [**`01-technical-field-notes.md`**](01-technical-field-notes.md)  
   **22 deep technical findings** structured with *The Naive Assumption → What Actually Happened in the Wild → The Root Cause → The Fix*, covering:
   - **Finding 1:** Minimum-Width Cascade Across Abutting Zones (`OrbStack 600px` vs. `Obsidian`)
   - **Finding 2:** Electron’s `"AXUnknown"` Subrole & Off-Screen `500×500` Helper Windows
   - **Finding 3:** Safari’s `1920×90` Full-Screen Companion Window
   - **Finding 4:** Cross-Display Straddle Clamping (`pos → size → pos → size` + `+75ms / +180ms` Settle Passes)
   - **Finding 5:** Minimized Windows in the Dock & Full-Screen Space Animation Timing
   - **Finding 6:** Identical Dual Monitors & Dynamic OS Suffix Stripping on Hotplug
   - **Finding 7:** Negative-Origin Multi-Monitor Coordinate Flipping (`AppKit` vs. `AXUIElement`)
   - **Finding 8:** Ad-Hoc Code Signing (`-`) vs. macOS TCC CDHash Invalidation
   - **Finding 9:** The 6.0-Second `AXUIElement` IPC Timeout Trap & 92% IPC Reduction via Bundle-Scoped Enumeration
   - **Finding 10:** Memory-Mapped 64-Bit FNV-1a File Stamps (`16 bytes/file`) vs. Retaining Full JSON Buffers
   - **Finding 11:** Why CRUD-Style MCP Tools Fail for Desktop Window Management (Intent + Anchor Tethering vs. Coordinate Math)
   - **Finding 12:** A Multi-Monitor Apply That Undoes One Screen at a Time Is Not Undo (single merged `LayoutUndoTransaction`, deduped by `window.id`)
   - **Finding 13:** "Breathing Gaps" Will Eat Your Gapless Invariant If You Store Them (project the gap: full at edges, `gap/2` inside)
   - **Finding 14:** Zero-Polling Focus Mode & Overnight Time-Window Sync (`open -g` + Midnight Wrap-Around)
   - **Finding 15:** Why `.activateAllWindows` Breaks Multi-Monitor & Multi-Window Soft Focus (`SLSSetFrontProcessWithInfo` vs. Targeted `kAXRaiseAction`)
   - **Finding 16:** Same-App Multi-Window Disambiguation Without Collisions (`claimedWindowIDs` + `windowTitleHint`)
   - **Finding 17:** Why `SwiftUI.onDeleteCommand` Fails in a macOS Canvas Editor (`NSText` First Responder + Split-Sibling Geometry)
   - **Finding 18:** Wireless AirPlay / Apple TV Virtual Displays: Ephemeral Session UUIDs, Dynamic Stream Resolution Negotiation (`720p` ↔ `1080p`), & MCP TV Projection (`coffer_project_to_airplay_tv`)
   - **Finding 19:** Minimizing an `LSUIElement` Editor Makes SwiftUI `openWindow(id:)` a No-Op (`isMiniaturized` + `_kLSApplicationWouldBeTerminatedByTALKey=1`)
   - **Finding 20:** Background `xcodebuild test` as `TEST_HOST` Invalidates Live TCC (`status: -67050`) and Flashes Real `1920×1080` Overlays
   - **Finding 21:** `Equatable` Dirty Tracking Makes a No-Op Display Click Look Like an Unsaved Edit (`updatedAt = Date()`)
   - **Finding 22:** Raising Capture from 4 to 8 Without New Partitions Silently Drops Apps 5–8 into a 2×2 (`0.33+0.33+0.33 = 0.99` vs `epsilon = 1e-6`)
2. [**`02-twitter-x-threads.md`**](02-twitter-x-threads.md)  
   Ready-to-post 7-tweet flagship thread + **6-tweet live-testing forensics thread** + **15 standalone high-signal developer posts** (including `.activateAllWindows` vs `kAXRaiseAction`, `LSUIElement` + TAL, hosted XCTest vs live TCC, `Equatable` dirty tracking, and capture-ceiling 8 templates).
3. [**`03-linkedin-posts.md`**](03-linkedin-posts.md)  
   **4 ready-to-post LinkedIn posts** (Systems Engineering angle — 16 findings, Product Strategy "Missing Middle" angle, AI/MCP Architecture angle, and live-testing forensics Incidents C–F).

> **Re-recovery audit (2026-11-07 evening):** Re-mined live-testing incidents C–F (`docs/ENGINEERING_REPORT.md`, `03:52`–`04:19` UTC), `git log` (`cb2d09e`, `3db9803`, `0f90cb0`), and the current `feature/ui-ux-redesign` working tree. Kept: Findings 19–22. Finding 15 remains diagnosed on `fix/soft-focus-targeted-window-raise`; `HEAD` still calls `.activateAllWindows` from `bringApplicationToFront`. Discarded as low-signal: compact editor chrome restyle. Current test suite: **40 tests**.
4. [**`04-from-scratch-engineering-playbook.md`**](04-from-scratch-engineering-playbook.md)  
   **Complete 8-layer engineering curriculum** documenting everything a junior or mid-level engineer starting with zero knowledge of macOS internals, WindowServer, Accessibility IPC, coordinate geometry, TCC code-signing, dotfiles persistence, or MCP tool design would learn from scratch today.
5. [**`../docs/WORKSPACE_STATE_AND_COMPETITORS.md`**](../docs/WORKSPACE_STATE_AND_COMPETITORS.md)  
   **2026 Competitive Landscape & Workspace-Context Intelligence Report** analyzing direct layout competitors (`Moom`, `Rectangle Pro`, `Raycast Layouts`, `Panely`, `BetterStage`, `Putback`) and the "workspace state / project context" layer above geometry (`TileOrg`, `ShiftPlus`, `Cove`, `Ikuna`, `Bunch`). **§5 Raycast Create Layout — Steal / Adapt / Reject:** typed `launch` (folder / url / arguments), per-layout `otherWindows` (`leave` / `park` / `shield`), capture ceiling 8, Add Visible Windows, relative `coffer://snap` geometry; reject offsets, Close Others, and Cloud Sync.
6. [**`../docs/ENGINEERING_BLOG_PART2.md`**](../docs/ENGINEERING_BLOG_PART2.md)  
   Part 2 engineering blog: matching, agents, canvas growth (capture 8 + Add Visible Windows), and the `LSUIElement`/TAL/TCC tax.

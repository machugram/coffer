# Community Notes & Engineering Findings — Building Tidy for macOS

Recovered and structured using the [`recover-community-findings`](../.cursor/skills/recover-community-findings/SKILL.md) skill from building, optimizing, and live-testing **Tidy** on a 3-monitor Apple M3 Pro setup (`Built-in Liquid Retina XDR` + two identical `DELL P2419H` 1080p monitors).

## Contents

1. [**`01-technical-field-notes.md`**](01-technical-field-notes.md)  
   **14 deep technical findings** structured with *The Naive Assumption → What Actually Happened in the Wild → The Root Cause → The Fix*, covering:
   - **Finding 1:** Minimum-Width Cascade Across Abutting Zones (`OrbStack 600px` vs. `Obsidian`)
   - **Finding 2:** Electron’s `"AXUnknown"` Subrole & Off-Screen `500×500` Helper Windows
   - **Finding 3:** Safari’s `1920×90` Full-Screen Companion Window
   - **Finding 4:** Cross-Display Straddle Clamping (`pos → size → pos → size` + `+75ms` Settle Pass)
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
2. [**`02-twitter-x-threads.md`**](02-twitter-x-threads.md)  
   Ready-to-post 7-tweet technical thread + **7 standalone high-signal developer posts** (including the 6.0s `AXUIElement` IPC trap, MCP tool design for coding agents, spanning-apply undo, gap projection, and `open -g` Focus Mode sync).
3. [**`03-linkedin-posts.md`**](03-linkedin-posts.md)  
   **3 ready-to-post LinkedIn posts** (Systems Engineering angle — now 8 findings, Product Strategy "Missing Middle" angle, and AI/MCP Architecture angle).

> **Re-recovery audit (2026-11-07):** Re-mined `git log` (`9358d1a…`) and the current session against the signal filter. Kept: Findings 12–13. Discarded as low-signal: drag-to-swap/rotate, app icons, guided setup, `tidy://` CLI (features, not surprises). All 7 `TidyMCPTool` cases (`tidy_inspect_desktop_topology`, `tidy_stage_task_workspace`, `tidy_tether_companion_window`, `tidy_diagnose_layout_fit`, `tidy_focus_session`, `tidy_snapshot_and_codify`, `tidy_restore_checkpoint`) are now implemented in `TidyMCPDispatcher` (`Tidy/Core/MCP/TidyMCPTools.swift`), wired via `tidy://mcp/...` in `TidyURLCommandRouter`, and exposed over stdio JSON-RPC 2.0 via `scripts/tidy-mcp`.
4. [**`04-from-scratch-engineering-playbook.md`**](04-from-scratch-engineering-playbook.md)  
   **Complete 8-layer engineering curriculum** documenting everything a junior or mid-level engineer starting with zero knowledge of macOS internals, WindowServer, Accessibility IPC, coordinate geometry, TCC code-signing, dotfiles persistence, or MCP tool design would learn from scratch today.
5. [**`../docs/WORKSPACE_STATE_AND_COMPETITORS.md`**](../docs/WORKSPACE_STATE_AND_COMPETITORS.md)  
   **2026 Competitive Landscape & Workspace-Context Intelligence Report** analyzing direct layout competitors (`Moom`, `Rectangle Pro`, `Raycast Layouts`, `Panely`, `BetterStage`, `Putback`) and the "workspace state / project context" layer above geometry (`TileOrg`, `ShiftPlus`, `Cove`, `Ikuna`, `Bunch`).

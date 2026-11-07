# Community Notes & Engineering Findings — Building Tidy for macOS

Recovered and structured using the [`recover-community-findings`](../.cursor/skills/recover-community-findings/SKILL.md) skill from building, optimizing, and live-testing **Tidy** on a 3-monitor Apple M3 Pro setup (`Built-in Liquid Retina XDR` + two identical `DELL P2419H` 1080p monitors).

## Contents

1. [**`01-technical-field-notes.md`**](01-technical-field-notes.md)  
   **11 deep technical findings** structured with *The Naive Assumption → What Actually Happened in the Wild → The Root Cause → The Fix*, covering:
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
2. [**`02-twitter-x-threads.md`**](02-twitter-x-threads.md)  
   Ready-to-post 7-tweet technical thread + **4 standalone high-signal developer posts** (including the 6.0s `AXUIElement` IPC trap and MCP tool design for coding agents).
3. [**`03-linkedin-posts.md`**](03-linkedin-posts.md)  
   **3 ready-to-post LinkedIn posts** (Systems Engineering angle, Product Strategy "Missing Middle" angle, and AI/MCP Architecture angle).

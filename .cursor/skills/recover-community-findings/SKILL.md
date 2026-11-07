---
name: recover-community-findings
description: Mine, recover, and document deep, non-obvious engineering findings, debugging root causes, OS/framework quirks, and smart architectural solutions from coding sessions, git history, or agent transcripts. Use when the user asks to document interesting finds, extract war stories, write technical field notes, or share learnings with the tech community on X/Twitter, LinkedIn, or blog posts.
---

# Recover Community Findings

Recovers high-signal, non-obvious engineering discoveries from active or past coding sessions and packages them into:
1. **Technical Field Notes** (exact symptoms, root causes, measurements/coordinates, and code fixes)
2. **X / Twitter Threads & Standalone Posts** (concise, developer-first, zero fluff)
3. **LinkedIn Posts** (Systems Engineering angle + Product/Architecture angle)

---

## Workflow

Copy and track this checklist when executing the skill:

```markdown
- [ ] Step 1: Mine evidence from the session, git history, and runtime diagnostics
- [ ] Step 2: Filter for high-signal "smart finds" (apply the Signal Filter)
- [ ] Step 3: Structure each finding with exact numbers, APIs, and before/after behavior
- [ ] Step 4: Write Technical Field Notes (`community-notes/01-technical-field-notes.md`)
- [ ] Step 5: Draft X/Twitter & LinkedIn posts (`community-notes/02-twitter-x.md`, `03-linkedin.md`)
```

---

## Step 1: Mine Evidence

Gather concrete artifacts rather than relying on vague memory:

1. **Current conversation & recent fixes**: Inspect bug reports, unexpected runtime outputs, and multi-cause root-cause analyses from the session.
2. **Git history & diffs**:
   - Run `git log --oneline -20` and inspect fix commits (`git show <sha>`).
   - Look for commits where assumptions met real-world OS, browser, database, network, or hardware behavior.
3. **Agent transcripts (if recovering from earlier sessions)**:
   - Search transcripts or workspace docs (`docs/ADR.md`, `docs/ENGINEERING_REPORT.md`, test files) for edge-case tests added after live failures.

---

## Step 2: Apply the Signal Filter

Only keep findings where **naive expectation ≠ real-world behavior**. Discard routine CRUD or boilerplate work.

| High-Signal Finding (Keep) | Low-Signal Fluff (Discard) |
|---|---|
| An OS API silently ignores resize calls during a 0.4s animation window | "We used SwiftUI to build the settings view" |
| Two identical monitors share a display name until one is unplugged, stripping `(1)` | "We added a dropdown for selecting monitors" |
| A third-party app enforces a 600px min-width inside a 480px zone, requiring neighbor reflow | "We fixed a layout bug in CSS/Swift" |
| Ad-hoc code signing (`-`) changes the Mach-O CDHash on rebuild while TCC UI still shows ON | "Remember to grant Accessibility permissions" |

**Rule of thumb**: A senior engineer reading the finding should think *"I didn't know that happens—that just saved me 4 hours."*

---

## Step 3: Anatomy of a Great Finding

Every recovered finding **must** include four concrete elements:

1. **The Naive Assumption**: What any reasonable developer writes first.
2. **What Actually Happened in the Wild**: Exact API names, flags, pixel dimensions, status codes, or timing windows observed.
3. **The Root Cause**: *Why* the OS, runtime, protocol, or third-party app behaved that way.
4. **The Fix**: The exact algorithm, sequence, or invariant that solved it cleanly.

---

## Step 4: Output Structure (`community-notes/`)

Write findings into a dedicated `community-notes/` directory (or the folder requested by the user):

```text
community-notes/
├── README.md                        # Index of findings and social drafts
├── 01-technical-field-notes.md      # Deep reference with exact APIs, numbers, and fixes
├── 02-twitter-x-threads.md          # 5–7 post thread + 2 standalone high-signal posts
└── 03-linkedin-posts.md             # Systems Engineering post + Product/Architecture post
```

### Template — `01-technical-field-notes.md`

```markdown
## Finding N — [Specific, Counter-Intuitive Title]

### What happened
[1–2 sentences with exact numbers, coordinates, error codes, or process behavior.]

### Why naive code fails
[Explain the hidden interaction: e.g., subrole mismatch, animation race window, CDHash invalidation, min-width clamping.]

### The fix (`FileName.ext`)
- [Concrete step 1 with exact API/attribute names]
- [Concrete step 2 / verification test]
```

### Template — `02-twitter-x-threads.md`

- **Hook (Tweet 1)**: Name what you were building, the real-world test setup, and the contrast (*"X looks like 20 lines of code until you hit real-world edge cases. N wild things we learned:"*).
- **Body Tweets (2..N)**: One finding per tweet. Include at least one real symbol/API name (`AXUIElement`, `CGWindowListCopyWindowInfo`, `tccutil`) and one concrete number (`1920×90`, `600px vs 480px`, `+450ms`).
- **Standalone Posts**: Include 2 single-post stories focused on the single most surprising bug + fix.

### Template — `03-linkedin-posts.md`

- **Post 1 (Systems Engineering Angle)**: Lead with the technical contrast, list 4–5 numbered findings with bold titles and 2-sentence explanations, close with a takeaway on real-world edge cases.
- **Post 2 (Product / Architecture Angle)**: Explain the "missing middle" or architectural bet that forced you into these problems, and how solving them made the product feel fluid.

---

## Quality Checklist Before Finishing

- [ ] Every finding cites **exact symbol/API names** and **real measurements/numbers** from the session.
- [ ] Zero generic AI marketing buzzwords (*"revolutionary"*, *"game-changing"*, *"seamlessly leveraging"*).
- [ ] Each social post can be copy-pasted directly by the user without editing.

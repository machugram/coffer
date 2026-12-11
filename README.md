# Coffer

[![Dev](https://github.com/machugram/coffer/actions/workflows/dev.yml/badge.svg?branch=develop)](https://github.com/machugram/coffer/actions/workflows/dev.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-lightgrey)
![Swift](https://img.shields.io/badge/Swift-SwiftUI-orange)

Named, gapless workspaces for macOS. You draw zones on a canvas, assign apps, and apply the layout. Every window move is previewed, confirmed, and reversible.

[![Layout editor for the tria workspace](site/media/canvas.png)](https://coffer.magio.ie)

![Coffer layout editor in use](site/media/coffer-in-use.gif)

[coffer.magio.ie](https://coffer.magio.ie) · Default branch: [`develop`](https://github.com/machugram/coffer/tree/develop)

## Why it is interesting to read

- **A pure layout core.** `ZonePartitionEngine` turns a zone tree into screen rectangles with no gaps and no overlaps. It has no side effects, so the invariant is unit-tested directly ([ZonePartitionEngineTests](CofferTests/ZonePartitionEngineTests.swift)).
- **Two narrow seams for side effects.** Everything that touches the system goes through a validated JSON store under `~/.config/coffer/` or the `WindowManaging` protocol over the Accessibility API. The rest of the app runs against fakes in tests.
- **Idle means idle.** No daemon, no window polling, no analytics, and no automatic apply on display change or wake. Work starts only when a user, script, or agent asks for it.
- **Agent-safe automation.** Commands arrive as `coffer://` URLs. Each one that carries `rid=<id>` writes a receipt, so an MCP client learns whether the move actually happened instead of assuming it did.
- **One codebase, two builds.** The `Coffer` scheme is the window manager. The `CofferAgent` scheme compiles in the MCP placement routes. The split is done with a compilation condition and a stub, not a runtime flag.

Read the full design in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md): context diagram, component map, apply pipeline, and the decisions behind them.

## Project layout

```text
Coffer/
  App/                 App entry, AppState (single source of truth)
  Core/Layouts/        Models, zone partitioning, validation, config store
  Core/WindowManagement/  WindowManaging seam, apply coordinator, screen shields
  Core/MCP/            coffer:// command router, MCP routes (agent desk behind COFFER_AGENT)
  Core/Shortcuts/      Global shortcut handling
  Features/            SwiftUI: layout editor, quick actions, permissions, feedback
CofferTests/           XCTest unit tests
scripts/               coffer CLI, coffer-mcp server, build and packaging scripts
site/                  Static marketing site (Cloudflare Pages)
site/workspaces/       Sample workspaces offered on the site (.coffer.json)
site/usage.html        Usage guide
site/changelog.html    Release notes
man/                   Manual page for the coffer command
```

## Window manager and agent desk

| Piece | Scheme | Role |
| --- | --- | --- |
| Window manager | `Coffer` | Layout editor, shortcuts, apply/undo, free MCP tools |
| Agent desk | `CofferAgent` | Adds MCP placement (`coffer_build_screen`, tether, stage, AirPlay, titled windows) |

Both are MIT licensed and free to build and run.

## Sample workspaces

The site offers eight workspaces to import, kept in [site/workspaces](site/workspaces). Each one uses screen positions (`main`, `left`) rather than a display ID, so it fits any Mac. Research and Inbox are also bundled in the app: a fresh install starts with them.

| File | Workspace |
|---|---|
| `focus.coffer.json` | Safari on the left 60%, Notes and Terminal stacked on the right, 8pt gap |
| `research.coffer.json` | Safari on the left half, Preview and Notes stacked on the right (in the app) |
| `inbox.coffer.json` | Mail, Calendar and Messages (in the app) |
| `coding.coffer.json` | VS Code on the left 60%, Terminal and Safari stacked on the right |
| `writing.coffer.json` | Pages beside Notes, with an 8pt gap |
| `screen-share.coffer.json` | Safari to share, with Notes marked for the privacy shield |
| `two-screens.coffer.json` | VS Code on the main screen, Safari and Terminal on the screen to its left |
| `grid-2x2.coffer.json` | Four empty zones to fill in |

To use one, open the editor's ⋯ menu, choose **Import .coffer.json…** and pick the file. Coffer gives it a new ID and renames it if the name is taken. Change the apps on the canvas afterwards. Do not copy these files into `~/.config/coffer/layouts/`: that folder holds the full saved format, and a file in another format there stops the library from loading.

## Build from source

macOS 14 or later, Xcode, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
scripts/dev.sh        # build and run Coffer (Debug)
scripts/dev.sh agent  # build and run CofferAgent (Agent)
```

On first launch, allow Coffer under **System Settings → Privacy & Security → Accessibility**. Without that grant, window titles and placement do not work.

Signing on a fork is covered in [CONTRIBUTING.md](CONTRIBUTING.md). The notarized disk image is at [Coffer.dmg](https://pub-275ab62731d842efa46e3c315dee49ff.r2.dev/Coffer.dmg) (R2), with a [GitHub Releases](https://github.com/machugram/coffer/releases) mirror. `curl -fsSL https://coffer.magio.ie/install.sh | bash` clones and builds from source (read [site/install.sh](site/install.sh) first if you pipe scripts to a shell).

For signed production releases, `scripts/release.sh` builds, notarizes, and writes `dist/Coffer.dmg` (and `scripts/release.sh --publish` also pushes to Cloudflare R2, Cloudflare Pages, and GitHub Releases).

## Tests

```bash
scripts/dev.sh test              # Python tests + Coffer unit tests
scripts/dev.sh test CofferAgent  # Python tests + CofferAgent unit tests
```

CI runs both on every pull request (`.github/workflows/dev.yml`), for both the `Coffer` and `CofferAgent` schemes.

## MCP / agent

Open Coffer once so it writes `~/.config/coffer/mcp.token`. Then connect a client.

**Claude Code.** The repo ships a project-scoped [`.mcp.json`](.mcp.json) that starts `scripts/coffer-mcp-agent`. Run `claude` in the repo and approve the `coffer` server. To use it from any directory:

```bash
claude mcp add --scope user coffer -- /path/to/coffer/scripts/coffer-mcp-agent
```

**Claude Desktop.** Add this to `~/Library/Application Support/Claude/claude_desktop_config.json`, then restart the app:

```json
{
  "mcpServers": {
    "coffer": { "command": "/path/to/coffer/scripts/coffer-mcp-agent" }
  }
}
```

**Cursor.** [`.cursor/mcp.json`](.cursor/mcp.json) does the same. For the window manager's five free tools only, point any of these at `scripts/coffer-mcp` instead.

List the windows first. Then name the apps and the screen. `coffer_build_screen` places them and returns each size. `coffer_restore_checkpoint` undoes that.

Each `coffer://` command that carries `rid=<id>` gets a receipt in `~/.config/coffer/command-results/<id>.json`. `scripts/coffer-mcp` waits for it, so a tool reports failure when Coffer could not do the thing.

## Command line

`scripts/coffer` sends a command to the running app and waits for Coffer's receipt, so the exit status tells you whether it worked (0 done, 1 Coffer reported a failure, 2 bad usage, 3 no answer).

```bash
scripts/coffer apply "Main + stack"      # opens missing apps, then places them
scripts/coffer apply tria --no-launch    # place only what is already open
scripts/coffer snap rightHalf
scripts/coffer undo
scripts/coffer help
```

If several copies of Coffer are installed (for example in `/Applications` and in `build/`), set `COFFER_APP=/path/to/Coffer.app` to choose which one receives the command.

The app bundles the tool and its manual page ([man/coffer.1](man/coffer.1)), and the cask in [Casks/coffer.rb](Casks/coffer.rb) links both into the PATH and man path when it is installed:

```bash
brew tap machugram/coffer https://github.com/machugram/coffer
brew install --cask coffer
```

From the disk image, link them once (`sudo mkdir -p /usr/local/bin /usr/local/share/man/man1` first if those folders are missing): `sudo ln -s /Applications/Coffer.app/Contents/Resources/coffer /usr/local/bin/coffer` and `sudo ln -s /Applications/Coffer.app/Contents/Resources/coffer.1 /usr/local/share/man/man1/coffer.1`. From a checkout, use `scripts/coffer` and `man ./man/coffer.1`. The walkthrough for everything else is the [usage guide](https://coffer.magio.ie/usage), kept in [site/usage.html](site/usage.html).

## Updates

Coffer checks GitHub Releases about once a day, and on **⋯ → Check for Updates…**. A banner offers **Update Now**: it downloads the disk image, checks the published sha256, requires the new app to carry the same bundle identifier and Developer ID team as the running copy and to pass Gatekeeper, then swaps it in and reopens. Nothing is replaced unless every check passes. The copy has to be in `/Applications` or `~/Applications`; development builds and copies run from a disk image fall back to the release page. The code is [AppUpdateInstaller.swift](Coffer/Core/Updates/AppUpdateInstaller.swift). What each release changed is on the [changelog](https://coffer.magio.ie/changelog).

## Debugging

```bash
log stream --predicate 'subsystem == "app.coffer.macos"' --level debug
```

## Contributing and security

Pull requests go to `develop`: see [CONTRIBUTING.md](CONTRIBUTING.md). Report vulnerabilities privately: see [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE) © 2026 Rexford Machu

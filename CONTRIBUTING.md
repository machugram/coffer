# Contributing

Active branch: **develop** (repository default). Open pull requests against `develop`.

## What you need

- macOS 14 or later
- Xcode (with command-line tools)
- XcodeGen - `brew install xcodegen`

## Schemes

| Scheme | What it builds |
| --- | --- |
| `Coffer` | Window manager only |
| `CofferAgent` | Window manager plus the agent desk (MCP placement tools) |

## Build

```bash
scripts/dev.sh        # build and open Coffer (Debug)
scripts/dev.sh agent  # build and open CofferAgent (Agent)
```

### Signing on a fork

`scripts/dev.sh` defaults to Automatic signing, so Xcode picks your team. Accessibility (TCC) grants are tied to the signing identity, so a stable Apple Development identity avoids re-granting after every rebuild. To pin one, copy `.env.example` to `.env` (gitignored) and set `DEVELOPMENT_TEAM`, or export it:

```bash
DEVELOPMENT_TEAM=YOURTEAMID scripts/dev.sh project
```

Or ad-hoc for local tests (same pattern as CI):

```bash
scripts/dev.sh test
```

`scripts/release.sh` also reads `DEVELOPMENT_TEAM` and App Store Connect credentials from `.env` or the environment when building a Developer ID release.

## Accessibility

On first launch, allow Coffer under **System Settings → Privacy & Security → Accessibility**. Without that grant, window titles and placement do not work.

## Tests

```bash
scripts/dev.sh test              # Python tests + Coffer unit tests
scripts/dev.sh test CofferAgent  # Python tests + CofferAgent unit tests
```

The `.github/workflows/dev.yml` workflow runs these on every pull request.

## Releases and secrets

Copy `.env.example` to `.env` for local signing and publishing. Do not commit `.env`; every value in the example is a placeholder.

Notarized releases are built with `scripts/release.sh` (or `scripts/release.sh --publish` to also upload `Coffer.dmg` + `Coffer.dmg.sha256` to R2, deploy `site/` to Cloudflare Pages, and create/update the GitHub Release). When no local Developer ID certificate is in the keychain, `scripts/release.sh` exports with Xcode's **Cloud Managed Developer ID** and notarizes with the App Store Connect `.p8`. The `.github/workflows/release.yml` workflow runs automatically on `push` to `main` (when `DEVELOPER_ID_CERTIFICATE_P12` and `DEVELOPER_ID_CERTIFICATE_PASSWORD` secrets are set) as well as via `workflow_dispatch`. GitHub Releases stay as a mirror. The disk image is never committed to git.

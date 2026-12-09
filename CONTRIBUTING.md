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
scripts/generate-xcodeproj.sh
xcodebuild -scheme Coffer -destination 'platform=macOS' -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Debug/Coffer.app
```

Agent desk:

```bash
xcodebuild -scheme CofferAgent -configuration Agent -destination 'platform=macOS' -derivedDataPath build/DerivedData build
open build/DerivedData/Build/Products/Agent/Coffer.app
```

### Signing on a fork

`scripts/generate-xcodeproj.sh` defaults to Automatic signing, so Xcode picks your team. Accessibility (TCC) grants are tied to the signing identity, so a stable Apple Development identity avoids re-granting after every rebuild. To pin one, copy `.env.example` to `.env` (gitignored) and set `DEVELOPMENT_TEAM`, or export it:

```bash
DEVELOPMENT_TEAM=YOURTEAMID scripts/generate-xcodeproj.sh
```

Or ad-hoc for local tests (same pattern as CI):

```bash
xcodebuild test -scheme Coffer -destination 'platform=macOS' \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
```

`scripts/package-release.sh` also reads `DEVELOPMENT_TEAM` when picking a Developer ID identity.

## Accessibility

On first launch, allow Coffer under **System Settings → Privacy & Security → Accessibility**. Without that grant, window titles and placement do not work.

## Tests

```bash
python3 -I -m unittest discover -s scripts/tests -v
scripts/generate-xcodeproj.sh
xcodebuild test -scheme Coffer -destination 'platform=macOS' -derivedDataPath build/DerivedData \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=
```

The Test workflow runs these on every pull request.

## Releases and secrets

Copy `.env.example` to `.env` for local signing and packaging. Do not commit `.env`; every value in the example is a placeholder.

Notarized releases are cut on a Mac with an Xcode Apple ID that has **Cloud Managed Developer ID**, then notarized with the App Store Connect `.p8` and uploaded to the public R2 object (`Coffer.dmg`). The **Sign develop** workflow is manual (`workflow_dispatch`) for a self-hosted runner that already has that Xcode session; it is not run on every push. GitHub Releases stay as a mirror. The disk image is never committed to git.

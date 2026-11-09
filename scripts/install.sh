#!/usr/bin/env bash
# Build the window manager from source and open it.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="${COFFER_DERIVED_DATA:-$ROOT/build/DerivedData}"
APP="$DERIVED/Build/Products/Debug/Coffer.app"

cd "$ROOT"

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "Xcode is required." >&2
  exit 1
fi

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen is required. brew install xcodegen" >&2
  exit 1
fi

xcodegen generate
xcodebuild \
  -scheme Coffer \
  -destination 'platform=macOS' \
  -derivedDataPath "$DERIVED" \
  build

echo "Opening ${APP}"
echo "First launch: System Settings → Privacy & Security → Accessibility → Coffer."
open "$APP"

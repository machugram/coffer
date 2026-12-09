#!/usr/bin/env bash
# curl -fsSL https://coffer.magio.ie/install.sh | bash
set -euo pipefail

REPO="https://github.com/machugram/coffer.git"

if ! command -v git >/dev/null 2>&1; then
  echo "git is required." >&2
  exit 1
fi

if ! command -v xcodebuild >/dev/null 2>&1; then
  echo "Xcode is required." >&2
  exit 1
fi

if [[ -f project.yml && -d Coffer ]]; then
  ROOT="$PWD"
else
  ROOT="${COFFER_DIR:-$PWD/coffer}"
  if [[ ! -f "$ROOT/project.yml" ]]; then
    echo "Cloning ${REPO} into ${ROOT}"
    git clone --depth 1 --branch develop "$REPO" "$ROOT"
  fi
fi

cd "$ROOT"
exec "$ROOT/scripts/dev.sh"

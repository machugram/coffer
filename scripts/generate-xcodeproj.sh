#!/usr/bin/env bash
# Generate Coffer.xcodeproj. Forks override DEVELOPMENT_TEAM / CODE_SIGN_* in the environment.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

export PATH="/opt/homebrew/bin:/usr/local/bin:${PATH:-/usr/bin:/bin}"
# Maintainer overrides live in the gitignored .env (see .env.example).
if [ -f .env ]; then
  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a
fi

# Defaults work for any contributor: Xcode picks a team under Automatic signing.
export CODE_SIGN_STYLE="${CODE_SIGN_STYLE:-Automatic}"
export CODE_SIGN_IDENTITY="${CODE_SIGN_IDENTITY:-Apple Development}"
export DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-}"

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "xcodegen is required (brew install xcodegen)." >&2
  exit 1
fi

xcodegen generate

#!/usr/bin/env bash
# Single dev entry point: generate Coffer.xcodeproj, build/run Coffer or CofferAgent, or run tests.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

export PATH="/opt/homebrew/bin:/usr/local/bin:${PATH:-/usr/bin:/bin}"

has_explicit_team=0
explicit_team=""
if [[ "${DEVELOPMENT_TEAM+x}" == "x" ]]; then
  has_explicit_team=1
  explicit_team="$DEVELOPMENT_TEAM"
fi

if [[ -f "$ROOT/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  . "$ROOT/.env"
  set +a
fi

if [[ "$has_explicit_team" == 1 ]]; then
  export DEVELOPMENT_TEAM="$explicit_team"
fi

export CODE_SIGN_STYLE="${CODE_SIGN_STYLE:-Automatic}"
export CODE_SIGN_IDENTITY="${CODE_SIGN_IDENTITY:-Apple Development}"
export DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-}"

DERIVED="${COFFER_DERIVED_DATA:-$ROOT/build/DerivedData}"

usage() {
  cat <<'EOF'
Usage: scripts/dev.sh [command]

Commands:
  run                 Generate project, build Coffer (Debug), and open it (default)
  agent               Generate project, build CofferAgent (Agent), and open it
  test [SCHEME]       Run Python MCP/doc tests and xcodebuild tests (Coffer or CofferAgent)
  project             Regenerate Coffer.xcodeproj from project.yml via XcodeGen
  -h, --help          Show this help text
EOF
}

generate_project() {
  if ! command -v xcodegen >/dev/null 2>&1; then
    echo "xcodegen is required (brew install xcodegen)." >&2
    exit 1
  fi
  xcodegen generate
}

CMD="${1:-run}"
case "$CMD" in
  -h|--help|help)
    usage
    exit 0
    ;;
  project)
    generate_project
    ;;
  run)
    if ! command -v xcodebuild >/dev/null 2>&1; then
      echo "Xcode is required." >&2
      exit 1
    fi
    generate_project
    xcodebuild \
      -project "$ROOT/Coffer.xcodeproj" \
      -scheme Coffer \
      -configuration Debug \
      -destination 'platform=macOS' \
      -derivedDataPath "$DERIVED" \
      build
    APP="$DERIVED/Build/Products/Debug/Coffer.app"
    echo "Opening ${APP}"
    echo "First launch: System Settings → Privacy & Security → Accessibility → Coffer."
    open "$APP"
    ;;
  agent)
    if ! command -v xcodebuild >/dev/null 2>&1; then
      echo "Xcode is required." >&2
      exit 1
    fi
    generate_project
    xcodebuild \
      -project "$ROOT/Coffer.xcodeproj" \
      -scheme CofferAgent \
      -configuration Agent \
      -destination 'platform=macOS' \
      -derivedDataPath "$DERIVED" \
      build
    APP="$DERIVED/Build/Products/Agent/Coffer.app"
    echo "Opening ${APP}"
    echo "First launch: System Settings → Privacy & Security → Accessibility → Coffer."
    open "$APP"
    ;;
  test)
    SCHEME="${2:-Coffer}"
    if [[ "$SCHEME" != "Coffer" && "$SCHEME" != "CofferAgent" ]]; then
      echo "Unknown scheme '$SCHEME' (expected Coffer or CofferAgent)." >&2
      exit 2
    fi
    python3 -I -m unittest discover -s "$ROOT/scripts/tests" -v
    if ! command -v xcodebuild >/dev/null 2>&1; then
      echo "Xcode is required." >&2
      exit 1
    fi
    generate_project
    xcodebuild test \
      -project "$ROOT/Coffer.xcodeproj" \
      -scheme "$SCHEME" \
      -destination 'platform=macOS' \
      -derivedDataPath "$DERIVED" \
      CODE_SIGN_STYLE=Manual \
      CODE_SIGN_IDENTITY=- \
      DEVELOPMENT_TEAM=
    ;;
  *)
    echo "Unknown command: $CMD" >&2
    usage >&2
    exit 2
    ;;
esac

#!/bin/bash
# Build, sign, notarize, and optionally publish Coffer (R2, Cloudflare Pages, GitHub Release).
# Uses local Developer ID Application when present, otherwise delegates to scripts/sign-develop.sh
# (Cloud Managed Developer ID via App Store Connect API credentials in .env or env),
# falling back to Apple Development for local-only builds.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="${COFFER_DERIVED_DATA:-$ROOT/build/ReleaseDerived}"
APP="$DERIVED/Build/Products/AgentRelease/Coffer.app"
DIST="$ROOT/dist"
DMG="$DIST/Coffer.dmg"

export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:${PATH:-/usr/bin:/bin}"
if [[ -f "$ROOT/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  . "$ROOT/.env"
  set +a
fi

DO_PUBLISH=0
SKIP_BUILD=0
SKIP_R2=0
SKIP_SITE=0
SKIP_GITHUB=0

usage() {
  cat <<'EOF'
Usage: scripts/package-release.sh [options]

Options:
  --publish         Build/notarize and publish to Cloudflare R2, Cloudflare Pages, and GitHub Releases
  --publish-only    Skip building and publish the existing dist/Coffer.dmg and dist/Coffer.dmg.sha256
  --skip-r2         Skip uploading Coffer.dmg and Coffer.dmg.sha256 to Cloudflare R2
  --skip-site       Skip deploying site/ to Cloudflare Pages
  --skip-github     Skip creating/updating the GitHub Release
  -h, --help        Show this help text
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --publish)
      DO_PUBLISH=1
      ;;
    --publish-only)
      DO_PUBLISH=1
      SKIP_BUILD=1
      ;;
    --skip-r2)
      SKIP_R2=1
      ;;
    --skip-site)
      SKIP_SITE=1
      ;;
    --skip-github)
      SKIP_GITHUB=1
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
  shift
done

cd "$ROOT"

VERSION="$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' "$ROOT/project.yml" | head -n 1)"
if [[ -z "$VERSION" ]]; then
  echo "Could not read MARKETING_VERSION from $ROOT/project.yml" >&2
  exit 1
fi

pick_identity() {
  python3 - "$1" "$2" << 'PY'
import subprocess, sys
from datetime import datetime
prefix, team = sys.argv[1], sys.argv[2]
text = subprocess.check_output(["security", "find-identity", "-v", "-p", "codesigning"], text=True)
idents = []
for line in text.splitlines():
    if '"' not in line or ")" not in line:
        continue
    hash_ = line.split(")", 1)[1].strip().split()[0]
    name = line.split('"', 2)[1]
    if name.startswith(prefix + ":"):
        idents.append((hash_, name))
best = None
for hash_, name in idents:
    pems = subprocess.check_output(["security", "find-certificate", "-a", "-c", name, "-p"], text=True)
    parts = ["-----BEGIN CERTIFICATE-----" + c for c in pems.split("-----BEGIN CERTIFICATE-----") if c.strip()]
    for pem in parts:
        info = subprocess.check_output(["openssl", "x509", "-noout", "-subject", "-dates", "-fingerprint", "-sha1"], input=pem, text=True)
        fp = ou = end = ""
        for row in info.splitlines():
            if row.startswith("SHA1 Fingerprint="):
                fp = row.split("=", 1)[1].replace(":", "").upper()
            elif row.startswith("notAfter="):
                end = row.split("=", 1)[1]
            elif row.startswith("subject="):
                ou = next((p[3:] for p in row.split("/") if p.startswith("OU=")), "")
        if fp == hash_.upper() and ou == team:
            when = datetime.strptime(end, "%b %d %H:%M:%S %Y %Z")
            if best is None or when > best[0]:
                best = (when, hash_)
if best:
    print(best[1])
PY
}

has_asc_credentials() {
  local key_id="${APP_STORE_CONNECT_KEY_ID:-${ASC_KEY_ID:-}}"
  local issuer_id="${APP_STORE_CONNECT_ISSUER_ID:-${ASC_ISSUER_ID:-}}"
  local api_key="${APP_STORE_CONNECT_API_KEY:-}"
  if [[ -n "$key_id" && -n "$issuer_id" ]]; then
    if [[ -n "$api_key" || ( -n "${ASC_KEY_PATH:-}" && -f "${ASC_KEY_PATH}" ) ]]; then
      return 0
    fi
  fi
  return 1
}

NOTARY_DIR=""
cleanup_notary() {
  if [[ -n "$NOTARY_DIR" ]]; then
    rm -rf "$NOTARY_DIR"
  fi
}
trap cleanup_notary EXIT

if [[ "$SKIP_BUILD" == 0 ]]; then
  TEAM_ID="${DEVELOPMENT_TEAM:?set DEVELOPMENT_TEAM to your Apple team id}"
  DEVELOPER_ID="$(pick_identity "Developer ID Application" "$TEAM_ID")"

  if [[ -z "$DEVELOPER_ID" ]] && has_asc_credentials; then
    echo "No local Developer ID Application certificate; delegating to scripts/sign-develop.sh (Cloud Managed Developer ID)."
    "$ROOT/scripts/sign-develop.sh"
  else
    "$ROOT/scripts/generate-xcodeproj.sh"
    xcodebuild \
      -scheme CofferAgent \
      -configuration AgentRelease \
      -destination 'platform=macOS' \
      -derivedDataPath "$DERIVED" \
      build

    if [[ ! -d "$APP" ]]; then
      echo "AgentRelease app was not produced at $APP" >&2
      exit 1
    fi

    DEVELOPMENT_ID="$(pick_identity "Apple Development" "$TEAM_ID")"
    DISTRIBUTABLE=0
    if [[ -n "$DEVELOPER_ID" ]]; then
      IDENTITY="$DEVELOPER_ID"
      DISTRIBUTABLE=1
    elif [[ -n "$DEVELOPMENT_ID" ]]; then
      IDENTITY="$DEVELOPMENT_ID"
      echo "No Developer ID Application certificate for team $TEAM_ID."
      echo "Signing with Apple Development $IDENTITY"
      echo "Gatekeeper will block this disk image on other Macs until a Developer ID Application certificate is used."
    else
      echo "No code signing identity for team $TEAM_ID." >&2
      exit 1
    fi

    codesign --force --deep --options runtime --timestamp --sign "$IDENTITY" "$APP"
    codesign --verify --strict --verbose=2 "$APP"
    echo "Designated requirement:"
    codesign -d -r- "$APP"

    mkdir -p "$DIST"
    rm -f "$DMG"

    if [[ "$DISTRIBUTABLE" == 1 && -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
      NOTARY_DIR="$(mktemp -d)"
      NOTARY_ZIP="$NOTARY_DIR/Coffer.zip"
      ditto -c -k --keepParent "$APP" "$NOTARY_ZIP"
      xcrun notarytool submit "$NOTARY_ZIP" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" --wait
      xcrun stapler staple "$APP"
      echo "Notarized and stapled $APP"
    fi

    "$ROOT/scripts/make-dmg.sh" "$APP" "$DMG"

    if [[ "$DISTRIBUTABLE" == 1 && -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
      xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" --wait
      xcrun stapler staple "$DMG"
      echo "Notarized and stapled $DMG"
    elif [[ "$DISTRIBUTABLE" == 1 ]]; then
      echo "Developer ID signed, not notarized. Set NOTARY_KEYCHAIN_PROFILE to staple a ticket."
    fi

    SHA="$(shasum -a 256 "$DMG" | awk '{print $1}')"
    printf '%s  %s\n' "$SHA" "$(basename "$DMG")" > "$DMG.sha256"
    echo "Wrote $DMG.sha256"
  fi

  SHA="$(awk '{print $1}' "$DMG.sha256")"
  cat > "$DIST/coffer.rb" <<EOF
cask "coffer" do
  version "$VERSION"
  sha256 "$SHA"
  url "file://$DMG"
  name "Coffer"
  desc "Canvas-first macOS workspace manager"
  homepage "https://github.com/machugram/coffer"
  depends_on macos: ">= :sonoma"
  app "Coffer.app"
  binary "#{appdir}/Coffer.app/Contents/Resources/coffer"
  manpage "#{appdir}/Coffer.app/Contents/Resources/coffer.1"
end
EOF

  echo "Wrote $DMG"
  echo "sha256 $SHA"
  echo "Local cask: $DIST/coffer.rb"
fi

run_wrangler() {
  if command -v wrangler >/dev/null 2>&1; then
    wrangler "$@"
  elif command -v npx >/dev/null 2>&1; then
    npx --yes wrangler@4.14.0 "$@"
  else
    echo "wrangler or npx is required to publish to Cloudflare." >&2
    exit 1
  fi
}

if [[ "$DO_PUBLISH" == 1 ]]; then
  if [[ ! -f "$DMG" || ! -f "$DMG.sha256" ]]; then
    echo "Missing $DMG or $DMG.sha256; run without --publish-only first." >&2
    exit 1
  fi
  if ! xcrun stapler validate "$DMG" >/dev/null 2>&1; then
    echo "Refusing to publish unnotarized disk image ($DMG failed xcrun stapler validate)." >&2
    exit 1
  fi

  if [[ "$SKIP_R2" == 0 ]]; then
    R2_BUCKET="${COFFER_R2_BUCKET:-coffer-macos}"
    run_wrangler r2 object put "$R2_BUCKET/Coffer.dmg" \
      --file "$DMG" \
      --content-type application/x-apple-diskimage \
      --remote
    run_wrangler r2 object put "$R2_BUCKET/Coffer.dmg.sha256" \
      --file "$DMG.sha256" \
      --content-type text/plain \
      --remote
    echo "Uploaded $DMG and $DMG.sha256 to R2 bucket $R2_BUCKET"
  fi

  if [[ "$SKIP_SITE" == 0 ]]; then
    PAGES_PROJECT="${COFFER_PAGES_PROJECT:-coffer}"
    run_wrangler pages deploy "$ROOT/site" --project-name "$PAGES_PROJECT"
    echo "Deployed $ROOT/site to Cloudflare Pages project $PAGES_PROJECT"
  fi

  if [[ "$SKIP_GITHUB" == 0 ]]; then
    if ! command -v gh >/dev/null 2>&1; then
      echo "gh CLI is required to publish the GitHub release." >&2
      exit 1
    fi
    TAG="v$VERSION"
    if gh release view "$TAG" >/dev/null 2>&1; then
      gh release upload "$TAG" "$DMG" "$DMG.sha256" --clobber
    else
      gh release create "$TAG" "$DMG" "$DMG.sha256" \
        --title "Coffer $VERSION" \
        --notes "Notarized universal disk image. Primary download: R2 \`Coffer.dmg\`."
    fi
    echo "Published GitHub Release $TAG"
  fi
fi

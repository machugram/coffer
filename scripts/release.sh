#!/usr/bin/env bash
# Single sign & prod release script: archive universal Coffer.app, Developer ID sign,
# notarize/staple app and disk image, write dist/Coffer.dmg + dist/Coffer.dmg.sha256 +
# dist/coffer.rb, and optionally publish to Cloudflare R2, Cloudflare Pages, and GitHub Releases.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

export PATH="/opt/homebrew/bin:/usr/local/bin:$HOME/.local/bin:${PATH:-/usr/bin:/bin}"
if [[ -f "$ROOT/.env" ]]; then
  set -a
  # shellcheck disable=SC1091
  . "$ROOT/.env"
  set +a
fi

APP_STORE_CONNECT_KEY_ID="${APP_STORE_CONNECT_KEY_ID:-${ASC_KEY_ID:-}}"
APP_STORE_CONNECT_ISSUER_ID="${APP_STORE_CONNECT_ISSUER_ID:-${ASC_ISSUER_ID:-}}"
if [[ -z "${APP_STORE_CONNECT_API_KEY:-}" && -n "${ASC_KEY_PATH:-}" && -f "${ASC_KEY_PATH}" ]]; then
  APP_STORE_CONNECT_API_KEY="$(cat "${ASC_KEY_PATH}")"
fi

DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-GQQ72H5W85}"
export DEVELOPMENT_TEAM

DIST="$ROOT/dist"
DMG="$DIST/Coffer.dmg"

DO_PUBLISH=0
SKIP_BUILD=0
SKIP_R2=0
SKIP_SITE=0
SKIP_GITHUB=0

usage() {
  cat <<'EOF'
Usage: scripts/release.sh [options]

Options:
  --publish         Build/sign/notarize and publish to Cloudflare R2, Cloudflare Pages, and GitHub Releases
  --publish-only    Skip building and publish existing dist/Coffer.dmg and dist/Coffer.dmg.sha256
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

VERSION="$(sed -n 's/.*MARKETING_VERSION: "\(.*\)"/\1/p' "$ROOT/project.yml" | head -n 1)"
if [[ -z "$VERSION" ]]; then
  echo "Could not read MARKETING_VERSION from $ROOT/project.yml" >&2
  exit 1
fi

pick_local_developer_id() {
  python3 - "$DEVELOPMENT_TEAM" << 'PY'
import subprocess, sys
from datetime import datetime
team = sys.argv[1]
text = subprocess.check_output(["security", "find-identity", "-v", "-p", "codesigning"], text=True)
idents = []
for line in text.splitlines():
    if '"' not in line or ")" not in line:
        continue
    hash_ = line.split(")", 1)[1].strip().split()[0]
    name = line.split('"', 2)[1]
    if name.startswith("Developer ID Application:"):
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

WORK=""
cleanup() {
  if [[ -n "$WORK" ]]; then
    rm -rf "$WORK"
  fi
}
trap cleanup EXIT

if [[ "$SKIP_BUILD" == 0 ]]; then
  : "${APP_STORE_CONNECT_KEY_ID:?Set APP_STORE_CONNECT_KEY_ID (or ASC_KEY_ID in .env)}"
  : "${APP_STORE_CONNECT_ISSUER_ID:?Set APP_STORE_CONNECT_ISSUER_ID (or ASC_ISSUER_ID in .env)}"
  : "${APP_STORE_CONNECT_API_KEY:?Set APP_STORE_CONNECT_API_KEY (or ASC_KEY_PATH in .env)}"

  WORK="${RUNNER_TEMP:-$(mktemp -d)}"
  mkdir -p "$WORK"
  KEY_FILE="$WORK/AuthKey.p8"
  (
    umask 077
    if [[ "$APP_STORE_CONNECT_API_KEY" == -----BEGIN* ]]; then
      printf '%s\n' "$APP_STORE_CONNECT_API_KEY" > "$KEY_FILE"
    else
      printf '%s' "$APP_STORE_CONNECT_API_KEY" | base64 --decode > "$KEY_FILE"
    fi
  )

  # Keep the checked-in project team blank while building from a clean XcodeGen project.
  DEVELOPMENT_TEAM="" "$ROOT/scripts/dev.sh" project

  LOCAL_DEVELOPER_ID="$(pick_local_developer_id)"
  ARCHIVE="$WORK/Coffer.xcarchive"

  if [[ -n "$LOCAL_DEVELOPER_ID" ]]; then
    echo "Signing with local Developer ID Application identity: $LOCAL_DEVELOPER_ID"
    xcodebuild \
      -project "$ROOT/Coffer.xcodeproj" \
      -scheme CofferAgent \
      -configuration AgentRelease \
      -destination 'generic/platform=macOS' \
      -archivePath "$ARCHIVE" \
      archive \
      CODE_SIGN_STYLE=Manual \
      CODE_SIGN_IDENTITY="$LOCAL_DEVELOPER_ID" \
      DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
      OTHER_CODE_SIGN_FLAGS="--timestamp" \
      ONLY_ACTIVE_ARCH=NO
    APP="$ARCHIVE/Products/Applications/Coffer.app"
    codesign --force --deep --options runtime --timestamp --sign "$LOCAL_DEVELOPER_ID" "$APP"
  else
    # Archive ad-hoc, then export with Cloud Managed Developer ID (Xcode session preferred, API key fallback).
    xcodebuild \
      -project "$ROOT/Coffer.xcodeproj" \
      -scheme CofferAgent \
      -configuration AgentRelease \
      -destination 'generic/platform=macOS' \
      -archivePath "$ARCHIVE" \
      archive \
      CODE_SIGN_STYLE=Manual \
      "CODE_SIGN_IDENTITY=-" \
      DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
      ONLY_ACTIVE_ARCH=NO

    cat > "$WORK/ExportOptions.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key>
  <string>developer-id</string>
  <key>teamID</key>
  <string>$DEVELOPMENT_TEAM</string>
  <key>signingStyle</key>
  <string>automatic</string>
</dict>
</plist>
EOF

    EXPORT_LOG="$WORK/export.log"
    set +e
    xcodebuild \
      -exportArchive \
      -archivePath "$ARCHIVE" \
      -exportPath "$WORK/export" \
      -exportOptionsPlist "$WORK/ExportOptions.plist" \
      -allowProvisioningUpdates \
      >"$EXPORT_LOG" 2>&1
    EXPORT_STATUS=$?
    set -e
    if [[ "$EXPORT_STATUS" -ne 0 ]]; then
      echo "Xcode session export failed; retrying with App Store Connect API key." >&2
      cat "$EXPORT_LOG" >&2 || true
      xcodebuild \
        -exportArchive \
        -archivePath "$ARCHIVE" \
        -exportPath "$WORK/export" \
        -exportOptionsPlist "$WORK/ExportOptions.plist" \
        -allowProvisioningUpdates \
        -authenticationKeyPath "$KEY_FILE" \
        -authenticationKeyID "$APP_STORE_CONNECT_KEY_ID" \
        -authenticationKeyIssuerID "$APP_STORE_CONNECT_ISSUER_ID"
    fi
    APP="$WORK/export/Coffer.app"
  fi

  DETAILS="$(codesign -dv --verbose=4 "$APP" 2>&1)"
  printf '%s\n' "$DETAILS"
  AUTHORITY="$(printf '%s\n' "$DETAILS" | awk -F= '/^Authority=/{print substr($0, index($0, "=") + 1); exit}')"
  case "$AUTHORITY" in
    "Developer ID Application:"*) ;;
    *)
      echo "Export did not use Developer ID. Authority: ${AUTHORITY:-missing}" >&2
      exit 1
      ;;
  esac
  printf '%s\n' "$DETAILS" | grep -q 'runtime' || {
    echo "Hardened runtime is missing." >&2
    exit 1
  }
  ARCHS="$(lipo -archs "$APP/Contents/MacOS/Coffer")"
  echo "Architectures: $ARCHS"
  [[ "$ARCHS" == *arm64* && "$ARCHS" == *x86_64* ]] || {
    echo "Expected a universal binary." >&2
    exit 1
  }

  # Notarize and staple the app before creating the disk image so installed copies carry the ticket.
  ditto -c -k --keepParent "$APP" "$WORK/Coffer.zip"
  xcrun notarytool submit "$WORK/Coffer.zip" \
    --key "$KEY_FILE" \
    --key-id "$APP_STORE_CONNECT_KEY_ID" \
    --issuer "$APP_STORE_CONNECT_ISSUER_ID" \
    --wait
  xcrun stapler staple "$APP"
  xcrun stapler validate "$APP"

  WORK_DMG="$WORK/Coffer.dmg"
  "$ROOT/scripts/make-dmg.sh" "$APP" "$WORK_DMG"
  xcrun notarytool submit "$WORK_DMG" \
    --key "$KEY_FILE" \
    --key-id "$APP_STORE_CONNECT_KEY_ID" \
    --issuer "$APP_STORE_CONNECT_ISSUER_ID" \
    --wait
  xcrun stapler staple "$WORK_DMG"
  xcrun stapler validate "$WORK_DMG"

  ATTACH="$(hdiutil attach -readonly -nobrowse -noautoopen "$WORK_DMG")"
  MOUNT="$(printf '%s\n' "$ATTACH" | awk '/\/Volumes\// {print substr($0, index($0, "/Volumes/")); exit}')"
  xcrun stapler validate "$MOUNT/Coffer.app"
  hdiutil detach "$MOUNT" >/dev/null

  mkdir -p "$DIST"
  cp "$WORK_DMG" "$DMG"
  (cd "$DIST" && shasum -a 256 Coffer.dmg > Coffer.dmg.sha256)
  rm -f "$KEY_FILE"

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
  cat "$DMG.sha256"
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
        --target "$(git rev-parse HEAD)" \
        --title "Coffer $VERSION" \
        --notes "Notarized universal disk image. Primary download: R2 \`Coffer.dmg\`."
    fi
    echo "Published GitHub Release $TAG"
  fi
fi

#!/usr/bin/env bash
# Archive the agent desk, export it with the cloud-managed Developer ID, notarize, and
# write dist/Coffer.dmg and dist/Coffer.dmg.sha256. The site links the public R2 copy,
# so nothing goes into site/. GitHub Actions supplies the App Store Connect API key.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

export PATH="/opt/homebrew/bin:/usr/local/bin:${PATH:-/usr/bin:/bin}"
if [ -f .env ]; then
  set -a
  # shellcheck disable=SC1091
  . ./.env
  set +a
fi

APP_STORE_CONNECT_KEY_ID="${APP_STORE_CONNECT_KEY_ID:-${ASC_KEY_ID:-}}"
APP_STORE_CONNECT_ISSUER_ID="${APP_STORE_CONNECT_ISSUER_ID:-${ASC_ISSUER_ID:-}}"
if [ -z "${APP_STORE_CONNECT_API_KEY:-}" ] && [ -n "${ASC_KEY_PATH:-}" ] && [ -f "${ASC_KEY_PATH}" ]; then
  APP_STORE_CONNECT_API_KEY="$(cat "${ASC_KEY_PATH}")"
fi

: "${APP_STORE_CONNECT_KEY_ID:?Set APP_STORE_CONNECT_KEY_ID}"
: "${APP_STORE_CONNECT_ISSUER_ID:?Set APP_STORE_CONNECT_ISSUER_ID}"
: "${APP_STORE_CONNECT_API_KEY:?Set APP_STORE_CONNECT_API_KEY}"
# Default matches project.yml / WONCHUNII LTD. Override with DEVELOPMENT_TEAM for forks.
DEVELOPMENT_TEAM="${DEVELOPMENT_TEAM:-GQQ72H5W85}"
export DEVELOPMENT_TEAM

work="${RUNNER_TEMP:-$(mktemp -d)}"
mkdir -p "$work"
key_file="$work/AuthKey.p8"
umask 077
if [[ "$APP_STORE_CONNECT_API_KEY" == -----BEGIN* ]]; then
  printf '%s\n' "$APP_STORE_CONNECT_API_KEY" > "$key_file"
else
  printf '%s' "$APP_STORE_CONNECT_API_KEY" | base64 --decode > "$key_file"
fi
chmod 600 "$key_file"

"$root/scripts/generate-xcodeproj.sh"

# Archive ad-hoc, then export with automatic Developer ID. Prefer a logged-in Xcode
# Apple ID that has Cloud Managed Developer ID (API-key auth alone cannot mint it).
# Fall back to the App Store Connect key only when no local session can export.
xcodebuild \
  -project Coffer.xcodeproj \
  -scheme CofferAgent \
  -configuration AgentRelease \
  -destination 'generic/platform=macOS' \
  -archivePath "$work/Coffer.xcarchive" \
  archive \
  CODE_SIGN_STYLE=Manual \
  "CODE_SIGN_IDENTITY=-" \
  DEVELOPMENT_TEAM="$DEVELOPMENT_TEAM" \
  ONLY_ACTIVE_ARCH=NO

cat > "$work/ExportOptions.plist" << EOF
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

export_log="$work/export.log"
set +e
xcodebuild \
  -exportArchive \
  -archivePath "$work/Coffer.xcarchive" \
  -exportPath "$work/export" \
  -exportOptionsPlist "$work/ExportOptions.plist" \
  -allowProvisioningUpdates \
  >"$export_log" 2>&1
export_status=$?
set -e
if [[ "$export_status" -ne 0 ]]; then
  echo "Xcode session export failed; retrying with App Store Connect API key." >&2
  cat "$export_log" >&2 || true
  xcodebuild \
    -exportArchive \
    -archivePath "$work/Coffer.xcarchive" \
    -exportPath "$work/export" \
    -exportOptionsPlist "$work/ExportOptions.plist" \
    -allowProvisioningUpdates \
    -authenticationKeyPath "$key_file" \
    -authenticationKeyID "$APP_STORE_CONNECT_KEY_ID" \
    -authenticationKeyIssuerID "$APP_STORE_CONNECT_ISSUER_ID"
fi

app="$work/export/Coffer.app"
details="$(codesign -dv --verbose=4 "$app" 2>&1)"
printf '%s\n' "$details"
authority="$(printf '%s\n' "$details" | awk -F= '/^Authority=/{print substr($0, index($0, "=") + 1); exit}')"
case "$authority" in
  "Developer ID Application:"*) ;;
  *)
    echo "Export did not use Developer ID. Authority: ${authority:-missing}" >&2
    exit 1
    ;;
esac
printf '%s\n' "$details" | grep -q 'runtime' || {
  echo "Hardened runtime is missing." >&2
  exit 1
}
archs="$(lipo -archs "$app/Contents/MacOS/Coffer")"
echo "Architectures: $archs"
[[ "$archs" == *arm64* && "$archs" == *x86_64* ]] || {
  echo "Expected a universal binary." >&2
  exit 1
}

# Notarize the app before the disk image is built, then staple it. The ticket is
# files inside the bundle, so the copy on the image keeps it. A ticket only on
# the image leaves the installed app without one.
ditto -c -k --keepParent "$app" "$work/Coffer.zip"
xcrun notarytool submit "$work/Coffer.zip" \
  --key "$key_file" \
  --key-id "$APP_STORE_CONNECT_KEY_ID" \
  --issuer "$APP_STORE_CONNECT_ISSUER_ID" \
  --wait
xcrun stapler staple "$app"
xcrun stapler validate "$app"

dmg="$work/Coffer.dmg"
"$root/scripts/make-dmg.sh" "$app" "$dmg"
xcrun notarytool submit "$dmg" \
  --key "$key_file" \
  --key-id "$APP_STORE_CONNECT_KEY_ID" \
  --issuer "$APP_STORE_CONNECT_ISSUER_ID" \
  --wait
xcrun stapler staple "$dmg"
xcrun stapler validate "$dmg"

attach="$(hdiutil attach -readonly -nobrowse -noautoopen "$dmg")"
mount="$(printf '%s\n' "$attach" | awk '/\/Volumes\// {print substr($0, index($0, "/Volumes/")); exit}')"
xcrun stapler validate "$mount/Coffer.app"
hdiutil detach "$mount" >/dev/null

mkdir -p dist
cp "$dmg" dist/Coffer.dmg
(cd dist && shasum -a 256 Coffer.dmg > Coffer.dmg.sha256)
rm -f "$key_file"
echo "Wrote dist/Coffer.dmg"
cat dist/Coffer.dmg.sha256

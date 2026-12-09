#!/bin/bash
# Build the agent-desk Coffer.app (configuration AgentRelease), sign it, and write dist/Coffer.dmg.
# Uses Developer ID Application when that certificate is in the keychain, then notarizes
# if NOTARY_KEYCHAIN_PROFILE is set (xcrun notarytool store-credentials).
# Falls back to the stable Apple Development identity so local installs keep Accessibility.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="${COFFER_DERIVED_DATA:-$ROOT/build/ReleaseDerived}"
APP="$DERIVED/Build/Products/AgentRelease/Coffer.app"
DIST="$ROOT/dist"
DMG="$DIST/Coffer.dmg"

cd "$ROOT"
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

# Prefer Developer ID Application on this team so other Macs can run the disk image.
# Forks: export DEVELOPMENT_TEAM before running this script.
TEAM_ID="${DEVELOPMENT_TEAM:?set DEVELOPMENT_TEAM to your Apple team id}"
pick_identity() {
  python3 - "$1" "$TEAM_ID" << 'PY'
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

DEVELOPER_ID="$(pick_identity "Developer ID Application")"
DEVELOPMENT_ID="$(pick_identity "Apple Development")"
DISTRIBUTABLE=0
if [[ -n "$DEVELOPER_ID" ]]; then
  IDENTITY="$DEVELOPER_ID"
  DISTRIBUTABLE=1
elif [[ -n "$DEVELOPMENT_ID" ]]; then
  IDENTITY="$DEVELOPMENT_ID"
  echo "No Developer ID Application certificate for team $TEAM_ID."
  echo "Signing with Apple Development $IDENTITY"
  echo "Gatekeeper will block this disk image on other Macs until a Developer ID Application certificate for WONCHUNII LTD is installed."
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

NOTARY_DIR=""
cleanup_notary() {
  if [[ -n "$NOTARY_DIR" ]]; then
    rm -rf "$NOTARY_DIR"
  fi
}
trap cleanup_notary EXIT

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
cat > "$DIST/coffer.rb" <<EOF
cask "coffer" do
  version "0.1.3"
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

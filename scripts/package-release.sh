#!/bin/bash
# Build a Release Coffer.app, sign it, and write dist/Coffer.dmg.
# Uses Developer ID Application when that certificate is in the keychain, then notarizes
# if NOTARY_KEYCHAIN_PROFILE is set (xcrun notarytool store-credentials).
# Falls back to the stable Apple Development identity so local installs keep Accessibility.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DERIVED="${COFFER_DERIVED_DATA:-$ROOT/build/ReleaseDerived}"
APP="$DERIVED/Build/Products/Release/Coffer.app"
DIST="$ROOT/dist"
DMG="$DIST/Coffer.dmg"

cd "$ROOT"
xcodegen generate
xcodebuild \
  -scheme Coffer \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath "$DERIVED" \
  build

if [[ ! -d "$APP" ]]; then
  echo "Release app was not produced at $APP" >&2
  exit 1
fi

identity_named() {
  security find-identity -v -p codesigning | sed -n "s/.*\"\\($1:[^\"]*\\)\".*/\\1/p" | head -1
}

DEVELOPER_ID="$(identity_named "Developer ID Application")"
DEVELOPMENT_ID="$(identity_named "Apple Development")"
DISTRIBUTABLE=0
if [[ -n "$DEVELOPER_ID" ]]; then
  IDENTITY="$DEVELOPER_ID"
  DISTRIBUTABLE=1
elif [[ -n "$DEVELOPMENT_ID" ]]; then
  IDENTITY="$DEVELOPMENT_ID"
  echo "No Developer ID Application certificate in the keychain."
  echo "Signing with: $IDENTITY"
  echo "Gatekeeper will block this disk image on any Mac that is not signed into this developer team."
else
  echo "No Apple code signing identity found." >&2
  exit 1
fi

codesign --force --deep --options runtime --timestamp --sign "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"
echo "Designated requirement:"
codesign -d -r- "$APP"

mkdir -p "$DIST"
rm -f "$DMG"
hdiutil create -volname Coffer -srcfolder "$APP" -ov -format UDZO "$DMG"

if [[ "$DISTRIBUTABLE" == 1 && -n "${NOTARY_KEYCHAIN_PROFILE:-}" ]]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_KEYCHAIN_PROFILE" --wait
  xcrun stapler staple "$DMG"
  echo "Notarized and stapled $DMG"
elif [[ "$DISTRIBUTABLE" == 1 ]]; then
  echo "Developer ID signed, not notarized. Set NOTARY_KEYCHAIN_PROFILE to staple a ticket."
fi

SHA="$(shasum -a 256 "$DMG" | awk '{print $1}')"
cat > "$DIST/coffer.rb" <<EOF
cask "coffer" do
  version "0.1.0"
  sha256 "$SHA"
  url "file://$DMG"
  name "Coffer"
  desc "Canvas-first macOS workspace manager"
  homepage "https://github.com/machugram/coffer"
  depends_on macos: ">= :sonoma"
  app "Coffer.app"
end
EOF

echo "Wrote $DMG"
echo "sha256 $SHA"
echo "Local cask: $DIST/coffer.rb"

#!/usr/bin/env bash
# Build a Coffer disk image that contains the app and an Applications alias.
# Usage: scripts/make-dmg.sh /path/to/Coffer.app /path/to/Coffer.dmg
set -euo pipefail

app="${1:?Pass the path to Coffer.app}"
dmg="${2:?Pass the path of the disk image to write}"

if [[ ! -d "$app" ]]; then
  echo "App not found: $app" >&2
  exit 1
fi

work="$(mktemp -d)"
mount=""
cleanup() {
  if [[ -n "$mount" ]]; then
    hdiutil detach "$mount" >/dev/null 2>&1 || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT

size_mb="$(du -sm "$app" | awk '{print $1}')"
size_mb="$((size_mb + 32))"
rw="$work/Coffer-rw.dmg"
hdiutil create -size "${size_mb}m" -fs HFS+ -volname Coffer -ov "$rw" >/dev/null

attach="$(hdiutil attach -readwrite -noverify -noautoopen "$rw")"
mount="$(printf '%s\n' "$attach" | awk '/\/Volumes\// {print substr($0, index($0, "/Volumes/")); exit}')"
if [[ -z "$mount" || ! -d "$mount" ]]; then
  echo "Could not attach the disk image." >&2
  exit 1
fi

ditto "$app" "$mount/Coffer.app"
ln -s /Applications "$mount/Applications"

# Window content is 820×500 points. The picture holds the title, the arrow, and the
# well behind Coffer.app. Finder draws the real app icon and the Applications alias on top.
background_dir="$mount/.background"
mkdir -p "$background_dir"
swift - "$background_dir/background.png" <<'SWIFT'
import AppKit
import Foundation

let destination = URL(fileURLWithPath: CommandLine.arguments[1])
let points = NSSize(width: 820, height: 500)
let scale: CGFloat = 2
let pixels = NSSize(width: points.width * scale, height: points.height * scale)
let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(pixels.width),
    pixelsHigh: Int(pixels.height),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
)!
rep.size = points
NSGraphicsContext.saveGraphicsState()
let context = NSGraphicsContext(bitmapImageRep: rep)!
context.imageInterpolation = .high
NSGraphicsContext.current = context

NSColor(srgbRed: 0.945, green: 0.937, blue: 0.925, alpha: 1).setFill()
NSBezierPath(rect: NSRect(origin: .zero, size: points)).fill()

let ink = NSColor(srgbRed: 0.173, green: 0.157, blue: 0.145, alpha: 1)
let muted = NSColor(srgbRed: 0.459, green: 0.435, blue: 0.424, alpha: 1)
let titleFont = NSFont(name: "NewYork-Medium", size: 40)
    ?? NSFont(name: "Georgia", size: 40)
    ?? NSFont.systemFont(ofSize: 40, weight: .medium)
let title = "Install Coffer" as NSString
let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: titleFont,
    .foregroundColor: ink,
]
let titleSize = title.size(withAttributes: titleAttrs)
title.draw(
    at: NSPoint(x: (points.width - titleSize.width) / 2, y: points.height - 86),
    withAttributes: titleAttrs
)

let subtitleFont = NSFont.systemFont(ofSize: 18, weight: .regular)
let subtitle = "Drag to Applications" as NSString
let subtitleAttrs: [NSAttributedString.Key: Any] = [
    .font: subtitleFont,
    .foregroundColor: muted,
]
let subtitleSize = subtitle.size(withAttributes: subtitleAttrs)
subtitle.draw(
    at: NSPoint(x: (points.width - subtitleSize.width) / 2, y: points.height - 122),
    withAttributes: subtitleAttrs
)

// Wells sit on the icon centers used by Finder below: (230, 300) and (590, 300), origin top-left.
let well = NSRect(x: 230 - 86, y: 500 - 300 - 86, width: 172, height: 172)
NSColor(srgbRed: 0.910, green: 0.898, blue: 0.882, alpha: 1).setFill()
NSBezierPath(roundedRect: well, xRadius: 28, yRadius: 28).fill()

let arrowY = 500 - 300
let arrowStart = NSPoint(x: 360, y: arrowY)
let arrowEnd = NSPoint(x: 455, y: arrowY)
let arrow = NSBezierPath()
arrow.move(to: arrowStart)
arrow.line(to: arrowEnd)
arrow.lineWidth = 1.5
arrow.lineCapStyle = .round
muted.setStroke()
arrow.stroke()
let head = NSBezierPath()
head.move(to: NSPoint(x: arrowEnd.x - 9, y: arrowEnd.y + 5))
head.line(to: arrowEnd)
head.line(to: NSPoint(x: arrowEnd.x - 9, y: arrowEnd.y - 5))
head.lineWidth = 1.5
head.lineCapStyle = .round
head.lineJoinStyle = .round
head.stroke()

NSGraphicsContext.restoreGraphicsState()
guard let data = rep.representation(using: .png, properties: [:]) else {
    fputs("Could not encode the disk image background.\n", stderr)
    exit(1)
}
try data.write(to: destination)
SWIFT

volname="$(basename "$mount")"
background_path="$background_dir/background.png"
finder_pid=""
osascript - "$volname" "$background_path" <<'EOF' &
on run argv
  set vol to item 1 of argv
  set backgroundPath to item 2 of argv
  tell application "Finder"
    tell disk vol
      open
      set current view of container window to icon view
      set toolbar visible of container window to false
      set statusbar visible of container window to false
      -- 820×500 content, plus the title bar.
      set the bounds of container window to {160, 80, 980, 612}
      set viewOptions to the icon view options of container window
      set arrangement of viewOptions to not arranged
      set icon size of viewOptions to 128
      set background picture of viewOptions to POSIX file backgroundPath
      -- Positions are the icon centers, matching the wells in the background.
      set position of item "Coffer.app" of container window to {230, 300}
      set position of item "Applications" of container window to {590, 300}
      update without registering applications
      delay 2
      close
    end tell
  end tell
end run
EOF
finder_pid="$!"
finder_ok=0
for _ in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do
  if ! kill -0 "$finder_pid" 2>/dev/null; then
    if wait "$finder_pid"; then
      finder_ok=1
    fi
    break
  fi
  sleep 1
done
if [[ "$finder_ok" == 1 ]]; then
  echo "Finder layout set."
else
  kill "$finder_pid" 2>/dev/null || true
  wait "$finder_pid" 2>/dev/null || true
  echo "Finder did not save the install window." >&2
  exit 1
fi

chflags hidden "$background_dir" || true

# Apple Silicon refuses bless --openfolder. The window layout is already in .DS_Store,
# and opening the disk image shows that window.
bless --folder "$mount" --openfolder "$mount" >/dev/null 2>&1 || true

sync
hdiutil detach "$mount" >/dev/null
mount=""

mkdir -p "$(dirname "$dmg")"
rm -f "$dmg"
hdiutil convert "$rw" -format UDZO -imagekey zlib-level=9 -ov -o "$dmg" >/dev/null
echo "Wrote $dmg"

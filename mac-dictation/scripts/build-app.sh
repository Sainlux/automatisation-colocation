#!/usr/bin/env bash
# Builds Murmur.app into ./build and optionally installs it to /Applications.
#   ./scripts/build-app.sh            -> build/Murmur.app
#   ./scripts/build-app.sh --install  -> also copies it to /Applications
set -euo pipefail
cd "$(dirname "$0")/.."

echo "==> Compiling (release)…"
swift build -c release
BIN_DIR="$(swift build -c release --show-bin-path)"

APP="build/Murmur.app"
echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Murmur" "$APP/Contents/MacOS/Murmur"
cp Resources/Info.plist "$APP/Contents/Info.plist"

ICONSET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$ICONSET"
for size in 16 32 128 256 512; do
  sips -z $size $size Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) Resources/AppIcon.png --out "$ICONSET/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# Copy any SwiftPM resource bundles produced by dependencies.
find "$BIN_DIR" -maxdepth 1 -name '*.bundle' -exec cp -R {} "$APP/Contents/Resources/" \;

echo "==> Ad-hoc signing"
codesign --force --deep --sign - "$APP"

if [[ "${1:-}" == "--install" ]]; then
  echo "==> Installing to /Applications"
  rm -rf /Applications/Murmur.app
  cp -R "$APP" /Applications/
  echo "Done. Launch with: open /Applications/Murmur.app"
else
  echo "Done. Launch with: open $APP"
fi

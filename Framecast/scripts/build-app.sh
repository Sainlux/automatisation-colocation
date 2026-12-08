#!/usr/bin/env bash
# Builds Framecast.app from the Swift package.
# Usage: ./scripts/build-app.sh [debug|release]   (default: release)
set -euo pipefail

CONFIG="${1:-release}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

swift build -c "$CONFIG"
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Framecast"

APP="$ROOT/build/Framecast.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Framecast"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"

# Ad-hoc signature. Camera/mic/screen permissions are tied to the signature,
# so macOS may ask again after a rebuild. Sign with your Developer ID
# (CODESIGN_IDENTITY="Developer ID Application: ...") to keep them.
IDENTITY="${CODESIGN_IDENTITY:--}"
codesign --force --deep --options runtime \
  --entitlements "$ROOT/Resources/Framecast.entitlements" \
  --sign "$IDENTITY" "$APP"

echo "Built $APP"
echo "Run it with: open \"$APP\""

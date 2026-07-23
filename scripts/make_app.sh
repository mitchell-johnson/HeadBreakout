#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

CONFIG="${1:-release}"
swift build -c "$CONFIG"

BIN=".build/$CONFIG/HeadBreakout"
APP="dist/HeadBreakout.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/HeadBreakout"
cp packaging/Info.plist "$APP/Contents/Info.plist"
printf 'APPL????' > "$APP/Contents/PkgInfo"

# Ad-hoc by default; set SIGN_ID="Developer ID Application: …" for a stable TCC identity.
codesign --force --sign "${SIGN_ID:--}" "$APP"

echo "Assembled $APP"
echo "Launch with: open $APP"

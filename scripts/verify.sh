#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
echo "==> 1/8 swift build (debug, Swift 6 strict concurrency)"
swift build
echo "==> 2/8 swift test (core logic, headless)"
swift test
echo "==> 3/8 assemble app bundle (release)"
scripts/make_app.sh
APP="dist/HeadBreakout.app"
echo "==> 4/8 executable present and executable"
test -x "$APP/Contents/MacOS/HeadBreakout"
echo "==> 5/8 Info.plist lints"
plutil -lint "$APP/Contents/Info.plist"
echo "==> 6/8 NSCameraUsageDescription present and non-empty"
KEY="$(/usr/libexec/PlistBuddy -c 'Print :NSCameraUsageDescription' "$APP/Contents/Info.plist")"
test -n "$KEY"
echo "==> 7/8 code signature verifies"
codesign --verify --deep --strict "$APP"
echo "==> 8/8 bundled binary headless self-test (no GUI, no camera, no TCC)"
"$APP/Contents/MacOS/HeadBreakout" --self-test
echo "ALL CHECKS PASSED"

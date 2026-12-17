#!/bin/zsh
# Builds a signed Release Orbit.app at build/Build/Products/Release/Orbit.app.
set -euo pipefail
cd "$(dirname "$0")/.."

python3 scripts/ascii-check.py
xcodegen generate --quiet
nice -n 10 xcodebuild -project Orbit.xcodeproj -scheme Orbit -configuration Release \
  -derivedDataPath build -destination 'generic/platform=macOS' -jobs 8 build -quiet 2>&1 \
  | grep -v "failed with exit code 0 but produced no further output" || true

APP=build/Build/Products/Release/Orbit.app
[[ -d "$APP" ]] || { echo "Build failed: no $APP" >&2; exit 1; }

# The app icon is an Icon Composer icon (light and dark). The project generator doesn't know
# .icon files yet, so compile it here together with the asset catalog.
xcrun actool Orbit/Resources/Orbit.icon Orbit/Resources/Assets.xcassets --compile "$APP/Contents/Resources" \
  --app-icon Orbit --platform macosx --minimum-deployment-target 26.0 --target-device mac \
  --output-partial-info-plist build/icon-partial.plist --errors >/dev/null
/usr/libexec/PlistBuddy -c "Set :CFBundleIconFile Orbit" -c "Set :CFBundleIconName Orbit" "$APP/Contents/Info.plist" 2>/dev/null \
  || /usr/libexec/PlistBuddy -c "Add :CFBundleIconName string Orbit" -c "Set :CFBundleIconFile Orbit" "$APP/Contents/Info.plist"
rm -f "$APP/Contents/Resources/AppIcon.icns"

# Same signature every build, so macOS keeps the Accessibility permission (for the F4 key).
IDENTITY=$(scripts/signing-identity.sh)
KEYCHAIN="$HOME/Library/Application Support/orbit-signing/signing.keychain-db"
codesign --force --options runtime --keychain "$KEYCHAIN" \
  --entitlements Orbit/Resources/Orbit.entitlements -s "$IDENTITY" "$APP"
codesign --verify --strict "$APP"
echo "$APP"

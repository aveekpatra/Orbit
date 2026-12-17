#!/bin/zsh
# Builds a Release copy and writes dist/Orbit-<version>-macos.zip and SHA256SUMS.
# With --publish, also creates the GitHub release v<version> with those files.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=$(scripts/build.sh | tail -1)
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
mkdir -p dist
rm -f dist/Orbit-*.zip(N) dist/SHA256SUMS
ZIP="dist/Orbit-$VERSION-macos.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$ZIP"
(cd dist && shasum -a 256 "$(basename "$ZIP")" > SHA256SUMS)
# Leave no second copy for Launch Services to find.
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
$LSR -u "$PWD/$APP" 2>/dev/null || true
rm -rf "$APP"
echo "Built $ZIP"

if [[ "${1:-}" == "--publish" ]]; then
  gh release create "v$VERSION" "$ZIP" dist/SHA256SUMS --title "Orbit $VERSION" --notes-file - <<NOTES
A Launchpad replacement for macOS 26 and later.

Install: unzip, move Orbit.app to Applications, open it. The app is signed with a local
identity, not notarized; on another Mac, right-click it and choose Open the first time.
NOTES
fi

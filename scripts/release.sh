#!/bin/zsh
# Builds a Release copy and writes the release files to dist/:
#   Orbit-macos.zip     the app (universal: Apple silicon and Intel)
#   SHA256SUMS          checked by install.sh
#   update-macos.json   signed manifest, checked by Orbit's updater
# With --publish, also creates the GitHub release v<version> with those files. Notes come from
# docs/releases/<version>.md when it exists.
set -euo pipefail
cd "$(dirname "$0")/.."

KEY="$HOME/.config/orbit/update-key"
[[ -f "$KEY" ]] || { echo "No update signing key at $KEY. Make one with: swift scripts/update-key.swift keygen" >&2; exit 1; }

APP=$(scripts/build.sh | tail -1)
VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
ASSET=Orbit-macos.zip
mkdir -p dist
rm -f dist/*.zip(N) dist/SHA256SUMS dist/update-macos.json
ditto -c -k --sequesterRsrc --keepParent "$APP" "dist/$ASSET"
SIZE=$(stat -f %z "dist/$ASSET")
SHA=$(shasum -a 256 "dist/$ASSET" | cut -d' ' -f1)
echo "$SHA  $ASSET" > dist/SHA256SUMS
SIG=$(swift scripts/update-key.swift sign "$VERSION" "$ASSET" "$SIZE" "$SHA")
cat > dist/update-macos.json <<JSON
{
  "version": "$VERSION",
  "asset": "$ASSET",
  "size": $SIZE,
  "sha256": "$SHA",
  "signature": "$SIG"
}
JSON

# Leave no second copy for Launch Services to find.
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
$LSR -u "$PWD/$APP" 2>/dev/null || true
rm -rf "$APP"
echo "Built Orbit $VERSION: dist/$ASSET ($SIZE bytes)"

if [[ "${1:-}" == "--publish" ]]; then
  NOTES="docs/releases/$VERSION.md"
  if [[ -f "$NOTES" ]]; then
    gh release create "v$VERSION" "dist/$ASSET" dist/SHA256SUMS dist/update-macos.json --title "Orbit $VERSION" --notes-file "$NOTES"
  else
    gh release create "v$VERSION" "dist/$ASSET" dist/SHA256SUMS dist/update-macos.json --title "Orbit $VERSION" --generate-notes
  fi
fi

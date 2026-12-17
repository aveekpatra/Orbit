#!/bin/zsh
# Build a Release copy and install it to /Applications/Orbit.app.
# Quits a running copy first and reopens the new one.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=$(scripts/build.sh | tail -1)
DEST=/Applications/Orbit.app

osascript -e 'tell application id "com.aveekpatra.orbit" to quit' 2>/dev/null || true
sleep 0.5
pkill -x Orbit 2>/dev/null || true
rm -rf "$DEST"
ditto "$APP" "$DEST"
LSR=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
touch build/.metadata_never_index
$LSR -u "$PWD/$APP" 2>/dev/null || true
rm -rf "$APP"
# Never leave another copy where Launch Services can find it.
for stray in build/Build/Products/*/Orbit.app(N); do
  [[ -e "$stray" ]] || continue
  $LSR -u "$PWD/$stray" 2>/dev/null || true
  rm -rf "$stray"
done
$LSR -f "$DEST"
if [[ "${ORBIT_TEST:-0}" == 1 ]]; then open "$DEST" --args --test-hooks; elif [[ "${ORBIT_QUIET:-0}" == 1 ]]; then open "$DEST" --args --quiet; else open "$DEST"; fi
echo "Installed $DEST"

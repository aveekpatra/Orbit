#!/bin/sh
# Installs Orbit, a Launchpad for macOS 26 and later.
#
#   curl -fsSL https://raw.githubusercontent.com/aveekpatra/Orbit/main/install.sh | sh
#
# Optional settings:
#   ORBIT_VERSION=v1.1.0   install this release instead of the latest
#   ORBIT_ZIP=<file>       install from a zip on disk, without downloading
#   ORBIT_NO_OPEN=1        do not open Orbit at the end
#
# Running it again updates Orbit. Your layout and settings stay as they are.

set -eu

REPO="aveekpatra/Orbit"
ASSET="Orbit-macos.zip"
SUMS="SHA256SUMS"

log() {
	printf '%s\n' "$*" >&2
}

die() {
	log "orbit install: $*"
	exit 1
}

[ "$(uname -s)" = "Darwin" ] || die "Orbit runs on macOS only."
major=$(sw_vers -productVersion | cut -d. -f1)
[ "$major" -ge 26 ] || die "Orbit needs macOS 26 or later; this Mac has $(sw_vers -productVersion)."

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT HUP INT TERM

if [ -n "${ORBIT_VERSION:-}" ]; then
	base="https://github.com/$REPO/releases/download/$ORBIT_VERSION"
else
	base="https://github.com/$REPO/releases/latest/download"
fi

if [ -n "${ORBIT_ZIP:-}" ]; then
	[ -f "$ORBIT_ZIP" ] || die "no zip at $ORBIT_ZIP"
	cp "$ORBIT_ZIP" "$TMP/$ASSET"
	if [ -f "$(dirname "$ORBIT_ZIP")/$SUMS" ]; then
		cp "$(dirname "$ORBIT_ZIP")/$SUMS" "$TMP/$SUMS"
	fi
else
	log "Downloading Orbit..."
	curl -fL --retry 3 --progress-bar "$base/$ASSET" -o "$TMP/$ASSET" || die "could not download $ASSET."
	curl -fsSL --retry 3 "$base/$SUMS" -o "$TMP/$SUMS" || die "could not download $SUMS."
fi

if [ -f "$TMP/$SUMS" ]; then
	expected=$(grep " $ASSET\$" "$TMP/$SUMS" | cut -d' ' -f1)
	actual=$(shasum -a 256 "$TMP/$ASSET" | cut -d' ' -f1)
	[ -n "$expected" ] && [ "$expected" = "$actual" ] ||
		die "the zip's SHA-256 does not match $SUMS. Not installing it."
	log "SHA-256 checked: $actual"
fi

ditto -x -k "$TMP/$ASSET" "$TMP/package"
[ -d "$TMP/package/Orbit.app" ] || die "the zip has no Orbit.app."

# A running Orbit is closed so its files can be replaced.
if pgrep -x Orbit >/dev/null 2>&1; then
	osascript -e 'quit app "Orbit"' >/dev/null 2>&1 || true
	sleep 1
	pkill -x Orbit 2>/dev/null || true
fi

dest="/Applications"
if [ -d "$HOME/Applications/Orbit.app" ] && [ ! -d "/Applications/Orbit.app" ]; then
	dest="$HOME/Applications"
elif [ ! -w "$dest" ]; then
	dest="$HOME/Applications"
fi
mkdir -p "$dest"
rm -rf "$dest/Orbit.app"
ditto "$TMP/package/Orbit.app" "$dest/Orbit.app"
xattr -dr com.apple.quarantine "$dest/Orbit.app" 2>/dev/null || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$dest/Orbit.app" 2>/dev/null || true

version=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$dest/Orbit.app/Contents/Info.plist" 2>/dev/null || echo "")
log ""
log "Orbit $version is installed in $dest."
log "Open it with Control-Option-Space, a four-finger pinch, or the Orbit icon in the Dock."
log "Orbit updates itself from now on."

if [ -z "${ORBIT_NO_OPEN:-}" ]; then
	open "$dest/Orbit.app"
fi

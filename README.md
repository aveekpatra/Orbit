# Orbit

A Launchpad replacement for macOS 26 and later: a full-screen grid of every app, with folders,
search, drag to arrange, trackpad pinch, hot corners and the F4 key. It also stands in for the
Apps view that macOS put inside Spotlight.

## Build and install

```bash
./scripts/install.sh
```

The script builds a Release copy, signs it with a local identity (so macOS keeps its
Accessibility permission between builds), installs it to `/Applications/Orbit.app` and opens it.
Needs Xcode 26+ and `xcodegen`.

`./scripts/release.sh` writes `dist/Orbit-<version>-macos.zip` and `SHA256SUMS`;
`./scripts/release.sh --publish` also creates the GitHub release.

## Opening Orbit

- Click the Dock icon, or press the shortcut (default Control-Option-Space).
- Pinch with four fingers (or three or five; set in Settings > General).
- The F4 / Launchpad key, when turned on (needs Accessibility access).
- A hot corner, optionally only while holding a modifier key.
- Anything that would open macOS's own Apps view: Apps.app, Command-1 in Spotlight. Orbit
  closes that view and opens instead (needs Accessibility access).

Keep "Apps" off in System Settings > Trackpad > More Gestures, so the system pinch does not
open Spotlight's Apps view alongside Orbit.

## Using it

- Close with Escape, the shortcut, the F4 key or by opening an app. Clicks inside never close it.
- Type to search; Return opens the first result. Arrow keys move the selection; Command-Left and
  Command-Right change pages.
- Drag an app to move it; hold it over another app to make a folder. Drag past the edge to change
  pages, or out of an open folder to take it out.
- Command-click or Command-drag to select several apps, then drag them together or right-click.
- Hold Option (or long-press) to delete apps; they go to the Trash, with their settings and caches
  if you choose.
- The three-dot button in the search field holds Arrange By, View, Edit Apps and Settings.

## Layout

`~/Library/Application Support/Orbit/layout.json` holds pages, folders, hidden apps and custom
names. Settings > Apps can export and import it.

## Project

- `Orbit/Launcher`: the window, SwiftUI drawing (`LauncherView`), all interaction
  (`LauncherModel`), paging physics (`Paging`), geometry and context menus.
- `Orbit/Model`: app discovery, the saved layout, icons, search, preferences.
- `Orbit/Triggers`: hot key, F4 key, hot corners, trackpad pinch, Spotlight Apps takeover.
- `Orbit/Settings`: the settings window.
- `scripts/`: build (also compiles the Icon Composer app icon), install, release, signing identity, icon glyph, ASCII check.

The window follows LaunchNext's approach: a borderless window above the menu bar, the app
activates when it opens, and a plain AppKit view on top of the SwiftUI drawing takes mouse and
scroll input.

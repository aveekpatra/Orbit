<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Orbit app icon: a white rounded square with a black Command key symbol.">
</p>

<h1 align="center">Orbit</h1>

<p align="center">
  <b>Launchpad, back on macOS 26 and later.</b><br>
  A native, full-screen grid of your apps with pages, folders and search.<br>
  Free and open source.<br><br>
  <a href="https://aveekpatra.github.io/Orbit/"><b>aveekpatra.github.io/Orbit</b></a>
</p>

<p align="center">
  <img src="docs/images/hero.jpg" alt="Orbit open over the desktop: a full-screen grid of apps with a search field at the top and page dots at the bottom.">
</p>

macOS 26 removed Launchpad. Its replacement is the Apps view inside Spotlight: a list you search, not a place you arrange. Orbit brings the grid back. Your apps sit where you put them, in pages and folders, and Orbit opens from everywhere Launchpad used to: the F4 key, a pinch on the trackpad, the Dock, and the Apps view in Spotlight itself.

## Install

You need macOS 26 or later, on Apple silicon or Intel. Open Terminal and paste this:

```bash
curl -fsSL https://raw.githubusercontent.com/aveekpatra/Orbit/main/install.sh | sh
```

The script downloads the latest release, checks it against the release's SHA-256, puts Orbit.app in your Applications folder and opens it. It takes a few seconds. Running it again updates Orbit in place; your layout and settings stay as they are.

Then press **Control-Option-Space**, pinch with four fingers, or click Orbit in the Dock.

<p align="center">
  <img src="docs/images/demo.gif" alt="Orbit in motion: turning a page with a swipe, opening and closing the Utilities folder, and searching for pho." width="900">
</p>

## Why Orbit

There are other Launchpad replacements. Orbit is the one built to feel like part of macOS, down to the details you notice in the first ten seconds.

- **Native through and through.** Swift, AppKit and SwiftUI. No Electron, no web view. The whole app is a 2.6 MB universal download, and it opens instantly because the grid is built before you ask for it.
- **Motion that follows your fingers.** Pages track the trackpad one to one, rubber-band at the ends and settle with a spring at your display's full refresh rate, up to 120 Hz. Every animation can be interrupted: grab a page while it is still moving and it stops under your fingers.
- **Drag and drop that does not fight you.** Icons make room only after your pointer passes their center, so they never run away from you. Hold an app over another one to make a folder. Drag past the edge of the screen to change pages, or out of a folder to take an app out.
- **It actually replaces the system.** Spotlight's Apps view, the Apps icon in the Dock, the F4 key and the pinch all open Orbit instead. You do not end up with two launchers.
- **Liquid Glass.** The search field and folders use the system's glass. The background is your blurred wallpaper or glass over your desktop, at the strength you choose.
- **Clicks never close it.** Only Escape, the shortcut, the F4 key or opening an app does. You can drag, rename and rearrange without Orbit vanishing under you.
- **Private.** No account, no analytics, no telemetry. The only network request Orbit makes is to GitHub, to check for updates, and you can turn that off.

## A closer look

### Folders

Hold one app over another to make a folder. Folders open in place over a blurred grid, hold as many pages as you need, and take a new name with a click on the title.

<p align="center">
  <img src="docs/images/folder.jpg" alt="The Utilities folder open over a blurred grid, showing fifteen apps and page dots for a second page.">
</p>

### Search

Start typing as soon as Orbit opens. Search matches the start of words, initials and loose spellings, and Return opens the first result.

<p align="center">
  <img src="docs/images/search.jpg" alt="Searching for ca shows Calendar, Calculator, Image Capture, Notion Calendar, LocalSend, Podcasts and Raycast, with Calendar selected.">
</p>

### Full screen or window

Use the whole screen like Launchpad did, or open Orbit as a glass window over whatever you are doing.

<p align="center">
  <img src="docs/images/window.jpg" alt="Orbit as a glass window in the middle of the desktop, with the wallpaper visible around it.">
</p>

### Everything else is one click away

Sorting, arranging, the view and Settings live in the three-dot menu in the search field, so the grid stays clean.

<p align="center">
  <img src="docs/images/menu.jpg" alt="The three-dot menu open below the search field: Keep Sorted By, Arrange By, View, Edit Apps, Orbit Settings, Check for Updates and Quit Orbit." width="620">
</p>

### Settings

<p align="center">
  <img src="docs/images/settings-general.png" alt="Orbit Settings, General tab: use Orbit instead of Apps, keyboard shortcut, Launchpad key, trackpad pinch, hot corner, open at login, show in Dock, and updates." width="440">
  <img src="docs/images/settings-appearance.png" alt="Orbit Settings, Appearance tab: full screen or window, background, blur, icon size and app names." width="440">
</p>

## Everything it does

**Arranging**
- Pages, or one continuous scrolling grid.
- Drag to move, hold over an app to make a folder, drag past the edge to change pages.
- Select several apps with Command-click or Command-drag, then drag them together or right-click them.
- Keep the grid sorted by name, by most used or by last opened, or arrange it once and keep editing by hand. Undo an arrange you did not like.
- Rename apps, hide apps, and choose how many columns and rows a page has.
- Move apps to a folder or another page from the right-click menu.

**Opening Orbit**
- A keyboard shortcut you choose (Control-Option-Space by default).
- The F4 / Launchpad key.
- A three-, four- or five-finger pinch.
- A hot corner, optionally only while you hold a modifier key.
- The Dock icon, whose menu also lists your recent apps and every app.
- Spotlight's Apps view, Apps.app and Command-1 in Spotlight.
- `open orbit://show`, for scripts and other launchers.

**Looks**
- Full screen or window.
- Blurred wallpaper or glass background, with adjustable blur and glass strength.
- Icon size, app names on or off.
- Calendar shows today's date, like the one in the Dock.
- Opens on the screen with the pointer, the main screen, or the screen with the active window.

**Apps**
- Finds apps in Applications, System Applications, your home Applications folder, and any folder you add. Finder aliases to apps count too.
- New apps appear as soon as they are installed; removed apps disappear.
- Hold Option to delete apps, like on iPhone. They go to the Trash, with their settings and caches if you choose.
- Export and import your layout.

## Using it

| | |
|---|---|
| Open or close | Control-Option-Space, F4, pinch, hot corner or the Dock icon |
| Search | Just type. Return opens the first result |
| Move the selection | Arrow keys. Command-Left and Command-Right change pages |
| Close a folder, clear search, close Orbit | Escape |
| Edit apps | Hold Option, long-press an icon, or choose Edit Apps in the menu |
| Settings | Command-comma, or the three-dot menu |

Keep "Apps" off in System Settings > Trackpad > More Gestures, so the system pinch does not open Spotlight's Apps view alongside Orbit.

## Permissions

Orbit asks for **Accessibility** access for two things only: the F4 key, and closing Spotlight's Apps view so Orbit can open in its place. Everything else works without it, and you can turn both off in Settings.

Orbit is not sandboxed, because it reads every app folder, moves apps to the Trash and puts itself in the Dock. It sends nothing anywhere.

Orbit is signed with its own certificate, not notarized by Apple. The install script clears the quarantine flag so it opens normally. If you download the zip by hand instead, macOS blocks it the first time: open System Settings > Privacy & Security and click Open Anyway next to Orbit.

## Updates

Orbit checks GitHub when it starts and every six hours. When a new version is out, a dot appears on the three-dot button and **Update to Orbit 1.x** shows at the top of its menu. Click it and Orbit downloads the update, restarts as the new version, and keeps your layout and settings. You can also check from Settings > General, or turn checking off there.

Every update is verified before it is installed. Each release carries a manifest signed with an Ed25519 key that only the release machine holds, and Orbit installs a download only when that signature checks out and the file matches the manifest's size and SHA-256. If the new version fails to start, the old one is put back.

## Uninstall

Quit Orbit, then:

```bash
rm -rf /Applications/Orbit.app ~/Library/Application\ Support/Orbit ~/Library/Caches/com.aveekpatra.orbit
```

```bash
defaults delete com.aveekpatra.orbit
```

Orbit took the place of Apps in your Dock. Drag Apps back from /System/Applications if you want it there.

## Build from source

You need macOS 26, Xcode 26 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```bash
git clone https://github.com/aveekpatra/Orbit.git && cd Orbit && scripts/install.sh
```

`scripts/install.sh` builds a Release copy, installs it to /Applications and opens it. The first build creates a self-signed "Orbit Local Signing" identity in its own keychain, so every build has the same signature and macOS keeps Orbit's Accessibility permission between builds.

| Folder | What is in it |
|---|---|
| `Orbit/Launcher` | The window, the SwiftUI grid, every interaction, paging physics, menus |
| `Orbit/Model` | Finding apps, the saved layout, icons, search, preferences |
| `Orbit/Triggers` | Shortcut, F4 key, hot corners, trackpad pinch, the Spotlight takeover |
| `Orbit/Services` | Updates, Trash and Finder, Dock, wallpaper |
| `Orbit/Settings` | The settings window |
| `scripts` | Build, install, release, update signing, icon |

To release: `scripts/release.sh --publish` builds the app, writes `Orbit-macos.zip`, `SHA256SUMS` and the signed `update-macos.json`, and creates the GitHub release.

## Credits

[LaunchNext](https://github.com/RoversX/LaunchNext) and [launchie](https://github.com/nick-friedrich/launchie-launchpad-replacement-mac-os) are open-source launchers whose code showed how to keep a full-screen launcher window focused and receiving input on recent macOS.

Orbit is not affiliated with Apple. Launchpad and Spotlight are trademarks of Apple Inc.

## License

[GPL-3.0](LICENSE)

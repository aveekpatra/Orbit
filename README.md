<p align="center">
  <img src="docs/images/icon.png" width="128" height="128" alt="Orbit app icon: a white rounded square with a black Command key symbol.">
</p>

<h1 align="center">Orbit</h1>

<p align="center">
  <b>Launchpad is back. I missed it too.</b><br>
  A full-screen grid of your apps with pages, folders and search, for macOS Tahoe and later.<br>
  Free and open source.<br><br>
  <a href="https://aveekpatra.github.io/Orbit/"><b>aveekpatra.github.io/Orbit</b></a>
</p>

<p align="center">
  <img src="docs/images/hero.jpg" alt="Orbit open over the desktop: a full-screen grid of apps with a search field at the top and page dots at the bottom.">
</p>

Apple removed Launchpad in macOS Tahoe. What replaced it is the Apps view inside Spotlight. You can search it, but you can't arrange it, and there are no folders. The free alternatives I tried felt unfinished, and the polished ones cost money. Orbit is the polished one, for free. Your apps sit in pages and folders where you put them, and the F4 key, the pinch, the Dock icon and Spotlight's Apps view all open Orbit.

## Install

You need macOS Tahoe (26) or later, on Apple silicon or Intel. Open Terminal and paste this:

```bash
curl -fsSL https://raw.githubusercontent.com/aveekpatra/Orbit/main/install.sh | sh
```

The script downloads the latest release, checks it against the release's SHA-256, puts Orbit.app in your Applications folder and opens it. It takes a few seconds. Running it again updates Orbit in place; your layout and settings stay as they are.

Then press Control-Option-Space, pinch with four fingers, or click Orbit in the Dock.

<p align="center">
  <img src="docs/images/demo.gif" alt="Orbit in motion: turning a page with a swipe, opening and closing the Utilities folder, and searching for pho." width="900">
</p>

## Why another Launchpad?

Launchpad was the easy way to find an app without remembering its name, and macOS Tahoe took it away. Apple's Apps view is a list, not a launcher. The free replacements I tried were choppy, slow to open and didn't look like they belonged on a Mac. The good ones are paid. So I wrote my own and fussed over the small stuff.

- **Native.** Swift, AppKit and SwiftUI, no Electron. The download is 2.6 MB and runs on Apple silicon and Intel. Orbit keeps the grid ready in the background, so it appears the moment you press the key.
- **It follows your fingers.** Pages track the trackpad one to one, stretch a little at the ends and settle on a spring, at up to 120 frames a second on ProMotion screens. Put your fingers down halfway through a turn and the page stops right there.
- **Icons wait for you.** When you drag, icons only move aside once your pointer passes their center. Drop an app on another to make a folder. Drag to the screen edge to change pages.
- **One launcher, not two.** Spotlight's Apps view, the Apps icon in the Dock, the F4 key and the pinch all open Orbit.
- **Clicks don't close it.** Escape, your shortcut or opening an app closes Orbit. Clicking around, dragging and renaming don't.
- **No accounts, no tracking.** The only thing Orbit sends over the network is the update check, and you can turn that off.

## A closer look

### Folders

Drop one app on another to make a folder. It opens over a blurred grid and holds as many pages as you need. Click the title to rename it.

<p align="center">
  <img src="docs/images/folder.jpg" alt="The Utilities folder open over a blurred grid, showing fifteen apps and page dots for a second page.">
</p>

### Search

No need to click the search field. Type "ca" and Calendar is already selected. Initials work too, so "fm" finds Find My. Press Return to open it.

<p align="center">
  <img src="docs/images/search.jpg" alt="Searching for ca shows Calendar, Calculator, Image Capture, Notion Calendar, LocalSend, Podcasts and Raycast, with Calendar selected.">
</p>

### Full screen or window

Use the whole screen like Launchpad did, or open Orbit as a smaller glass window and keep your work in view around it.

<p align="center">
  <img src="docs/images/window.jpg" alt="Orbit as a glass window in the middle of the desktop, with the wallpaper visible around it.">
</p>

### One menu for the rest

Sorting, layout and settings sit behind the three-dot button in the search field. Nothing else sits on the grid.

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

You need macOS Tahoe, Xcode 26 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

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

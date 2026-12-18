# UI registry

The visual patterns Orbit uses. New UI must match these.

### Launcher (full screen)

File: `Orbit/Launcher/LauncherView.swift`, `Orbit/Launcher/GridGeometry.swift`
Last updated: 2026-12-17

| Property | Value |
| --- | --- |
| Window | Borderless, level main menu + 2, all Spaces, app activates on open |
| Background | Desktop picture blurred once (sigma 6-60 pt), saturation 1.18, black 0.2 on top; Glass option uses `NSVisualEffectView` `.fullScreenUI` |
| Search | 280 x 34 capsule, `.glassEffect(.regular)`, 14 pt text, magnifier and three-dot button at 62% white |
| Grid | 7 x 5 default, grid width 80% of the screen at 7 columns, icons about 60% of the cell width |
| Labels | System 11-14 pt medium, white, shadow black 0.45 radius 1.5 |
| Selection | Rounded rect white 0.17 (keyboard) or accent 0.34 with accent stroke (multi-select) |
| Page dots | 8 pt circles, 10 pt apart, opacity 0.3 to 0.95 following the page offset |
| Motion | Open: scale 1.09 to 1 and fade, spring response 0.36; pages: finger-tracked, rubber band, spring 0.46 |

Pattern notes: No other chrome on screen. Secondary actions live in the three-dot menu and right-click menus.

### Folders

File: `Orbit/Launcher/LauncherView.swift` (`FolderPlate`, `FolderLayer`)
Last updated: 2026-12-17

| Property | Value |
| --- | --- |
| Closed folder | 82% of icon size, white 0.2 fill, white 0.14 hairline, 3 x 3 mini icons |
| Open panel | Up to 5 x 3 cells, radius up to 34, `.glassEffect(.regular)`, grows out of the folder icon |
| Title | 26 pt semibold white, editable in place |
| Backdrop | Grid blurs to 16 pt and dims to 65% |

### Settings window

File: `Orbit/Settings/SettingsWindow.swift`
Last updated: 2026-12-17

| Property | Value |
| --- | --- |
| Window | `NSTabViewController` toolbar tabs: General, Appearance, Layout, Apps |
| Content | `Form` `.formStyle(.grouped)`, 540 pt wide, system controls only |

### App icon

File: `Orbit/Resources/Orbit.icon` (Icon Composer), glyph from `scripts/make-glyph.swift`
Last updated: 2026-12-18

| Property | Value |
| --- | --- |
| Light | White body, `command` SF Symbol in near-black |
| Dark | Graphite (0.13) body, white symbol |
| Build | `scripts/install.sh` compiles the `.icon` with `actool` into the app (the project generator doesn't handle `.icon` files) |
- Update badge: 6pt accent Circle offset (8,-6) over the search field ellipsis when Updater.shared.available != nil; matching "Update to Orbit x" item at the top of the three-dot menu.

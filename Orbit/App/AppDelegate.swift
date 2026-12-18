import AppKit
import ApplicationServices
import SwiftUI

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private let prefs = Preferences.shared
    private let catalog = AppCatalog()
    private let store = LayoutStore()
    private let icons = IconStore()
    private var model: LauncherModel!
    private var launcher: LauncherController!
    private var settings: SettingsWindowController?
    private var showWhenReady = false
    /// Links that arrive while Orbit is still starting (it was opened by the link).
    private var pendingURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        buildMainMenu()
        model = LauncherModel(store: store, catalog: catalog, icons: icons, prefs: prefs)
        launcher = LauncherController(model: model)
        launcher.openSettingsHandler = { [weak self] in self?.openSettings() }
        store.capacity = prefs.columns * prefs.rows

        catalog.onUpdate = { [weak self] in self?.catalogChanged() }
        catalog.reload()
        catalog.startWatching()

        HotKeyCenter.shared.action = { [weak self] in self?.launcher.toggle() }
        SystemKeyTap.shared.action = { [weak self] in self?.launcher.toggle() }
        HotCornerMonitor.shared.action = { [weak self] in self?.launcher.toggle() }
        SpotlightAppsInterceptor.shared.action = { [weak self] in self?.launcher.show() }
        TrackpadPinchMonitor.shared.handler = { [weak self] event in
            MainActor.assumeIsolated { self?.pinch(event) }
        }
        applyTriggers()
        applyAppPresence()
        Updater.shared.start()

        NotificationCenter.default.addObserver(forName: .orbitPreferencesChanged, object: nil, queue: .main) { [weak self] note in
            let area = (note.userInfo?["area"] as? String).flatMap(PreferenceArea.init(rawValue:))
            MainActor.assumeIsolated { self?.preferencesChanged(area) }
        }
        NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.icons.refreshCalendar() }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { _ in
            TrackpadPinchMonitor.shared.restart()
        }
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
                                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIcons(force: true) }
        }

        // Opened by hand (not at login): show the launcher once the apps are in.
        showWhenReady = !launchedAtLogin && !CommandLine.arguments.contains("--quiet") && !DebugHooks.enabled && pendingURLs.isEmpty
        let early = pendingURLs
        pendingURLs = []
        if !early.isEmpty { application(NSApp, open: early) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard launcher != nil else { return false }
        if settings?.window?.isVisible == true, NSApp.isActive, !launcher.isShown {
            launcher.show()
            return false
        }
        launcher.toggle()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard launcher != nil else { pendingURLs += urls; return }
        for url in urls where url.scheme == "orbit" {
            if url.host == "debug" {
                if DebugHooks.enabled { DebugHooks.handle(url, launcher: launcher) }
                continue
            }
            switch url.host ?? url.path {
            case "show": launcher.show()
            case "hide": launcher.hide()
            case "settings": openSettings()
            default: launcher.toggle()
            }
        }
    }

    // MARK: Apps arriving

    private func catalogChanged() {
        store.reconcile(with: catalog.apps)
        model.scheduleAutoSort()
        refreshIcons()
        if showWhenReady {
            showWhenReady = false
            launcher.prewarm()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.launcher.show() }
        } else {
            launcher.prewarm()
        }
    }

    private func refreshIcons(force: Bool = false) {
        let screen = NSScreen.main ?? NSScreen.screens.first
        icons.update(apps: Array(catalog.apps.values), pointSize: model.geometry.iconSize,
                     scale: screen?.backingScaleFactor ?? 2, force: force)
    }

    private var launchedAtLogin: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent else { return false }
        return event.eventID == kAEOpenApplication
            && event.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    // MARK: Preferences

    private func preferencesChanged(_ area: PreferenceArea?) {
        switch area {
        case .triggers: applyTriggers()
        case .app: applyAppPresence()
        case .sources: catalog.sourcesChanged()
        case .layout, .appearance:
            withAnimation(.spring(response: 0.4, dampingFraction: 0.9)) { launcher.preferencesChanged() }
            model.scheduleAutoSort(delay: 0.05)
        case nil: break
        }
    }

    private func applyTriggers() {
        HotKeyCenter.shared.register(prefs.hotKey)
        SystemKeyTap.shared.setEnabled(prefs.useF4Key)
        TrackpadPinchMonitor.shared.setFingers(prefs.pinch.fingers)
        HotCornerMonitor.shared.configure(corner: prefs.hotCorner, modifier: prefs.hotCornerModifier)
        applyReplaceApps()
    }

    private func applyAppPresence() {
        let policy: NSApplication.ActivationPolicy = prefs.showInDock ? .regular : .accessory
        if NSApp.activationPolicy() != policy {
            NSApp.setActivationPolicy(policy)
            if policy == .accessory, settings?.window?.isVisible == true {
                DispatchQueue.main.async { self.settings?.present() }
            }
        }
    }

    private func applyReplaceApps() {
        let on = prefs.replaceSystemApps
        SpotlightAppsInterceptor.shared.setEnabled(on)
        let defaults = UserDefaults.standard
        // Older builds zeroed the trackpad pinch keys; System Settings owns those now.
        defaults.removeObject(forKey: "savedSystemPinch")
        if on {
            if !AXIsProcessTrusted() { SystemKeyTap.requestAccess() }
            if !defaults.bool(forKey: "replaceAppsApplied") {
                DockService.takeAppsPlace(orbit: Bundle.main.bundleURL)
                defaults.set(true, forKey: "replaceAppsApplied")
            }
        } else {
            defaults.set(false, forKey: "replaceAppsApplied")
        }
    }

    // MARK: Pinch

    private var pinchMode: Bool?

    private func pinch(_ event: TrackpadPinchMonitor.Event) {
        switch event {
        case .began(let pinchIn):
            if pinchIn, !launcher.isShown {
                pinchMode = true
                launcher.beginInteractiveShow()
            } else if !pinchIn, launcher.isShown {
                pinchMode = false
                launcher.beginInteractiveHide()
            } else {
                pinchMode = nil
            }
        case .changed(let progress):
            guard pinchMode != nil else { return }
            launcher.updateInteractive(progress: progress)
        case .ended(let commit):
            guard pinchMode != nil else { return }
            pinchMode = nil
            launcher.endInteractive(commit: commit)
        }
    }

    // MARK: Settings and menus

    func openSettings() {
        if settings == nil { settings = SettingsWindowController(model: model) }
        settings?.present()
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        if let release = Updater.shared.available {
            menu.addItem(ActionMenuItem("Update to Orbit \(release.version)") { Updater.shared.installNow() })
            menu.addItem(.separator())
        }
        let recent = store.lastLaunched.sorted { $0.value > $1.value }.prefix(8).compactMap { catalog.apps[$0.key] }
        for app in recent {
            menu.addItem(appItem(app))
        }
        if !recent.isEmpty { menu.addItem(.separator()) }
        let all = catalog.apps.values
            .filter { !store.hidden.contains($0.id) }
            .sorted { model.name(for: $0.id).localizedStandardCompare(model.name(for: $1.id)) == .orderedAscending }
        menu.addSubmenu("All Apps", symbol: "square.grid.3x3") { sub in
            for app in all { sub.addItem(appItem(app)) }
        }
        return menu
    }

    private func appItem(_ app: AppInfo) -> NSMenuItem {
        let item = ActionMenuItem(model.name(for: app.id)) { [weak self] in
            self?.store.recordLaunch(app.id)
            NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
        }
        item.image = icons.menuIcon(for: app)
        return item
    }

    private func buildMainMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "About Orbit", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        appMenu.addItem(ActionMenuItem("Check for Updates\u{2026}") { Updater.shared.checkNow() })
        appMenu.addItem(.separator())
        appMenu.addItem(ActionMenuItem("Settings\u{2026}", key: ",") { [weak self] in self?.openSettings() })
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Hide Orbit", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(withTitle: "Quit Orbit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)

        let windowItem = NSMenuItem()
        let window = NSMenu(title: "Window")
        window.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        window.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowItem.submenu = window
        main.addItem(windowItem)
        NSApp.mainMenu = main
        NSApp.windowsMenu = window
    }
}

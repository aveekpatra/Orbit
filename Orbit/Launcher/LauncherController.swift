import AppKit
import SwiftUI

/// A borderless window above the menu bar. Orbit activates when it opens (as LaunchNext
/// and Launchpad did), so keyboard, scroll and gesture events are routed to it reliably.
final class LauncherPanel: NSWindow {
    init() {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                   styleMask: [.borderless, .fullSizeContentView], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        collectionBehavior = [.transient, .canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        isReleasedWhenClosed = false
        animationBehavior = .none
        isMovable = false
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 2)
        // A non-opaque window lets clicks fall through its see-through pixels (the blur is
        // drawn by the system behind the window). Setting this explicitly makes the whole
        // window take the mouse and the scroll wheel.
        ignoresMouseEvents = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Window content: SwiftUI draws everything; a plain AppKit view on top takes the mouse
/// and the scroll wheel (as LaunchNext's grid view does), because an NSHostingView does not
/// pass scroll events on reliably. It steps aside for text fields and the confirmation card.
final class LauncherContentView: NSView {
    let hosting: NSHostingView<LauncherRootView>
    let input = LauncherInputView()

    init(model: LauncherModel) {
        hosting = NSHostingView(rootView: LauncherRootView(model: model))
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        hosting.sizingOptions = []
        hosting.frame = bounds
        hosting.autoresizingMask = [.width, .height]
        input.frame = bounds
        input.autoresizingMask = [.width, .height]
        input.model = model
        addSubview(hosting)
        addSubview(input)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
}

final class LauncherInputView: NSView {
    weak var model: LauncherModel?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let model, let superview else { return nil }
        let p = convert(point, from: superview)
        guard bounds.contains(p) else { return nil }
        return model.isTextInput(at: p) ? nil : self
    }

    func location(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }

    override func mouseDown(with e: NSEvent) { model?.mouseDown(location(e), event: e) }
    override func mouseDragged(with e: NSEvent) { model?.mouseDragged(location(e), event: e) }
    override func mouseUp(with e: NSEvent) { model?.mouseUp(location(e), event: e) }
    override func otherMouseDown(with e: NSEvent) { model?.otherMouseDown(e) }
    override func scrollWheel(with e: NSEvent) { model?.scrollWheel(e, at: location(e)) }

    override func rightMouseDown(with e: NSEvent) {
        guard let model else { return }
        NSMenu.popUpContextMenu(model.contextMenu(at: location(e)), with: e, for: self)
    }
}

@MainActor
final class LauncherController: NSObject, NSWindowDelegate {
    enum HideReason { case dismiss, launch }

    let model: LauncherModel
    var openSettingsHandler: (() -> Void)?

    let panel = LauncherPanel()
    let content: LauncherContentView
    private var presentationAnimator: SpringAnimator!
    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    private var currentScreen: NSScreen?
    private(set) var isShown = false
    private var interactive: InteractiveMode = .none

    private enum InteractiveMode { case none, showing, hiding }

    init(model: LauncherModel) {
        self.model = model
        content = LauncherContentView(model: model)
        super.init()
        panel.contentView = content
        panel.delegate = self
        model.controller = self
        presentationAnimator = SpringAnimator(value: 0, epsilon: 0.002) { [weak self] v in
            self?.model.presentation = v
        }

        let nc = NotificationCenter.default
        nc.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenChanged() }
        }
        let wnc = NSWorkspace.shared.notificationCenter
        wnc.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.isShown == true { self?.hide() } }
        }
        nc.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.isShown, self.interactive == .none else { return }
                self.hide(reason: .launch)
            }
        }
        wnc.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.hide() }
        }
    }

    // MARK: Showing and hiding

    func toggle() {
        isShown ? hide() : show()
    }

    func show(interactively: Bool = false) {
        if isShown, interactive == .none {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKey()
            return
        }
        let screen = targetScreen()
        prepare(for: screen)
        model.willShow()
        if !panel.isVisible {
            presentationAnimator.set(0)
        }
        panel.ignoresMouseEvents = false
        panel.makeKeyAndOrderFront(nil)
        panel.orderFrontRegardless()
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKey()
        panel.makeMain()
        // Activation finishes asynchronously; take the keyboard again once it has (LaunchNext does the same).
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isShown else { return }
            self.panel.makeKeyAndOrderFront(nil)
            self.panel.makeMain()
        }
        isShown = true
        installKeyMonitor()
        if interactively {
            interactive = .showing
        } else {
            interactive = .none
            presentationAnimator.animate(to: 1, response: 0.36, damping: 0.88)
        }
    }

    func hide(reason: HideReason = .dismiss) {
        guard isShown else { return }
        isShown = false
        interactive = .none
        removeKeyMonitor()
        model.commitFolderTitle()
        presentationAnimator.animate(to: 0, response: reason == .launch ? 0.3 : 0.24, damping: 1) { [weak self] in
            guard let self, !self.isShown else { return }
            self.panel.orderOut(nil)
            self.model.didHide()
            // Hand the focus back to the app that was in front (a launched app takes it itself).
            if reason == .dismiss, NSApp.isActive,
               !NSApp.windows.contains(where: { $0 !== self.panel && $0.isVisible && $0.canBecomeMain }) {
                NSApp.hide(nil)
            }
        }
    }

    // MARK: Following a pinch

    func beginInteractiveShow() {
        guard !isShown else { return }
        show(interactively: true)
    }

    func beginInteractiveHide() {
        guard isShown, interactive == .none else { return }
        interactive = .hiding
    }

    func updateInteractive(progress: CGFloat) {
        switch interactive {
        case .showing: presentationAnimator.set(progress.clamped(0...1.05))
        case .hiding: presentationAnimator.set((1 - progress).clamped(0...1))
        case .none: break
        }
    }

    func endInteractive(commit: Bool) {
        switch interactive {
        case .showing:
            interactive = .none
            if commit {
                presentationAnimator.animate(to: 1, response: 0.32, damping: 0.88)
            } else {
                hide()
            }
        case .hiding:
            interactive = .none
            if commit {
                hide()
            } else {
                presentationAnimator.animate(to: 1, response: 0.32, damping: 0.9)
            }
        case .none:
            break
        }
    }

    /// Shows a menu with its top-left corner at a launcher point.
    func popUp(_ menu: NSMenu, at p: CGPoint) {
        menu.popUp(positioning: nil, at: NSPoint(x: p.x, y: p.y), in: content.input)
    }

    func openSettings() {
        hide()
        openSettingsHandler?()
    }

    // MARK: Screens and background

    private func targetScreen() -> NSScreen {
        if Preferences.shared.screenChoice == .active, let screen = activeScreen() { return screen }
        if Preferences.shared.screenChoice == .pointer {
            let mouse = NSEvent.mouseLocation
            if let s = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) { return s }
        }
        return NSScreen.main ?? NSScreen.screens[0]
    }

    /// The screen holding the front window of the app in front.
    private func activeScreen() -> NSScreen? {
        guard let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier != getpid() else {
            return currentScreen
        }
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        guard let window = windows.first(where: {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == app.processIdentifier && ($0[kCGWindowLayer as String] as? Int) == 0
        }), let bounds = window[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
        // Window bounds are top-left based on the primary screen; screens are bottom-left based.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let center = CGPoint(x: rect.midX, y: primaryHeight - rect.midY)
        return NSScreen.screens.first { NSMouseInRect(center, $0.frame, false) }
    }

    private func prepare(for screen: NSScreen) {
        currentScreen = screen
        if panel.frame != screen.frame { panel.setFrame(screen.frame, display: false) }
        content.frame = NSRect(origin: .zero, size: screen.frame.size)
        model.updateGeometry(bounds: screen.frame.size, safeTop: screen.safeAreaInsets.top, scale: screen.backingScaleFactor)
        refreshBackground(for: screen)
    }

    func refreshBackground(for screen: NSScreen? = nil) {
        guard let screen = screen ?? currentScreen ?? NSScreen.main else { return }
        let prefs = Preferences.shared
        guard prefs.backgroundStyle == .wallpaper, prefs.presentationStyle == .fullScreen else { return }
        WallpaperService.shared.image(for: screen, blur: prefs.blur) { [weak self] image in
            self?.model.backgroundImage = image
        }
    }

    /// Re-lays out for new preferences without waiting for the next open.
    func preferencesChanged() {
        if let screen = currentScreen ?? NSScreen.main {
            model.updateGeometry(bounds: screen.frame.size, safeTop: screen.safeAreaInsets.top, scale: screen.backingScaleFactor)
            refreshBackground(for: screen)
        }
    }

    /// Warms the wallpaper and icons so the first open is instant.
    func prewarm() {
        prepare(for: targetScreen())
    }

    private func screenChanged() {
        if isShown { hide() }
        currentScreen = nil
        prewarm()
    }

    // MARK: Keyboard

    private func installKeyMonitor() {
        if scrollMonitor == nil {
            // Backup for scroll events addressed to another window while the pointer is over
            // the launcher; events for the launcher window go to the input view as usual.
            scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                guard let self, self.isShown, event.window !== self.panel, self.model.confirmation == nil else { return event }
                let screenPoint = NSEvent.mouseLocation
                guard self.panel.frame.contains(screenPoint) else { return event }
                let p = self.content.input.convert(self.panel.convertPoint(fromScreen: screenPoint), from: nil)
                self.model.scrollWheel(event, at: p)
                return nil
            }
        }
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { [weak self] event in
            guard let self, self.isShown, event.window === self.panel || event.window == nil else { return event }
            return self.model.handleKey(event) ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
    }

    // MARK: NSWindowDelegate

}

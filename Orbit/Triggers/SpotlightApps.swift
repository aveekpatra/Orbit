import AppKit
import ApplicationServices

/// macOS 26 replaced Launchpad with an Apps view inside Spotlight. It opens from Apps.app,
/// the Dock, the pinch gesture, the Launchpad key and Command-1 in Spotlight. This watches
/// Spotlight through Accessibility and, the moment it switches to Apps, closes it and opens
/// Orbit instead.
@MainActor
final class SpotlightAppsInterceptor {
    static let shared = SpotlightAppsInterceptor()
    var action: (() -> Void)?

    /// Spotlight's window lives in the Siri process (bundle names vary between releases).
    private static let hostBundleIDs: Set<String> = ["com.apple.campo", "com.apple.Siri", "com.apple.Spotlight"]

    private var enabled = false
    private var observers: [pid_t: AXObserver] = [:]
    private var poll: Timer?
    private var waitTimer: Timer?
    private var launchObserver: NSObjectProtocol?
    private var lastFire = Date.distantPast

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        if on { start() } else { stop() }
    }

    private func start() {
        guard AXIsProcessTrusted() else {
            waitTimer?.invalidate()
            waitTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard AXIsProcessTrusted(), let self else { return }
                    self.waitTimer?.invalidate()
                    self.waitTimer = nil
                    self.start()
                }
            }
            return
        }
        attachAll()
        if launchObserver == nil {
            launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated {
                    guard let self, self.enabled, let app else { return }
                    if Self.isHost(app) { self.attach(app) }
                    // Apps.app only asks Spotlight to open its Apps view; get ready to catch it.
                    if app.bundleIdentifier == "com.apple.apps.launcher" { self.startPolling() }
                }
            }
        }
    }

    private func stop() {
        waitTimer?.invalidate()
        waitTimer = nil
        poll?.invalidate()
        poll = nil
        for (_, observer) in observers {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observers.removeAll()
        if let launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(launchObserver) }
        launchObserver = nil
    }

    private static func isHost(_ app: NSRunningApplication) -> Bool {
        if let id = app.bundleIdentifier, hostBundleIDs.contains(id) { return true }
        let path = app.bundleURL?.path ?? ""
        return path.hasPrefix("/System/Applications/Siri") || path.hasSuffix("/Spotlight.app")
    }

    private func attachAll() {
        for app in NSWorkspace.shared.runningApplications where Self.isHost(app) { attach(app) }
    }

    private func attach(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        if let old = observers[pid] {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(old), .defaultMode)
        }
        var observer: AXObserver?
        let callback: AXObserverCallback = { _, _, _, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { SpotlightAppsInterceptor.shared.spotlightChanged() }
            }
        }
        guard AXObserverCreate(pid, callback, &observer) == .success, let observer else { return }
        let element = AXUIElementCreateApplication(pid)
        for name in [kAXWindowCreatedNotification, kAXFocusedWindowChangedNotification, kAXFocusedUIElementChangedNotification] {
            AXObserverAddNotification(observer, element, name as CFString, nil)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        observers[pid] = observer
    }

    private func spotlightChanged() {
        guard enabled else { return }
        check()
        startPolling()
    }

    /// While a Spotlight window is up, look every few frames: Command-1 switches to Apps
    /// without any notification.
    private func startPolling() {
        guard poll == nil else { return }
        var idleTicks = 0
        poll = Timer.scheduledTimer(withTimeInterval: 0.07, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.hasSpotlightWindow() {
                    idleTicks = 0
                    self.check()
                } else {
                    idleTicks += 1
                    if idleTicks > 20 {
                        self.poll?.invalidate()
                        self.poll = nil
                    }
                }
            }
        }
    }

    private func hasSpotlightWindow() -> Bool {
        observers.keys.contains { !windows(of: $0).isEmpty }
    }

    private func check() {
        guard Date().timeIntervalSince(lastFire) > 0.8 else { return }
        for pid in observers.keys where windows(of: pid).contains(where: isAppsView) {
            lastFire = Date()
            dismissSpotlight(pid)
            action?()
            return
        }
    }

    private func windows(of pid: pid_t) -> [AXUIElement] {
        attribute(AXUIElementCreateApplication(pid), kAXWindowsAttribute) as? [AXUIElement] ?? []
    }

    /// The Apps view: the search field's prompt becomes "Applications", and the empty
    /// query shows app tiles from the "zkw.apps" section.
    private func isAppsView(_ window: AXUIElement) -> Bool {
        var queue: [(AXUIElement, Int)] = [(window, 0)]
        var visited = 0
        while !queue.isEmpty, visited < 160 {
            let (element, depth) = queue.removeFirst()
            visited += 1
            let identifier = attribute(element, kAXIdentifierAttribute) as? String ?? ""
            if identifier == "SpotlightSearchField" {
                let prompt = attribute(element, kAXPlaceholderValueAttribute) as? String ?? ""
                if prompt == "Applications" || prompt == Self.localizedApplications { return true }
            }
            if identifier.contains("spotlight.zkw.apps") { return true }
            guard depth < 6 else { continue }
            for child in (attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(10) {
                queue.append((child, depth + 1))
            }
        }
        return false
    }

    private static let localizedApplications = FileManager.default.displayName(atPath: "/Applications")

    /// Escape leaves the Apps view for the plain search bar; a second Escape closes that.
    private func dismissSpotlight(_ pid: pid_t, attempt: Int = 0) {
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            CGEvent(keyboardEventSource: source, virtualKey: 53, keyDown: down)?.postToPid(pid)
        }
        guard attempt < 3 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            guard let self, self.windows(of: pid).contains(where: self.hasSearchField) else { return }
            self.dismissSpotlight(pid, attempt: attempt + 1)
        }
    }

    private func hasSearchField(_ window: AXUIElement) -> Bool {
        var queue: [(AXUIElement, Int)] = [(window, 0)]
        while !queue.isEmpty {
            let (element, depth) = queue.removeFirst()
            if (attribute(element, kAXIdentifierAttribute) as? String) == "SpotlightSearchField" { return true }
            guard depth < 4 else { continue }
            for child in (attribute(element, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(8) {
                queue.append((child, depth + 1))
            }
        }
        return false
    }

    private func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
        var value: AnyObject?
        AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return value
    }
}

/// Restarts the Dock so it re-reads its tiles.
enum SystemPinch {
    static func restartDock() {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["Dock"]
        try? process.run()
    }
}

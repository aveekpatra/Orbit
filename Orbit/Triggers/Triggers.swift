import AppKit
import ApplicationServices
import Carbon.HIToolbox

// MARK: - Global keyboard shortcut

/// A system-wide shortcut through Carbon's hot keys: no permission needed.
@MainActor
final class HotKeyCenter {
    static let shared = HotKeyCenter()
    var action: (() -> Void)?

    private var ref: EventHotKeyRef?
    private var handlerInstalled = false
    private var current: Shortcut?

    func register(_ shortcut: Shortcut?) {
        unregister()
        current = shortcut
        guard let shortcut else { return }
        installHandler()
        let id = EventHotKeyID(signature: OSType(0x4F52_4254), id: 1) // "ORBT"
        RegisterEventHotKey(UInt32(shortcut.keyCode), shortcut.carbonModifiers, id, GetApplicationEventTarget(), 0, &ref)
    }

    /// While recording a new shortcut the old one must not fire.
    func suspend() { unregister() }
    func resume() { register(current) }

    private func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }

    private func installHandler() {
        guard !handlerInstalled else { return }
        handlerInstalled = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { HotKeyCenter.shared.action?() } }
            return noErr
        }, 1, &spec, nil, nil)
    }
}

// MARK: - The F4 (Launchpad / Spotlight) key

/// Takes over the keyboard's Launchpad key (and the Spotlight key on newer Mac keyboards).
/// Needs Accessibility access to see and swallow those keys.
@MainActor
final class SystemKeyTap {
    static let shared = SystemKeyTap()
    var action: (() -> Void)?
    private(set) var isRunning = false

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var waitTimer: Timer?

    /// 131 is the Launchpad key, 160 Mission Control, 176-178 Dictation/Spotlight/Do Not Disturb.
    nonisolated static let keys: Set<Int64> = [131, 177]

    static var isTrusted: Bool { AXIsProcessTrusted() }

    static func requestAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    func setEnabled(_ enabled: Bool) {
        if enabled { start() } else { stop() }
    }

    private func start() {
        guard tap == nil else { return }
        guard Self.isTrusted else {
            // Start as soon as access is granted.
            waitTimer?.invalidate()
            waitTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard Self.isTrusted else { return }
                    self?.waitTimer?.invalidate()
                    self?.waitTimer = nil
                    self?.start()
                }
            }
            return
        }
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue) | CGEventMask(1 << CGEventType.keyUp.rawValue)
        let callback: CGEventTapCallBack = { _, type, event, _ in
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                DispatchQueue.main.async { MainActor.assumeIsolated { SystemKeyTap.shared.reenable() } }
                return Unmanaged.passUnretained(event)
            }
            let code = event.getIntegerValueField(.keyboardEventKeycode)
            guard SystemKeyTap.keys.contains(code) else { return Unmanaged.passUnretained(event) }
            if type == .keyDown, event.getIntegerValueField(.keyboardEventAutorepeat) == 0 {
                DispatchQueue.main.async { MainActor.assumeIsolated { SystemKeyTap.shared.action?() } }
            }
            return nil
        }
        guard let tap = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap, options: .defaultTap,
                                          eventsOfInterest: mask, callback: callback, userInfo: nil) else { return }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        isRunning = true
    }

    private func reenable() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    private func stop() {
        waitTimer?.invalidate()
        waitTimer = nil
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
        isRunning = false
    }
}

// MARK: - Hot corners

@MainActor
final class HotCornerMonitor {
    static let shared = HotCornerMonitor()
    var action: (() -> Void)?

    private var corner: HotCorner = .none
    private var modifier: CornerModifier = .none
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var armed = true
    private var dwell: DispatchWorkItem?

    func configure(corner: HotCorner, modifier: CornerModifier) {
        self.corner = corner
        self.modifier = modifier
        if corner == .none {
            if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
            if let localMonitor { NSEvent.removeMonitor(localMonitor) }
            globalMonitor = nil
            localMonitor = nil
            return
        }
        guard globalMonitor == nil else { return }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { _ in
            MainActor.assumeIsolated { HotCornerMonitor.shared.check() }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { event in
            MainActor.assumeIsolated { HotCornerMonitor.shared.check() }
            return event
        }
    }

    private func check() {
        let p = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { NSMouseInRect(p, $0.frame, false) }) else { return }
        let f = screen.frame
        let t: CGFloat = 2
        let point: CGPoint
        switch corner {
        case .none: return
        case .topLeft: point = CGPoint(x: f.minX, y: f.maxY)
        case .topRight: point = CGPoint(x: f.maxX, y: f.maxY)
        case .bottomLeft: point = CGPoint(x: f.minX, y: f.minY)
        case .bottomRight: point = CGPoint(x: f.maxX, y: f.minY)
        }
        let inCorner = abs(p.x - point.x) <= t + 1 && abs(p.y - point.y) <= t + 1
        if !inCorner {
            dwell?.cancel()
            dwell = nil
            if abs(p.x - point.x) > 24 || abs(p.y - point.y) > 24 { armed = true }
            return
        }
        guard armed, dwell == nil else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.dwell = nil
            let now = NSEvent.mouseLocation
            guard abs(now.x - point.x) <= t + 1, abs(now.y - point.y) <= t + 1 else { return }
            let flags = NSEvent.modifierFlags.intersection([.command, .option, .control, .shift])
            guard self.modifier == .none || flags == self.modifier.flags else { return }
            self.armed = false
            self.action?()
        }
        dwell = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }
}

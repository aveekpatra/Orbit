import AppKit
import ApplicationServices

/// Test hooks for driving the launcher from the command line: `open "orbit://debug/<cmd>?..."`.
/// Only active when Orbit was started with `--test-hooks`.
@MainActor
enum DebugHooks {
    static let enabled = CommandLine.arguments.contains("--test-hooks")
    /// For screenshots: Apple's apps and a few well-known ones, in a layout of their own.
    nonisolated static let demo = CommandLine.arguments.contains("--test-hooks") && CommandLine.arguments.contains("--demo")
    nonisolated static let demoApps: Set<String> = [
        "Slack", "Spotify", "Discord", "WhatsApp", "Notion Calendar", "Raycast", "Microsoft Word", "Microsoft Excel",
        "Microsoft PowerPoint", "Microsoft Outlook", "IINA", "Claude", "The Unarchiver", "Zen", "LocalSend",
        "Screen Studio", "AppCleaner", "Google Docs", "Google Sheets", "Google Slides", "LibreOffice",
    ]

    nonisolated static func inDemo(_ app: AppInfo) -> Bool {
        guard app.bundleID != "com.apple.campo" else { return false }  // a second "Siri"
        return app.isSystem || (app.bundleID?.hasPrefix("com.apple.") ?? false) || demoApps.contains(app.name)
    }

    static func handle(_ url: URL, launcher: LauncherController) {
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func num(_ name: String) -> CGFloat { CGFloat(Double(items.first { $0.name == name }?.value ?? "") ?? 0) }
        func str(_ name: String) -> String { items.first { $0.name == name }?.value ?? "" }
        let model = launcher.model
        switch url.lastPathComponent {
        case "query": model.query = str("q")
        case "page": model.pager.go(to: Int(num("n")))
        case "folder":
            if let hit = model.placedItems.first(where: { $0.entry.isFolder }),
               let c = model.iconCenter(of: hit.entry.id) {
                model.mouseDown(c, event: event(.leftMouseDown, c, launcher))
                model.mouseUp(c, event: event(.leftMouseUp, c, launcher))
            }
        case "edit": model.editMode.toggle()
        case "state":
            log("STATE shown=\(launcher.isShown) key=\(launcher.panel.isKeyWindow) focus=\(String(describing: model.currentFocus)) trusted=\(AXIsProcessTrusted()) continuous=\(model.geometry.continuous) scrollY=\(model.scrollY) max=\(model.scroller.maxOffset()) container=\(model.geometry.container)")
        case "style":
            Preferences.shared.presentationStyle = PresentationStyle(rawValue: str("v")) ?? .fullScreen
        case "scroll":
            Preferences.shared.scrollStyle = ScrollStyle(rawValue: str("v")) ?? .pages
        case "settings":
            launcher.openSettings()
        case "key":
            let code = UInt16(num("code"))
            let flags: NSEvent.ModifierFlags = str("cmd") == "1" ? .command : []
            if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                        windowNumber: launcher.panel.windowNumber, context: nil, characters: "",
                                        charactersIgnoringModifiers: "", isARepeat: false, keyCode: code) {
                _ = model.handleKey(e)
            }
        case "click":
            let p = CGPoint(x: num("x"), y: num("y"))
            model.mouseDown(p, event: event(.leftMouseDown, p, launcher))
            model.mouseUp(p, event: event(.leftMouseUp, p, launcher))
        case "menu":
            let menu = model.contextMenu(at: CGPoint(x: num("x"), y: num("y")))
            log("MENU " + menu.items.map { $0.isSeparatorItem ? "--" : $0.title + ($0.submenu.map { " [" + $0.items.map(\.title).joined(separator: ", ") + "]" } ?? "") }.joined(separator: " | "))
        case "drag":
            let from = CGPoint(x: num("x1"), y: num("y1")), to = CGPoint(x: num("x2"), y: num("y2"))
            let steps = max(2, Int(num("steps")))
            let duration = Double(max(num("dur"), 0.1))
            let release = str("hold") != "1"
            model.mouseDown(from, event: event(.leftMouseDown, from, launcher))
            for i in 1...steps {
                DispatchQueue.main.asyncAfter(deadline: .now() + duration * Double(i) / Double(steps)) {
                    let t = CGFloat(i) / CGFloat(steps)
                    let p = CGPoint(x: lerp(from.x, to.x, t), y: lerp(from.y, to.y, t))
                    model.mouseDragged(p, event: event(.leftMouseDragged, p, launcher))
                    if i == steps, release {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                            model.mouseUp(p, event: event(.leftMouseUp, p, launcher))
                        }
                    }
                }
            }
        case "release":
            let p = CGPoint(x: num("x"), y: num("y"))
            model.mouseUp(p, event: event(.leftMouseUp, p, launcher))
        case "move":
            let p = CGPoint(x: num("x"), y: num("y"))
            model.mouseDragged(p, event: event(.leftMouseDragged, p, launcher))
        case "dump":
            let pages = model.store.pages.map { $0.map { model.title(for: $0) }.joined(separator: ", ") }
            log("DUMP " + pages.enumerated().map { "[\($0.offset)] \($0.element)" }.joined(separator: "\n"))
        default: break
        }
    }

    static func log(_ line: String) {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Orbit/test.log")
        let data = Data((line + "\n").utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(data)
            try? handle.close()
        } else {
            try? data.write(to: url)
        }
    }

    private static func event(_ type: NSEvent.EventType, _ p: CGPoint, _ launcher: LauncherController) -> NSEvent {
        let h = launcher.panel.frame.height
        return NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x, y: h - p.y), modifierFlags: [],
                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: launcher.panel.windowNumber,
                                  context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
    }
}

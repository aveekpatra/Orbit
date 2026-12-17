import AppKit

/// Moves an app and, if asked, its settings and caches to the Trash. Nothing is deleted
/// outright, so all of it can be put back.
enum Uninstaller {
    static func leftovers(for app: AppInfo) -> [URL] {
        guard let bundleID = app.bundleID else { return [] }
        let lib = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library")
        let paths = [
            "Application Support/\(bundleID)",
            "Application Support/\(app.name)",
            "Caches/\(bundleID)",
            "Caches/\(app.name)",
            "Preferences/\(bundleID).plist",
            "Saved Application State/\(bundleID).savedState",
            "HTTPStorages/\(bundleID)",
            "HTTPStorages/\(bundleID).binarycookies",
            "WebKit/\(bundleID)",
            "Cookies/\(bundleID).binarycookies",
            "Logs/\(bundleID)",
            "Logs/\(app.name)",
            "LaunchAgents/\(bundleID).plist",
            "Application Scripts/\(bundleID)",
        ]
        var seen = Set<String>()
        return paths.map { lib.appendingPathComponent($0) }.filter { url in
            seen.insert(url.path).inserted && FileManager.default.fileExists(atPath: url.path)
        }
    }

    @MainActor
    static func uninstall(_ app: AppInfo, leftovers: [URL], completion: @escaping (Error?) -> Void) {
        if let bundleID = app.bundleID {
            for running in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) { running.terminate() }
        }
        Task.detached(priority: .userInitiated) {
            if let bundleID = app.bundleID {
                for _ in 0..<30 where !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            var failure: Error?
            do {
                try FileManager.default.trashItem(at: app.url, resultingItemURL: nil)
            } catch {
                // Owned by root: Finder asks for an administrator password.
                if !FinderService.trash(app.url) { failure = error }
            }
            if failure == nil {
                for url in leftovers { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
            }
            let result = failure
            await MainActor.run { completion(result) }
        }
    }
}

enum FinderService {
    static func showInfo(_ url: URL) {
        run("""
        tell application "Finder"
            activate
            open information window of (POSIX file \(quoted(url.path)) as alias)
        end tell
        """, wait: false)
    }

    /// Returns true if Finder moved the item to the Trash.
    static func trash(_ url: URL) -> Bool {
        run("""
        tell application "Finder" to delete (POSIX file \(quoted(url.path)) as alias)
        """, wait: true)
    }

    private static func quoted(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    @discardableResult
    private static func run(_ script: String, wait: Bool) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        guard wait else { return true }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }
}

/// Adds apps to the Dock's pinned list.
enum DockService {
    private static var dock: UserDefaults? { UserDefaults(suiteName: "com.apple.dock") }

    static func contains(_ url: URL) -> Bool {
        let target = url.standardizedFileURL.absoluteString
        let apps = dock?.array(forKey: "persistent-apps") as? [[String: Any]] ?? []
        return apps.contains { tile in
            let data = tile["tile-data"] as? [String: Any]
            let file = data?["file-data"] as? [String: Any]
            guard let s = file?["_CFURLString"] as? String, let u = URL(string: s) else { return false }
            return u.standardizedFileURL.absoluteString == target
        }
    }

    private static func tileURL(_ tile: [String: Any]) -> String? {
        let data = tile["tile-data"] as? [String: Any]
        return (data?["file-data"] as? [String: Any])?["_CFURLString"] as? String
    }

    private static func bundleID(_ tile: [String: Any]) -> String? {
        (tile["tile-data"] as? [String: Any])?["bundle-identifier"] as? String
    }

    /// Puts Orbit where the Apps launcher sits in the Dock (or first, if Apps isn't there).
    static func takeAppsPlace(orbit: URL) {
        guard let dock else { return }
        var apps = dock.array(forKey: "persistent-apps") as? [[String: Any]] ?? []
        let isApps: ([String: Any]) -> Bool = { tile in
            bundleID(tile) == "com.apple.apps.launcher" || (tileURL(tile)?.contains("/Apps.app") ?? false)
        }
        let orbitTile: [String: Any] = [
            "tile-data": ["file-data": ["_CFURLString": orbit.standardizedFileURL.absoluteString, "_CFURLStringType": 15]],
            "tile-type": "file-tile",
        ]
        let hasOrbit = contains(orbit)
        var changed = false
        if let i = apps.firstIndex(where: isApps) {
            if hasOrbit { apps.remove(at: i) } else { apps[i] = orbitTile }
            changed = true
        } else if !hasOrbit {
            apps.insert(orbitTile, at: 0)
            changed = true
        }
        guard changed else { return }
        dock.set(apps, forKey: "persistent-apps")
        dock.synchronize()
        SystemPinch.restartDock()
    }

    static func add(_ url: URL) {
        guard !contains(url), let dock else { return }
        var apps = dock.array(forKey: "persistent-apps") as? [[String: Any]] ?? []
        let tile: [String: Any] = [
            "tile-data": ["file-data": ["_CFURLString": url.standardizedFileURL.absoluteString, "_CFURLStringType": 15]],
            "tile-type": "file-tile",
        ]
        apps.append(tile)
        dock.set(apps, forKey: "persistent-apps")
        dock.synchronize()
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = ["Dock"]
        try? process.run()
    }
}

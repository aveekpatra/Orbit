import AppKit
import CoreServices
import Observation

struct AppInfo: Identifiable, Hashable, Sendable {
    /// The resolved, standardized path. Stable for as long as the app stays where it is.
    let id: String
    let url: URL
    let bundleID: String?
    let name: String
    let category: String?
    let modified: Date?

    var isSystem: Bool { id.hasPrefix("/System/") }
    /// Apps the user can move to the Trash.
    var isRemovable: Bool { !isSystem }
}

/// Finds every app in the app folders and keeps the list current as apps come and go.
@MainActor
@Observable
final class AppCatalog {
    private(set) var apps: [String: AppInfo] = [:]
    private(set) var isLoaded = false

    @ObservationIgnored var onUpdate: (() -> Void)?
    @ObservationIgnored private var watcher: DirectoryWatcher?
    @ObservationIgnored private var scanGeneration = 0
    @ObservationIgnored private var pendingRescan: DispatchWorkItem?

    static var defaultSources: [URL] {
        [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications"),
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
        ]
    }

    func sources() -> [URL] {
        var seen = Set<String>()
        return (Self.defaultSources + Preferences.shared.customSources.map { URL(fileURLWithPath: $0) })
            .filter { seen.insert($0.standardizedFileURL.path).inserted }
    }

    func reload() {
        scanGeneration += 1
        let generation = scanGeneration
        let roots = sources()
        Task.detached(priority: .userInitiated) {
            let found = AppCatalog.scan(roots)
            await MainActor.run {
                guard generation == self.scanGeneration else { return }
                self.apply(found)
            }
        }
    }

    func startWatching() {
        watcher = DirectoryWatcher(paths: sources().map(\.path)) { [weak self] in
            self?.scheduleRescan()
        }
    }

    func sourcesChanged() {
        startWatching()
        reload()
    }

    private func scheduleRescan() {
        pendingRescan?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.reload() }
        pendingRescan = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2, execute: work)
    }

    private func apply(_ found: [AppInfo]) {
        var map: [String: AppInfo] = [:]
        // Orbit takes the place of Apple's Apps view, so that one stays out of the grid.
        for app in found where app.bundleID != "com.apple.apps.launcher" && (!DebugHooks.demo || DebugHooks.inDemo(app)) {
            map[app.id] = app
        }
        let changed = map != apps
        apps = map
        isLoaded = true
        if changed { onUpdate?() }
    }

    // MARK: Scanning

    nonisolated static func scan(_ roots: [URL]) -> [AppInfo] {
        let fm = FileManager.default
        var seenPaths = Set<String>()
        var seenBundles = Set<String>()
        var result: [AppInfo] = []

        func add(_ url: URL) {
            let resolved = url.resolvingSymlinksInPath().standardizedFileURL
            guard seenPaths.insert(resolved.path).inserted else { return }
            let info = infoDictionary(at: resolved)
            if (info?["LSBackgroundOnly"] as? Bool) == true { return }
            let bundleID = info?["CFBundleIdentifier"] as? String
            // Safari and a few others ship twice: a stub in /Applications and the real copy in a cryptex.
            if resolved.path.hasPrefix("/System/Cryptexes/"), let bundleID, seenBundles.contains(bundleID) { return }
            if let bundleID { seenBundles.insert(bundleID) }
            var name = fm.displayName(atPath: resolved.path)
            if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
            let modified = (try? resolved.appendingPathComponent("Contents/Info.plist")
                .resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            result.append(AppInfo(id: resolved.path, url: resolved, bundleID: bundleID, name: name,
                                  category: info?["LSApplicationCategoryType"] as? String, modified: modified))
        }

        func visit(_ dir: URL, depth: Int) {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isAliasFileKey],
                                                          options: [.skipsHiddenFiles]) else { return }
            for item in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let ext = item.pathExtension.lowercased()
                let values = try? item.resourceValues(forKeys: [.isAliasFileKey, .isSymbolicLinkKey])
                if values?.isAliasFile == true, values?.isSymbolicLink != true {
                    // A Finder alias to an app counts as that app.
                    if let target = try? URL(resolvingAliasFileAt: item, options: [.withoutUI, .withoutMounting]),
                       target.pathExtension.lowercased() == "app" {
                        add(target)
                    }
                } else if ext == "app" {
                    add(item)
                } else if depth > 0, ext.isEmpty,
                          (try? item.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    visit(item, depth: depth - 1)
                }
            }
        }

        // Cryptex apps last, so the /Applications copy wins.
        let ordered = roots.sorted { a, b in
            (a.path.hasPrefix("/System/Cryptexes") ? 1 : 0) < (b.path.hasPrefix("/System/Cryptexes") ? 1 : 0)
        }
        for root in ordered {
            visit(root, depth: root.path.hasPrefix("/System") ? 1 : 3)
        }
        return result
    }

    nonisolated static func infoDictionary(at url: URL) -> [String: Any]? {
        for sub in ["Contents/Info.plist", "WrappedBundle/Info.plist", "Info.plist"] {
            if let dict = NSDictionary(contentsOf: url.appendingPathComponent(sub)) as? [String: Any] { return dict }
        }
        return nil
    }

    // MARK: Metadata for sorting

    struct Usage: Sendable {
        var added: Date?
        var lastUsed: Date?
        var useCount: Int
    }

    nonisolated static func usage(for path: String) -> Usage {
        let url = URL(fileURLWithPath: path)
        var usage = Usage(added: nil, lastUsed: nil, useCount: 0)
        let values = try? url.resourceValues(forKeys: [.addedToDirectoryDateKey, .creationDateKey])
        usage.added = values?.addedToDirectoryDate ?? values?.creationDate
        if let item = MDItemCreate(kCFAllocatorDefault, path as CFString) {
            usage.lastUsed = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
            usage.useCount = (MDItemCopyAttribute(item, "kMDItemUseCount" as CFString) as? NSNumber)?.intValue ?? 0
            if usage.added == nil { usage.added = MDItemCopyAttribute(item, kMDItemDateAdded) as? Date }
        }
        return usage
    }

    /// A folder title from what most of the apps are.
    func folderName(for ids: [String]) -> String {
        var counts: [String: Int] = [:]
        for id in ids {
            if let raw = apps[id]?.category, let name = Self.categoryName(raw) { counts[name, default: 0] += 1 }
        }
        return counts.max { a, b in a.value == b.value ? a.key > b.key : a.value < b.value }?.key ?? "Folder"
    }

    static func categoryName(_ raw: String) -> String? {
        let key = raw.replacingOccurrences(of: "public.app-category.", with: "")
        if key.hasSuffix("-games") || key == "games" { return "Games" }
        let names: [String: String] = [
            "productivity": "Productivity", "developer-tools": "Developer Tools", "utilities": "Utilities",
            "graphics-design": "Creativity", "photography": "Photo & Video", "video": "Photo & Video",
            "music": "Music", "entertainment": "Entertainment", "social-networking": "Social",
            "business": "Business", "education": "Education", "finance": "Finance", "lifestyle": "Lifestyle",
            "news": "News", "reference": "Reference", "travel": "Travel", "weather": "Weather",
            "healthcare-fitness": "Health & Fitness", "medical": "Health & Fitness", "sports": "Sports",
            "books": "Books",
        ]
        return names[key]
    }
}

/// FSEvents on the app folders, delivered on the main queue.
final class DirectoryWatcher {
    private var stream: FSEventStreamRef?
    private let handler: () -> Void

    init(paths: [String], handler: @escaping () -> Void) {
        self.handler = handler
        let existing = paths.filter { FileManager.default.fileExists(atPath: $0) }
        guard !existing.isEmpty else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<DirectoryWatcher>.fromOpaque(info).takeUnretainedValue().handler()
        }
        stream = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, existing as CFArray,
                                     FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 1.0,
                                     FSEventStreamCreateFlags(kFSEventStreamCreateFlagNoDefer))
        if let stream {
            FSEventStreamSetDispatchQueue(stream, .main)
            FSEventStreamStart(stream)
        }
    }

    deinit {
        if let stream {
            FSEventStreamStop(stream)
            FSEventStreamInvalidate(stream)
            FSEventStreamRelease(stream)
        }
    }
}

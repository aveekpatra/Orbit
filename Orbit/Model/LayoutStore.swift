import AppKit
import Observation
import SwiftUI

enum ArrangeOrder: String, CaseIterable, Identifiable {
    case name, dateAdded, lastOpened, mostUsed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .name: "Name"
        case .dateAdded: "Date Added"
        case .lastOpened: "Last Opened"
        case .mostUsed: "Most Used"
        }
    }
}

enum FolderPlacement: String, CaseIterable, Identifiable {
    case keep, first, last, ungroup
    var id: String { rawValue }
}

/// The user's arrangement: pages, folders, hidden apps, custom names. Saved as JSON.
@MainActor
@Observable
final class LayoutStore {
    private(set) var pages: [[Entry]] = [[]]
    private(set) var hidden: Set<String> = []
    private(set) var aliases: [String: String] = [:]
    private(set) var lastLaunched: [String: Date] = [:]
    private(set) var launchCounts: [String: Int] = [:]
    /// Bumped on every committed change, so views can tell layouts apart cheaply.
    private(set) var revision = 0

    @ObservationIgnored var capacity = 35
    @ObservationIgnored private var bundleIDs: [String: String] = [:]
    @ObservationIgnored private var hasSavedLayout = false
    @ObservationIgnored private var saveWork: DispatchWorkItem?
    @ObservationIgnored private var undoPages: [[Entry]]?

    let fileURL: URL

    private struct Snapshot: Codable {
        var version = 1
        var pages: [[Entry]]
        var hidden: [String]
        var aliases: [String: String]
        var bundleIDs: [String: String]
        var lastLaunched: [String: Date]
        var launchCounts: [String: Int]
    }

    init() {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(DebugHooks.demo ? "Orbit-Demo" : "Orbit", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        fileURL = dir.appendingPathComponent("layout.json")
        load()
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let snap = try? JSONDecoder.orbit.decode(Snapshot.self, from: data) else { return }
        apply(snap)
        hasSavedLayout = true
    }

    private func apply(_ snap: Snapshot) {
        pages = snap.pages.isEmpty ? [[]] : snap.pages
        hidden = Set(snap.hidden)
        aliases = snap.aliases
        bundleIDs = snap.bundleIDs
        lastLaunched = snap.lastLaunched
        launchCounts = snap.launchCounts
        revision += 1
    }

    private var snapshot: Snapshot {
        Snapshot(pages: pages, hidden: hidden.sorted(), aliases: aliases, bundleIDs: bundleIDs,
                 lastLaunched: lastLaunched, launchCounts: launchCounts)
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let data = try? JSONEncoder.orbit.encode(snapshot)
        let url = fileURL
        let work = DispatchWorkItem {
            guard let data else { return }
            try? data.write(to: url, options: .atomic)
        }
        saveWork = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.4, execute: work)
        hasSavedLayout = true
    }

    func exportData() -> Data? { try? JSONEncoder.orbit.encode(snapshot) }

    func importData(_ data: Data, apps: [String: AppInfo]) throws {
        let snap = try JSONDecoder.orbit.decode(Snapshot.self, from: data)
        apply(snap)
        reconcile(with: apps)
        commit(pages)
    }

    // MARK: Keeping the layout in step with installed apps

    func reconcile(with apps: [String: AppInfo]) {
        let present = Set(apps.keys)
        var inLayout = Set(LayoutMath.allAppIDs(pages))

        // An app that moved (an update, a new copy) keeps its slot when its bundle id matches.
        var remap: [String: String] = [:]
        var byBundle: [String: [String]] = [:]
        for app in apps.values { if let b = app.bundleID { byBundle[b, default: []].append(app.id) } }
        for id in inLayout.union(hidden) where !present.contains(id) {
            guard let b = bundleIDs[id], let candidates = byBundle[b] else { continue }
            if let replacement = candidates.first(where: { !inLayout.contains($0) && !hidden.contains($0) && !remap.values.contains($0) }) {
                remap[id] = replacement
            }
        }

        func keep(_ id: String) -> String? {
            if let r = remap[id] { return r }
            return present.contains(id) && !hidden.contains(id) ? id : nil
        }

        var next: [[Entry]] = pages.map { page in
            page.compactMap { entry -> Entry? in
                switch entry {
                case .app(let id):
                    return keep(id).map(Entry.app)
                case .folder(var f):
                    f.apps = f.apps.compactMap(keep)
                    return .folder(f)
                }
            }
        }
        hidden = Set(hidden.compactMap { remap[$0] ?? (present.contains($0) ? $0 : nil) })
        for (old, new) in remap { if let alias = aliases.removeValue(forKey: old) { aliases[new] = alias } }

        if !hasSavedLayout {
            next = Self.defaultLayout(apps: apps, hidden: hidden, capacity: capacity)
        } else {
            inLayout = Set(LayoutMath.allAppIDs(next))
            let newcomers = apps.values
                .filter { !inLayout.contains($0.id) && !hidden.contains($0.id) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            for app in newcomers {
                let last = max(0, next.count - 1)
                next = LayoutMath.inserting([.app(app.id)], into: next, page: last, index: Int.max, capacity: capacity)
            }
        }

        for app in apps.values { if let b = app.bundleID { bundleIDs[app.id] = b } }
        bundleIDs = bundleIDs.filter { present.contains($0.key) }

        let normalized = LayoutMath.normalized(next, capacity: capacity)
        if normalized != pages || !hasSavedLayout {
            pages = normalized
            revision += 1
            scheduleSave()
        }
    }

    /// First run: Apple's apps first with the utilities in a folder, then everything else by name.
    static func defaultLayout(apps: [String: AppInfo], hidden: Set<String>, capacity: Int) -> [[Entry]] {
        let order = ["Safari", "Mail", "Messages", "FaceTime", "Maps", "Photos", "Calendar", "Contacts",
                     "Reminders", "Notes", "Freeform", "Music", "Podcasts", "TV", "News", "Books",
                     "App Store", "System Settings", "Passwords", "iPhone Mirroring", "Phone", "Journal",
                     "Weather", "Stocks", "Home", "Find My", "Clock", "Calculator", "Preview", "TextEdit",
                     "QuickTime Player", "Photo Booth", "Image Playground", "Shortcuts", "Games", "Chess",
                     "Stickies", "Dictionary", "Font Book", "Image Capture", "Voice Memos", "Tips"]
        let rank = Dictionary(uniqueKeysWithValues: order.enumerated().map { ($1, $0) })
        let visible = apps.values.filter { !hidden.contains($0.id) }
        let isUtility: (AppInfo) -> Bool = { $0.id.contains("/Utilities/") && ($0.isSystem || $0.id.hasPrefix("/Applications/Utilities/")) }
        let isApple: (AppInfo) -> Bool = { $0.isSystem || ($0.bundleID?.hasPrefix("com.apple.") ?? false) }
        let byName: (AppInfo, AppInfo) -> Bool = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }

        let utilities = visible.filter(isUtility).sorted(by: byName)
        let apple = visible.filter { isApple($0) && !isUtility($0) }.sorted { a, b in
            let ra = rank[a.name] ?? Int.max, rb = rank[b.name] ?? Int.max
            return ra == rb ? byName(a, b) : ra < rb
        }
        let others = visible.filter { !isApple($0) && !isUtility($0) }.sorted(by: byName)

        var first: [Entry] = apple.map { .app($0.id) }
        if utilities.count > 1 {
            first.append(.folder(Folder(name: "Utilities", apps: utilities.map(\.id))))
        } else {
            first += utilities.map { .app($0.id) }
        }
        var pages = LayoutMath.chunk(first, capacity: capacity)
        if !others.isEmpty { pages += LayoutMath.chunk(others.map { .app($0.id) }, capacity: capacity) }
        return pages
    }

    func resetToDefault(apps: [String: AppInfo]) {
        rememberForUndo()
        hidden = []
        aliases = [:]
        commit(Self.defaultLayout(apps: apps, hidden: [], capacity: capacity))
    }

    // MARK: Changes

    /// Called after any change to the layout (the sort mode re-sorts from here).
    @ObservationIgnored var onChange: (() -> Void)?

    func commit(_ newPages: [[Entry]]) {
        let normalized = LayoutMath.normalized(newPages, capacity: capacity)
        guard normalized != pages else { return }
        pages = normalized
        revision += 1
        scheduleSave()
        onChange?()
    }

    func setCapacity(_ value: Int) {
        guard value != capacity else { return }
        capacity = value
        commit(pages)
    }

    func renameFolder(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        commit(LayoutMath.updatingFolder(id, in: pages) { $0.name = trimmed })
    }

    func setFolderApps(_ id: String, _ apps: [String]) {
        commit(LayoutMath.updatingFolder(id, in: pages) { $0.apps = apps })
    }

    /// Puts entries into a folder, or makes a new folder from `targetID` (an app) and the entries.
    @discardableResult
    func merge(_ entries: [Entry], into targetID: String, basePages: [[Entry]], name: ([String]) -> String) -> String? {
        let incoming = entries.flatMap(\.appIDs)
        guard let loc = LayoutMath.locate(targetID, in: basePages) else { return nil }
        var next = basePages
        var folderID: String
        switch next[loc.page][loc.index] {
        case .folder(var f):
            f.apps += incoming
            folderID = f.id
            next[loc.page][loc.index] = .folder(f)
        case .app(let id):
            let apps = [id] + incoming
            let folder = Folder(name: name(apps), apps: apps)
            folderID = folder.id
            next[loc.page][loc.index] = .folder(folder)
        }
        commit(next)
        return folderID
    }

    func dissolveFolder(_ id: String) {
        guard let loc = LayoutMath.locate(id, in: pages), let f = pages[loc.page][loc.index].folder else { return }
        var next = pages
        next[loc.page].replaceSubrange(loc.index...loc.index, with: f.apps.map(Entry.app))
        commit(next)
    }

    func move(_ ids: [String], toPage page: Int) {
        let entries = ids.compactMap { id in pages.lazy.flatMap { $0 }.first { $0.id == id } }
        guard !entries.isEmpty else { return }
        let base = LayoutMath.removing(Set(ids), from: pages)
        commit(LayoutMath.inserting(entries, into: base, page: page, index: Int.max, capacity: capacity))
    }

    func moveApps(_ ids: [String], toFolder folderID: String) {
        let base = LayoutMath.removing(Set(ids), from: pages)
        commit(LayoutMath.updatingFolder(folderID, in: base) { $0.apps += ids })
    }

    func newFolder(with ids: [String], name: String) -> String? {
        let entries = ids.compactMap { id in pages.lazy.flatMap { $0 }.first { $0.id == id } }
        let appIDs = entries.flatMap(\.appIDs)
        guard appIDs.count >= 1, let first = ids.first, let loc = LayoutMath.locate(first, in: pages) else { return nil }
        let folder = Folder(name: name, apps: appIDs)
        var base = pages
        base[loc.page][loc.index] = .folder(folder)
        base = LayoutMath.removing(Set(ids.dropFirst()), from: base)
        commit(base)
        return folder.id
    }

    func removeFromFolder(_ appID: String) {
        guard let f = LayoutMath.folder(containing: appID, in: pages),
              let loc = LayoutMath.locate(f.id, in: pages) else { return }
        var next = LayoutMath.removing([appID], from: pages)
        next = LayoutMath.inserting([.app(appID)], into: next, page: loc.page, index: loc.index + 1, capacity: capacity)
        commit(next)
    }

    func hide(_ ids: [String]) {
        let appIDs = ids.flatMap { id -> [String] in
            if let e = pages.lazy.flatMap({ $0 }).first(where: { $0.id == id }) { return e.appIDs }
            return [id]
        }
        hidden.formUnion(appIDs)
        commit(LayoutMath.removing(Set(appIDs).union(ids), from: pages))
        revision += 1
        scheduleSave()
    }

    func unhide(_ id: String) {
        guard hidden.remove(id) != nil else { return }
        let last = max(0, pages.count - 1)
        commit(LayoutMath.inserting([.app(id)], into: pages, page: last, index: Int.max, capacity: capacity))
        revision += 1
        scheduleSave()
    }

    func setAlias(_ id: String, _ name: String?) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty { aliases.removeValue(forKey: id) } else { aliases[id] = trimmed }
        revision += 1
        scheduleSave()
    }

    func recordLaunch(_ id: String) {
        lastLaunched[id] = Date()
        launchCounts[id, default: 0] += 1
        scheduleSave()
    }

    // MARK: Arrange

    func arrange(by order: ArrangeOrder, folders: FolderPlacement, apps: [String: AppInfo], names: (String) -> String) {
        rememberForUndo()
        var entries = pages.flatMap { $0 }
        if folders == .ungroup {
            entries = entries.flatMap { $0.appIDs.map(Entry.app) }
        }
        let ids = LayoutMath.allAppIDs(pages)
        let usage = order == .name ? [:] : Self.usage(for: ids)
        var nameMap: [String: String] = [:]
        for id in ids { nameMap[id] = names(id) }
        let sorted = Self.sorted(entries, by: order, folders: folders, usage: usage, launches: launchCounts,
                                 lastLaunched: lastLaunched, names: nameMap)
        commit(LayoutMath.chunk(sorted, capacity: capacity))
    }

    // MARK: Sort mode that stays on

    @ObservationIgnored private var sortGeneration = 0

    /// Re-sorts the whole layout (folders count as one item). Usage data is read off the main
    /// thread; the result lands only if nothing else re-sorted meanwhile.
    func autoSort(by order: ArrangeOrder, names: [String: String]) {
        sortGeneration += 1
        let generation = sortGeneration
        let entries = pages.flatMap { $0 }
        let ids = LayoutMath.allAppIDs(pages)
        let launches = launchCounts, last = lastLaunched, capacity = capacity
        Task.detached(priority: .userInitiated) {
            let usage = order == .name ? [:] : LayoutStore.usage(for: ids)
            let sorted = LayoutStore.sorted(entries, by: order, folders: .keep, usage: usage, launches: launches,
                                            lastLaunched: last, names: names)
            await MainActor.run {
                guard generation == self.sortGeneration else { return }
                // The layout changed while sorting (a drop, a new app): sort again.
                guard Set(self.pages.flatMap { $0 }.map(\.id)) == Set(entries.map(\.id)) else {
                    self.autoSort(by: order, names: names)
                    return
                }
                withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                    self.commit(LayoutMath.chunk(sorted, capacity: capacity))
                }
            }
        }
    }

    nonisolated static func usage(for ids: [String]) -> [String: AppCatalog.Usage] {
        var u: [String: AppCatalog.Usage] = [:]
        for id in ids { u[id] = AppCatalog.usage(for: id) }
        return u
    }

    nonisolated static func sorted(_ entries: [Entry], by order: ArrangeOrder, folders: FolderPlacement,
                                   usage: [String: AppCatalog.Usage], launches: [String: Int],
                                   lastLaunched: [String: Date], names: [String: String]) -> [Entry] {
        func title(_ e: Entry) -> String {
            switch e {
            case .app(let id): names[id] ?? URL(fileURLWithPath: id).deletingPathExtension().lastPathComponent
            case .folder(let f): f.name
            }
        }
        func key(_ e: Entry) -> (Double, String) {
            let ids = e.appIDs
            switch order {
            case .name:
                return (0, title(e))
            case .dateAdded:
                let d = ids.compactMap { usage[$0]?.added }.max() ?? .distantPast
                return (-d.timeIntervalSince1970, title(e))
            case .lastOpened:
                let d = ids.compactMap { id in [usage[id]?.lastUsed, lastLaunched[id]].compactMap { $0 }.max() }.max() ?? .distantPast
                return (-d.timeIntervalSince1970, title(e))
            case .mostUsed:
                let n = ids.map { (usage[$0]?.useCount ?? 0) + (launches[$0] ?? 0) }.reduce(0, +)
                return (-Double(n), title(e))
            }
        }
        let keyed = entries.map { ($0, key($0)) }
        let sorted = keyed.sorted { a, b in
            if a.1.0 != b.1.0 { return a.1.0 < b.1.0 }
            return a.1.1.localizedStandardCompare(b.1.1) == .orderedAscending
        }.map(\.0)
        switch folders {
        case .first: return sorted.filter(\.isFolder) + sorted.filter { !$0.isFolder }
        case .last: return sorted.filter { !$0.isFolder } + sorted.filter(\.isFolder)
        case .keep, .ungroup: return sorted
        }
    }

    var canUndo: Bool { undoPages != nil }

    func undo() {
        guard let previous = undoPages else { return }
        undoPages = nil
        commit(previous)
    }

    private func rememberForUndo() { undoPages = pages }
}

extension JSONEncoder {
    static var orbit: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

extension JSONDecoder {
    static var orbit: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}

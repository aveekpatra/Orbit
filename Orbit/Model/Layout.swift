import Foundation

struct Folder: Codable, Hashable, Identifiable {
    var id: String
    var name: String
    var apps: [String]

    init(id: String = "folder:" + UUID().uuidString, name: String, apps: [String]) {
        self.id = id
        self.name = name
        self.apps = apps
    }
}

/// One slot of the top-level grid: an app (by id, its resolved path) or a folder.
enum Entry: Hashable, Identifiable, Codable {
    case app(String)
    case folder(Folder)

    var id: String {
        switch self {
        case .app(let id): id
        case .folder(let folder): folder.id
        }
    }

    var appIDs: [String] {
        switch self {
        case .app(let id): [id]
        case .folder(let folder): folder.apps
        }
    }

    var folder: Folder? {
        if case .folder(let f) = self { return f }
        return nil
    }

    var isFolder: Bool { folder != nil }

    private enum CodingKeys: String, CodingKey { case app, folder }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let id = try c.decodeIfPresent(String.self, forKey: .app) {
            self = .app(id)
        } else {
            self = .folder(try c.decode(Folder.self, forKey: .folder))
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .app(let id): try c.encode(id, forKey: .app)
        case .folder(let f): try c.encode(f, forKey: .folder)
        }
    }
}

/// Pure functions over pages of entries. Pages are explicit: each holds at most `capacity`
/// entries, and an insert into a full page pushes its last entry onto the next page.
enum LayoutMath {
    static func removing(_ ids: Set<String>, from pages: [[Entry]]) -> [[Entry]] {
        guard !ids.isEmpty else { return pages }
        return pages.map { page in
            page.compactMap { entry -> Entry? in
                if ids.contains(entry.id) { return nil }
                if case .folder(var f) = entry, f.apps.contains(where: ids.contains) {
                    f.apps.removeAll(where: ids.contains)
                    return .folder(f)
                }
                return entry
            }
        }
    }

    static func inserting(_ entries: [Entry], into pages: [[Entry]], page: Int, index: Int, capacity: Int) -> [[Entry]] {
        var pages = pages
        let page = max(0, page)
        while pages.count <= page { pages.append([]) }
        let i = index.clamped(0...pages[page].count)
        pages[page].insert(contentsOf: entries, at: i)
        return cascade(pages, capacity: capacity)
    }

    static func cascade(_ pages: [[Entry]], capacity: Int) -> [[Entry]] {
        guard capacity > 0 else { return pages }
        var pages = pages
        var p = 0
        while p < pages.count {
            if pages[p].count > capacity {
                let overflow = Array(pages[p][capacity...])
                pages[p].removeSubrange(capacity...)
                if p + 1 == pages.count { pages.append([]) }
                pages[p + 1].insert(contentsOf: overflow, at: 0)
            }
            p += 1
        }
        return pages
    }

    /// Dissolves folders left with one app, drops empty folders and pages, re-flows overflow.
    static func normalized(_ pages: [[Entry]], capacity: Int) -> [[Entry]] {
        var out = pages.map { page in
            page.compactMap { entry -> Entry? in
                guard case .folder(let f) = entry else { return entry }
                if f.apps.isEmpty { return nil }
                if f.apps.count == 1 { return .app(f.apps[0]) }
                return entry
            }
        }
        out = cascade(out, capacity: capacity)
        out.removeAll { $0.isEmpty }
        return out.isEmpty ? [[]] : out
    }

    static func chunk(_ entries: [Entry], capacity: Int) -> [[Entry]] {
        guard capacity > 0, !entries.isEmpty else { return [entries] }
        return stride(from: 0, to: entries.count, by: capacity).map {
            Array(entries[$0..<min($0 + capacity, entries.count)])
        }
    }

    static func locate(_ id: String, in pages: [[Entry]]) -> (page: Int, index: Int)? {
        for (p, page) in pages.enumerated() {
            if let i = page.firstIndex(where: { $0.id == id }) { return (p, i) }
        }
        return nil
    }

    /// The folder that holds an app, if any.
    static func folder(containing appID: String, in pages: [[Entry]]) -> Folder? {
        for page in pages {
            for entry in page {
                if case .folder(let f) = entry, f.apps.contains(appID) { return f }
            }
        }
        return nil
    }

    static func allAppIDs(_ pages: [[Entry]]) -> [String] {
        pages.flatMap { $0.flatMap(\.appIDs) }
    }

    static func updatingFolder(_ id: String, in pages: [[Entry]], _ change: (inout Folder) -> Void) -> [[Entry]] {
        pages.map { page in
            page.map { entry in
                guard case .folder(var f) = entry, f.id == id else { return entry }
                change(&f)
                return .folder(f)
            }
        }
    }
}

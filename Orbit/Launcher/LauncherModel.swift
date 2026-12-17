import AppKit
import Observation
import SwiftUI

enum FocusField: Hashable {
    case search, rename, folderTitle
}

struct Placed: Identifiable, Equatable {
    let entry: Entry
    let page: Int
    let slot: Int
    var id: String { entry.id }
}

struct Confirmation: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var confirmTitle: String
    var destructive: Bool
    var iconAppID: String?
    var option: String?
    var optionValue = true
    var action: (Bool) -> Void
}

/// Everything the launcher shows and every interaction with it: paging, search, selection,
/// drag and drop, folders, renaming. The views only draw this state.
@MainActor
@Observable
final class LauncherModel {
    let store: LayoutStore
    let catalog: AppCatalog
    let icons: IconStore
    let prefs: Preferences
    @ObservationIgnored weak var controller: LauncherController?

    // MARK: Drawn state

    var geometry = GridGeometry()
    var presentation: CGFloat = 0
    var backgroundImage: CGImage?
    var pageOffset: CGFloat = 0
    var scrollY: CGFloat = 0

    var query = "" { didSet { if query != oldValue { queryChanged() } } }
    private(set) var results: [String] = []

    var keyboardSelection: String?
    var selection: Set<String> = []
    var pressedID: String?
    var editMode = false
    var optionHeld = false

    private(set) var draggedIDs: Set<String> = []
    private(set) var dragEntries: [Entry] = []
    var dragLocation: CGPoint = .zero
    var dragScale: CGFloat = 1
    var dragOpacity: CGFloat = 1
    private(set) var dragPreview: [[Entry]]?
    private(set) var folderPreview: [String]?
    private(set) var mergeTarget: String?

    private(set) var openFolderID: String?
    private(set) var folderIsOpen = false
    var folderProgress: CGFloat = 0
    var folderPageOffset: CGFloat = 0
    private(set) var folderSourceRect: CGRect = .zero
    var folderTitle = ""

    private(set) var renamingID: String?
    var renameText = ""

    var confirmation: Confirmation?
    var rubberBand: CGRect?

    private(set) var focusRequest: FocusField? = .search
    private(set) var focusToken = 0
    var currentFocus: FocusField?

    // MARK: Machinery

    @ObservationIgnored private(set) var pager: Pager!
    @ObservationIgnored private(set) var folderPager: Pager!
    @ObservationIgnored private(set) var scroller: Scroller!
    @ObservationIgnored private var folderAnimator: SpringAnimator!
    @ObservationIgnored fileprivate var pointer: PointerMode = .idle
    @ObservationIgnored private var drag: DragContext?
    @ObservationIgnored private var landing = false
    @ObservationIgnored private var longPressWork: DispatchWorkItem?
    @ObservationIgnored private var dwellWork: DispatchWorkItem?
    @ObservationIgnored private var edgeWork: DispatchWorkItem?
    @ObservationIgnored private var edgeDirection = 0
    @ObservationIgnored private var autoScrollTimer: Timer?
    @ObservationIgnored private var pageBeforeSearch = 0
    @ObservationIgnored private var folderAppCount = 0

    fileprivate enum PointerMode {
        case idle
        case press(Hit, origin: CGPoint)
        case dragging
        case pan(origin: CGPoint, moved: Bool)
        case folderPan(origin: CGPoint, moved: Bool)
        case band(origin: CGPoint, base: Set<String>)
        case dot(Int)
        case closeFolder
        case badge(Hit)
        case search
    }

    struct Hit {
        let entry: Entry
        let page: Int
        let slot: Int
        let inFolder: Bool
        let iconCenter: CGPoint
    }

    private enum Target: Equatable {
        case slot(page: Int, index: Int)
        case merge(String)
        case folderSlot(Int)
    }

    private enum DragSource: Equatable {
        case grid
        case folder(String)
    }

    private struct DragContext {
        var source: DragSource
        var grabOffset: CGPoint
        var basePages: [[Entry]] = []
        var folderBase: [String] = []
        var inFolder: Bool
        var target: Target?
        var lastSlot: Target?
        var pending: Target?
        var pointer: CGPoint
        var originSlot: Target?
    }

    init(store: LayoutStore, catalog: AppCatalog, icons: IconStore, prefs: Preferences) {
        self.store = store
        self.catalog = catalog
        self.icons = icons
        self.prefs = prefs
        pager = Pager { [weak self] v in self?.pageOffset = v }
        pager.pageCount = { [weak self] in self?.displayPages.count ?? 1 }
        folderPager = Pager { [weak self] v in self?.folderPageOffset = v }
        folderPager.pageCount = { [weak self] in self?.folderGeometry.pages ?? 1 }
        scroller = Scroller { [weak self] v in self?.scrollY = v }
        scroller.maxOffset = { [weak self] in
            guard let self else { return 0 }
            return self.geometry.maxScroll(count: self.displayPages.first?.count ?? 0)
        }
        folderAnimator = SpringAnimator(value: 0, epsilon: 0.001) { [weak self] v in self?.folderProgress = v }
        store.onChange = { [weak self] in self?.scheduleAutoSort() }
    }

    // MARK: Sort mode

    @ObservationIgnored private var sortWork: DispatchWorkItem?
    @ObservationIgnored private var sortAfterDrag = false

    var isSorted: Bool { prefs.sortMode != .manual }

    /// Keeps the layout sorted while a sort mode is on. Waits for a drag to finish.
    func scheduleAutoSort(delay: Double = 0.25) {
        guard let order = prefs.sortMode.order else { return }
        if isDragging { sortAfterDrag = true; return }
        sortWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.isDragging else { self?.sortAfterDrag = true; return }
            var names: [String: String] = [:]
            for id in LayoutMath.allAppIDs(self.store.pages) { names[id] = self.name(for: id) }
            self.store.autoSort(by: order, names: names)
        }
        sortWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    // MARK: Derived

    var isSearching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }
    var jiggling: Bool { (editMode || optionHeld) && !isSearching }
    var isDragging: Bool { !draggedIDs.isEmpty }
    private var dragCapacity: Int { geometry.continuous ? Int.max : geometry.capacity }

    /// The store's pages as this view mode sees them (one long page when continuous).
    private var workingPages: [[Entry]] {
        geometry.continuous ? [store.pages.flatMap { $0 }] : store.pages
    }

    var displayPages: [[Entry]] {
        if isSearching {
            let entries = results.map(Entry.app)
            return geometry.continuous ? [entries] : LayoutMath.chunk(entries, capacity: geometry.capacity)
        }
        return dragPreview ?? workingPages
    }

    var placedItems: [Placed] {
        var out: [Placed] = []
        for (p, page) in displayPages.enumerated() {
            for (s, entry) in page.enumerated() { out.append(Placed(entry: entry, page: p, slot: s)) }
        }
        return out
    }

    var dotCount: Int {
        max(displayPages.count, isDragging ? pager.targetPage + 1 : 0)
    }

    var openFolder: Folder? {
        guard let id = openFolderID else { return nil }
        for page in dragPreview ?? store.pages {
            for entry in page where entry.id == id { return entry.folder }
        }
        return nil
    }

    var folderApps: [String] { folderPreview ?? openFolder?.apps ?? [] }

    var folderGeometry: FolderGeometry {
        FolderGeometry.make(count: max(folderAppCount, 1), main: geometry)
    }

    func name(for id: String) -> String {
        if let alias = store.aliases[id] { return alias }
        if let app = catalog.apps[id] { return app.name }
        return URL(fileURLWithPath: id).deletingPathExtension().lastPathComponent
    }

    func title(for entry: Entry) -> String {
        switch entry {
        case .app(let id): name(for: id)
        case .folder(let f): f.name
        }
    }

    func isRemovable(_ entry: Entry) -> Bool {
        if case .app(let id) = entry { return catalog.apps[id]?.isRemovable ?? false }
        return false
    }

    // MARK: Lifecycle

    func updateGeometry(bounds: CGSize, safeTop: CGFloat, scale: CGFloat) {
        let inputs = GridGeometry.Inputs(bounds: bounds, safeTop: safeTop, columns: prefs.columns, rows: prefs.rows,
                                         iconScale: CGFloat(prefs.iconScale), showLabels: prefs.showLabels,
                                         windowMode: prefs.presentationStyle == .window,
                                         continuous: prefs.scrollStyle == .continuous)
        let g = GridGeometry.make(inputs)
        if g != geometry { geometry = g }
        store.setCapacity(prefs.columns * prefs.rows)
        pager.pageWidth = g.pageWidth
        scroller.viewport = g.container.height
        icons.update(apps: Array(catalog.apps.values), pointSize: g.iconSize, scale: scale)
    }

    func willShow() {
        resetTransientState()
        if query != "" { query = "" }
        if prefs.reopenPosition == .firstPage {
            pager.set(page: 0)
            scroller.set(0)
        } else {
            pager.set(page: pager.targetPage)
            scroller.set(scroller.value)
        }
        requestFocus(.search)
    }

    func didHide() {
        resetTransientState()
        if query != "" { query = "" }
        // Usage-based sorts follow what was just opened.
        if prefs.sortMode == .mostUsed || prefs.sortMode == .lastOpened { scheduleAutoSort(delay: 0.5) }
    }

    private func resetTransientState() {
        if isDragging { finishDrag() }
        cancelTimers()
        pointer = .idle
        selection = []
        keyboardSelection = nil
        pressedID = nil
        editMode = false
        optionHeld = false
        rubberBand = nil
        confirmation = nil
        renamingID = nil
        closeFolder(animated: false)
    }

    private func cancelTimers() {
        longPressWork?.cancel()
        dwellWork?.cancel()
        edgeWork?.cancel()
        edgeDirection = 0
        autoScrollTimer?.invalidate()
        autoScrollTimer = nil
    }

    func requestFocus(_ field: FocusField?) {
        focusRequest = field
        focusToken += 1
    }

    // MARK: Search

    private func queryChanged() {
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty {
            results = []
            keyboardSelection = nil
            pager.set(page: min(pageBeforeSearch, max(0, workingPages.count - 1)))
            scroller.set(0)
            return
        }
        if results.isEmpty, !isDragging { pageBeforeSearch = pager.targetPage }
        if folderIsOpen { closeFolder(animated: true) }
        editMode = false
        selection = []
        var ids = LayoutMath.allAppIDs(store.pages)
        if prefs.searchIncludesHidden { ids += store.hidden.sorted() }
        var scored: [(String, Int, String)] = []
        for id in ids {
            let display = name(for: id)
            var best = FuzzySearch.score(q, display)
            if let original = catalog.apps[id]?.name, original != display, let s = FuzzySearch.score(q, original) {
                best = max(best ?? 0, s - 5)
            }
            if let s = best { scored.append((id, s, display)) }
        }
        scored.sort { a, b in a.1 == b.1 ? a.2.localizedStandardCompare(b.2) == .orderedAscending : a.1 > b.1 }
        results = scored.map(\.0)
        keyboardSelection = results.first
        pager.set(page: 0)
        scroller.set(0)
    }

    // MARK: Hit testing

    func gridHit(_ p: CGPoint) -> Hit? {
        let g = geometry
        guard g.container.contains(p) else { return nil }
        let pages = displayPages
        guard !pages.isEmpty else { return nil }
        let c = g.contentPoint(p, pageOffset: pageOffset, scrollY: scrollY)
        let page = g.continuous ? 0 : Int((c.x / g.pageWidth).rounded(.down)).clamped(0...(pages.count - 1))
        let local = CGPoint(x: c.x - (g.continuous ? 0 : CGFloat(page) * g.pageWidth), y: c.y)
        let slot = g.slot(atLocal: local)
        guard slot < pages[page].count else { return nil }
        let icon = g.iconCenter(page: 0, slot: slot)
        let rect = CGRect(x: icon.x - g.iconSize / 2 - 10, y: icon.y - g.iconSize / 2 - 8,
                          width: g.iconSize + 20, height: g.blockHeight + 14)
        guard rect.contains(local) else { return nil }
        let window = g.windowPoint(g.iconCenter(page: page, slot: slot), pageOffset: pageOffset, scrollY: scrollY)
        return Hit(entry: pages[page][slot], page: page, slot: slot, inFolder: false, iconCenter: window)
    }

    func folderHit(_ p: CGPoint) -> Hit? {
        let fg = folderGeometry
        guard fg.panel.contains(p) else { return nil }
        let apps = folderApps
        let local = CGPoint(x: p.x - fg.panel.minX + folderPageOffset * fg.panel.width, y: p.y - fg.panel.minY)
        let page = Int((local.x / fg.panel.width).rounded(.down)).clamped(0...(max(fg.pages - 1, 0)))
        let pl = CGPoint(x: local.x - CGFloat(page) * fg.panel.width, y: local.y)
        let slotInPage = fg.slot(atLocal: pl)
        let index = page * fg.capacity + slotInPage
        guard index < apps.count else { return nil }
        var icon = fg.cellCenter(page: 0, slot: slotInPage)
        icon.y += geometry.iconOffsetY
        let rect = CGRect(x: icon.x - geometry.iconSize / 2 - 10, y: icon.y - geometry.iconSize / 2 - 8,
                          width: geometry.iconSize + 20, height: geometry.blockHeight + 14)
        guard rect.contains(pl) else { return nil }
        let window = folderIconCenter(index: index)
        return Hit(entry: .app(apps[index]), page: page, slot: index, inFolder: true, iconCenter: window)
    }

    func folderIconCenter(index: Int) -> CGPoint {
        let fg = folderGeometry
        let page = index / max(fg.capacity, 1)
        var c = fg.cellCenter(page: page, slot: index % max(fg.capacity, 1))
        c.y += geometry.iconOffsetY
        return CGPoint(x: fg.panel.minX + c.x - folderPageOffset * fg.panel.width, y: fg.panel.minY + c.y)
    }

    /// Window-space center of an entry's icon in the grid, if it is laid out.
    func iconCenter(of id: String) -> CGPoint? {
        let pages = displayPages
        guard let loc = LayoutMath.locate(id, in: pages) else { return nil }
        return geometry.windowPoint(geometry.iconCenter(page: loc.page, slot: loc.index), pageOffset: pageOffset, scrollY: scrollY)
    }

    var folderPlateScale: CGFloat { 0.82 }

    private func deleteBadgeRect(for hit: Hit) -> CGRect {
        let s = geometry.iconSize
        let center = CGPoint(x: hit.iconCenter.x - s * 0.36, y: hit.iconCenter.y - s * 0.36)
        return CGRect(center: center, size: CGSize(width: 30, height: 30))
    }

    // MARK: Mouse

    /// Points where a text field (or the confirmation card) should get the click.
    func isTextInput(at p: CGPoint) -> Bool {
        if confirmation != nil { return true }
        let g = geometry
        if !folderIsOpen, g.searchRect.contains(p), !g.searchMenuRect.insetBy(dx: -4, dy: -4).contains(p) { return true }
        if folderIsOpen, CGRect(center: folderGeometry.titleCenter, size: CGSize(width: 440, height: 46)).contains(p) { return true }
        if let id = renamingID {
            let center: CGPoint?
            if folderIsOpen, let i = folderApps.firstIndex(of: id) { center = folderIconCenter(index: i) } else { center = iconCenter(of: id) }
            if let c = center {
                let y = c.y + g.iconSize / 2 + g.labelGap + g.labelHeight / 2
                if CGRect(center: CGPoint(x: c.x, y: y), size: CGSize(width: g.cell.width, height: g.labelHeight + 12)).contains(p) { return true }
            }
        }
        return false
    }

    func mouseDown(_ p: CGPoint, event: NSEvent) {
        if landing { finishDrag() }
        pointer = .idle
        if renamingID != nil { commitRename() }
        if currentFocus == .folderTitle { commitFolderTitle(); requestFocus(.search) }

        if folderIsOpen {
            let fg = folderGeometry
            if fg.panel.contains(p) {
                if let hit = folderHit(p) {
                    if jiggling, isRemovable(hit.entry), deleteBadgeRect(for: hit).contains(p) {
                        pointer = .badge(hit)
                        return
                    }
                    press(hit, at: p)
                } else {
                    folderPager.beginDrag()
                    pointer = .folderPan(origin: p, moved: false)
                }
            } else {
                pointer = .closeFolder
            }
            return
        }

        let g = geometry
        if g.searchMenuRect.insetBy(dx: -4, dy: -4).contains(p) {
            let r = g.searchMenuRect
            controller?.popUp(backgroundMenu(), at: CGPoint(x: r.minX + 4, y: r.maxY + 6))
            return
        }
        if g.searchRect.insetBy(dx: -6, dy: -6).contains(p) {
            requestFocus(.search)
            pointer = .search
            return
        }
        if let dot = g.dotIndex(at: p, count: dotCount) {
            pointer = .dot(dot)
            return
        }
        if let hit = gridHit(p) {
            if jiggling, isRemovable(hit.entry), deleteBadgeRect(for: hit).contains(p) {
                pointer = .badge(hit)
                return
            }
            press(hit, at: p)
            return
        }
        if event.modifierFlags.contains(.command), !isSearching {
            pointer = .band(origin: p, base: selection)
            return
        }
        if !g.continuous { pager.beginDrag() }
        pointer = .pan(origin: p, moved: false)
    }

    private func press(_ hit: Hit, at p: CGPoint) {
        pressedID = hit.entry.id
        pointer = .press(hit, origin: p)
        longPressWork?.cancel()
        guard !isSearching else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self, case .press = self.pointer else { return }
            self.pressedID = nil
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { self.editMode = true }
        }
        longPressWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6, execute: work)
    }

    func mouseDragged(_ p: CGPoint, event: NSEvent) {
        switch pointer {
        case .press(let hit, let origin):
            guard p.distance(to: origin) > 5 else { return }
            longPressWork?.cancel()
            pressedID = nil
            if isSearching { pointer = .idle; return }
            beginDrag(hit, pointer: p)
            pointer = .dragging
        case .dragging:
            dragMoved(p)
        case .pan(let origin, _):
            if !geometry.continuous { pager.drag(translation: p.x - origin.x, time: event.timestamp) }
            if p.distance(to: origin) > 4 { pointer = .pan(origin: origin, moved: true) }
        case .folderPan(let origin, _):
            folderPager.drag(translation: p.x - origin.x, time: event.timestamp)
            if p.distance(to: origin) > 4 { pointer = .folderPan(origin: origin, moved: true) }
        case .band(let origin, let base):
            let rect = CGRect(x: min(origin.x, p.x), y: min(origin.y, p.y), width: abs(p.x - origin.x), height: abs(p.y - origin.y))
            rubberBand = rect
            selection = base.union(ids(intersecting: rect))
        default:
            break
        }
    }

    func mouseUp(_ p: CGPoint, event: NSEvent) {
        longPressWork?.cancel()
        let mode = pointer
        pointer = .idle
        switch mode {
        case .press(let hit, _):
            pressedID = nil
            if event.modifierFlags.contains(.command), !hit.inFolder, !isSearching {
                if selection.contains(hit.entry.id) { selection.remove(hit.entry.id) } else { selection.insert(hit.entry.id) }
                return
            }
            if editMode, !hit.entry.isFolder { return }
            selection = []
            activate(hit)
        case .dragging:
            dragEnded(p)
        case .pan(_, let moved):
            if !geometry.continuous { pager.endDrag(time: event.timestamp) }
            if !moved { emptyClick() }
        case .folderPan(_, let moved):
            folderPager.endDrag(time: event.timestamp)
            if !moved, editMode { exitEditMode() }
        case .band:
            rubberBand = nil
        case .dot(let i):
            pager.go(to: i)
        case .closeFolder:
            closeFolder(animated: true)
        case .badge(let hit):
            if deleteBadgeRect(for: hit).insetBy(dx: -6, dy: -6).contains(p), case .app(let id) = hit.entry {
                requestUninstall(id)
            }
        case .search, .idle:
            break
        }
    }

    /// Clicking empty space never closes Orbit (Escape, the shortcut or opening an app do).
    private func emptyClick() {
        if editMode { exitEditMode(); return }
        if !selection.isEmpty { selection = []; return }
        keyboardSelection = nil
    }

    func exitEditMode() {
        withAnimation(.easeOut(duration: 0.2)) { editMode = false }
    }

    func scrollWheel(_ e: NSEvent, at p: CGPoint) {
        if confirmation != nil || isDragging && pointer.isDragging { return }
        if folderIsOpen {
            if folderGeometry.pages > 1 { folderPager.scroll(e) }
            return
        }
        if geometry.continuous { scroller.scroll(e) } else { pager.scroll(e) }
    }

    func otherMouseDown(_ e: NSEvent) {
        // Mouse side buttons turn pages.
        guard !geometry.continuous, !folderIsOpen else { return }
        if e.buttonNumber == 3 { pager.go(to: pager.targetPage - 1) }
        if e.buttonNumber == 4 { pager.go(to: pager.targetPage + 1) }
    }

    private func ids(intersecting rect: CGRect) -> Set<String> {
        let g = geometry
        var out = Set<String>()
        for item in placedItems {
            let c = g.windowPoint(g.iconCenter(page: item.page, slot: item.slot), pageOffset: pageOffset, scrollY: scrollY)
            let r = CGRect(center: c, size: CGSize(width: g.iconSize, height: g.iconSize))
            if r.intersects(rect) { out.insert(item.entry.id) }
        }
        return out
    }

    // MARK: Opening things

    func activate(_ hit: Hit) {
        switch hit.entry {
        case .app(let id): launch(id)
        case .folder(let f):
            let size = geometry.iconSize * folderPlateScale
            openFolder(f.id, from: CGRect(center: hit.iconCenter, size: CGSize(width: size, height: size)))
        }
    }

    func launch(_ id: String) {
        guard let app = catalog.apps[id] else { return }
        store.recordLaunch(id)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: app.url, configuration: config) { _, error in
            guard let error else { return }
            DispatchQueue.main.async {
                let alert = NSAlert(error: error)
                alert.runModal()
            }
        }
        controller?.hide(reason: .launch)
    }

    func openFolder(_ id: String, from rect: CGRect, selectFirst: Bool = false) {
        guard let folder = (store.pages.lazy.flatMap { $0 }.first { $0.id == id })?.folder else { return }
        openFolderID = id
        folderIsOpen = true
        folderAppCount = folder.apps.count
        folderTitle = folder.name
        folderSourceRect = rect
        folderPager.pageWidth = folderGeometry.panel.width
        folderPager.set(page: 0)
        keyboardSelection = selectFirst ? folder.apps.first : nil
        folderAnimator.animate(to: 1, response: 0.42, damping: 0.84)
    }

    func closeFolder(animated: Bool) {
        guard let id = openFolderID else { return }
        commitFolderTitle()
        if currentFocus == .folderTitle { requestFocus(.search) }
        folderIsOpen = false
        if let c = iconCenter(of: id) {
            let size = geometry.iconSize * folderPlateScale
            folderSourceRect = CGRect(center: c, size: CGSize(width: size, height: size))
        }
        if keyboardSelection.map({ id -> Bool in folderApps.contains(id) }) == true { keyboardSelection = id }
        if animated {
            folderAnimator.animate(to: 0, response: 0.34, damping: 1) { [weak self] in
                guard let self, !self.folderIsOpen else { return }
                self.openFolderID = nil
            }
        } else {
            folderAnimator.set(0)
            openFolderID = nil
        }
    }

    func commitFolderTitle() {
        guard let id = openFolderID, let folder = openFolder else { return }
        let trimmed = folderTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            folderTitle = folder.name
        } else if trimmed != folder.name {
            store.renameFolder(id, to: trimmed)
        }
    }

    // MARK: Drag and drop

    private func beginDrag(_ hit: Hit, pointer p: CGPoint) {
        let entries: [Entry]
        if !hit.inFolder, selection.contains(hit.entry.id), selection.count > 1 {
            let ordered = workingPages.flatMap { $0 }.filter { selection.contains($0.id) && $0.id != hit.entry.id }
            entries = [hit.entry] + ordered
        } else {
            entries = [hit.entry]
        }
        let ids = Set(entries.map(\.id))
        dragEntries = entries
        draggedIDs = ids
        dragOpacity = 1
        dragScale = 1
        let grab = hit.iconCenter - p
        dragLocation = p + grab
        withAnimation(.spring(response: 0.26, dampingFraction: 0.72)) { dragScale = 1.12 }

        if hit.inFolder, let folder = openFolder {
            let base = folder.apps.filter { !ids.contains($0) }
            folderPreview = folder.apps
            drag = DragContext(source: .folder(folder.id), grabOffset: grab, folderBase: base, inFolder: true,
                               target: .folderSlot(hit.slot), pointer: p, originSlot: .folderSlot(hit.slot))
        } else {
            let working = workingPages
            let base = LayoutMath.removing(ids, from: working)
            let index = working[hit.page][..<hit.slot].filter { !ids.contains($0.id) }.count
            let start = Target.slot(page: hit.page, index: index)
            withAnimation(Self.reflow) {
                dragPreview = LayoutMath.inserting(entries, into: base, page: hit.page, index: index, capacity: dragCapacity)
            }
            drag = DragContext(source: .grid, grabOffset: grab, basePages: base, inFolder: false,
                               target: start, lastSlot: start, pointer: p, originSlot: start)
            pager.allowsExtraPage = !geometry.continuous
        }
    }

    static let reflow = Animation.spring(response: 0.36, dampingFraction: 0.84)

    private func dragMoved(_ p: CGPoint) {
        guard var d = drag else { return }
        d.pointer = p
        dragLocation = p + d.grabOffset
        drag = d

        if d.inFolder {
            let fg = folderGeometry
            if !fg.panel.insetBy(dx: -28, dy: -28).contains(p) {
                leaveFolder()
                return
            }
            let local = CGPoint(x: p.x - fg.panel.minX, y: p.y - fg.panel.minY)
            let page = folderPager.targetPage
            let index = min(page * fg.capacity + fg.slot(atLocal: local), d.folderBase.count)
            consider(.folderSlot(index), dwell: 0.08)
            folderEdgePaging(p)
            return
        }

        handleEdgeScrolling(p)
        consider(gridCandidate(p), dwell: nil)
    }

    private func consider(_ candidate: Target, dwell: Double?) {
        guard var d = drag else { return }
        if candidate == d.target {
            d.pending = nil
            dwellWork?.cancel()
            drag = d
            return
        }
        if case .merge = d.target, candidate != d.target {
            // Leaving a merge target: drop the highlight now, fall back to the last real slot.
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { mergeTarget = nil }
            d.target = d.lastSlot
        }
        guard candidate != d.pending else { drag = d; return }
        d.pending = candidate
        drag = d
        let delay: Double
        if let dwell { delay = dwell } else if case .merge = candidate { delay = 0.3 } else { delay = 0.07 }
        dwellWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.drag?.pending == candidate else { return }
            self.apply(candidate)
        }
        dwellWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func gridCandidate(_ p: CGPoint) -> Target {
        let g = geometry
        guard let d = drag else { return .slot(page: 0, index: 0) }
        let preview = dragPreview ?? d.basePages
        let page = g.continuous ? 0 : pager.targetPage
        let local: CGPoint
        if g.continuous {
            local = g.contentPoint(p, pageOffset: 0, scrollY: scrollY)
        } else {
            local = CGPoint(x: p.x - g.container.minX, y: p.y - g.container.minY)
        }
        let slot = g.slot(atLocal: local)
        let base = page < d.basePages.count ? d.basePages[page] : []
        if page < preview.count, slot < preview[page].count {
            let entry = preview[page][slot]
            // Over the dragged icon's own (empty) slot: stay put.
            if draggedIDs.contains(entry.id) { return d.target ?? d.lastSlot ?? .slot(page: page, index: min(slot, base.count)) }
            let icon = g.iconCenter(page: 0, slot: slot)
            if !dragEntries.contains(where: \.isFolder), local.distance(to: icon) < g.iconSize * 0.3 {
                return .merge(entry.id)
            }
            // A sort mode decides the order; dragging only makes folders.
            if isSorted { return d.lastSlot ?? .slot(page: page, index: base.count) }
            // Neighbours only move once the pointer passes their middle, so their middle
            // stays reachable for making a folder.
            if let i = base.firstIndex(where: { $0.id == entry.id }) {
                return .slot(page: page, index: local.x > icon.x ? i + 1 : i)
            }
            return .slot(page: page, index: min(slot, base.count))
        }
        if isSorted { return d.lastSlot ?? .slot(page: page, index: base.count) }
        return .slot(page: page, index: base.count)
    }

    private func apply(_ target: Target) {
        guard var d = drag else { return }
        switch target {
        case .slot(let page, let index):
            let preview = LayoutMath.inserting(dragEntries, into: d.basePages, page: page, index: index, capacity: dragCapacity)
            withAnimation(Self.reflow) {
                dragPreview = preview
                mergeTarget = nil
            }
            d.target = target
            d.lastSlot = target
        case .merge(let id):
            withAnimation(.spring(response: 0.3, dampingFraction: 0.66)) { mergeTarget = id }
            d.target = target
        case .folderSlot(let index):
            var apps = d.folderBase
            apps.insert(contentsOf: dragEntries.flatMap(\.appIDs), at: min(index, apps.count))
            withAnimation(Self.reflow) { folderPreview = apps }
            d.target = target
        }
        d.pending = nil
        drag = d
    }

    private func leaveFolder() {
        guard var d = drag, case .folder(let folderID) = d.source else { return }
        dwellWork?.cancel()
        let remaining = d.folderBase
        let pages = LayoutMath.updatingFolder(folderID, in: store.pages) { $0.apps = remaining }
        let working = geometry.continuous ? [pages.flatMap { $0 }] : pages
        d.basePages = working
        d.inFolder = false
        d.target = nil
        d.lastSlot = nil
        d.pending = nil
        drag = d
        folderPreview = nil
        dragPreview = working
        closeFolder(animated: true)
        pager.allowsExtraPage = !geometry.continuous
    }

    private func handleEdgeScrolling(_ p: CGPoint) {
        let g = geometry
        if g.continuous {
            let zone: CGFloat = 56
            let top = g.container.minY + zone, bottom = g.container.maxY - zone
            var speed: CGFloat = 0
            if p.y < top { speed = -min(1, (top - p.y) / zone) * 22 }
            if p.y > bottom { speed = min(1, (p.y - bottom) / zone) * 22 }
            if speed == 0 {
                autoScrollTimer?.invalidate()
                autoScrollTimer = nil
            } else if autoScrollTimer == nil {
                autoScrollTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated {
                        guard let self, let d = self.drag else { return }
                        let y = d.pointer.y
                        var s: CGFloat = 0
                        if y < top { s = -min(1, (top - y) / zone) * 22 }
                        if y > bottom { s = min(1, (y - bottom) / zone) * 22 }
                        self.scroller.nudge(by: s)
                        self.consider(self.gridCandidate(d.pointer), dwell: nil)
                    }
                }
            }
            return
        }
        let zone = max(28, min(72, g.gridOrigin.x * 0.6))
        let direction = p.x < g.container.minX + zone ? -1 : (p.x > g.container.maxX - zone ? 1 : 0)
        if direction == 0 {
            edgeWork?.cancel()
            edgeWork = nil
            edgeDirection = 0
            return
        }
        guard direction != edgeDirection || edgeWork == nil else { return }
        edgeDirection = direction
        scheduleEdgeFlip(direction, delay: 0.42)
    }

    private func scheduleEdgeFlip(_ direction: Int, delay: Double) {
        edgeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let d = self.drag, !d.inFolder, self.edgeDirection == direction else { return }
            let next = self.pager.targetPage + direction
            if next >= 0, CGFloat(next) <= self.pager.maxPage {
                self.pager.go(to: next)
                self.consider(self.gridCandidate(d.pointer), dwell: 0.12)
            }
            self.scheduleEdgeFlip(direction, delay: 0.9)
        }
        edgeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func folderEdgePaging(_ p: CGPoint) {
        let fg = folderGeometry
        guard fg.pages > 1 else { return }
        let zone: CGFloat = 30
        let direction = p.x < fg.panel.minX + zone ? -1 : (p.x > fg.panel.maxX - zone ? 1 : 0)
        guard direction != 0 else { edgeWork?.cancel(); edgeWork = nil; edgeDirection = 0; return }
        guard direction != edgeDirection || edgeWork == nil else { return }
        edgeDirection = direction
        edgeWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.edgeDirection == direction else { return }
            self.folderPager.go(to: self.folderPager.targetPage + direction)
            self.edgeWork = nil
            self.edgeDirection = 0
        }
        edgeWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    private func dragEnded(_ p: CGPoint) {
        guard var d = drag else { return }
        cancelTimers()
        if let pending = d.pending {
            switch pending {
            case .merge: break
            default: apply(pending)
            }
            d = drag ?? d
        }
        let primary = dragEntries.first?.id ?? ""

        if d.inFolder, case .folder(let folderID) = d.source {
            if let apps = folderPreview { store.setFolderApps(folderID, apps) }
            let index = (folderPreview ?? []).firstIndex(of: primary) ?? 0
            folderPreview = nil
            land(at: folderIconCenter(index: index))
            return
        }

        if case .merge(let targetID) = d.target {
            let base = geometry.continuous ? LayoutMath.chunk(d.basePages.flatMap { $0 }, capacity: geometry.capacity) : d.basePages
            let center = iconCenter(of: targetID) ?? dragLocation
            let names = catalog
            withAnimation(Self.reflow) {
                dragPreview = nil
                mergeTarget = nil
                _ = store.merge(dragEntries, into: targetID, basePages: base, name: { names.folderName(for: $0) })
            }
            land(at: center, scale: 0.32, opacity: 0)
            return
        }

        var preview = dragPreview ?? d.basePages
        if d.target == nil {
            // Dropped without settling on a slot (just left a folder): end of the current page.
            let page = geometry.continuous ? 0 : pager.targetPage
            preview = LayoutMath.inserting(dragEntries, into: d.basePages, page: page, index: Int.max, capacity: dragCapacity)
        }
        let previewPage = LayoutMath.locate(primary, in: preview)?.page ?? 0
        let committed = geometry.continuous ? LayoutMath.chunk(preview.flatMap { $0 }, capacity: geometry.capacity) : preview
        store.commit(committed)
        dragPreview = nil
        pager.allowsExtraPage = false
        if !geometry.continuous, let newPage = LayoutMath.locate(primary, in: store.pages)?.page, newPage != previewPage {
            pager.set(page: pager.targetPage - (previewPage - newPage))
        }
        land(at: iconCenter(of: primary) ?? dragLocation)
    }

    func cancelDrag() {
        guard let d = drag else { return }
        cancelTimers()
        let primary = dragEntries.first?.id ?? ""
        if d.inFolder {
            folderPreview = nil
            let index = folderApps.firstIndex(of: primary) ?? 0
            land(at: folderIconCenter(index: index))
            return
        }
        withAnimation(Self.reflow) {
            dragPreview = nil
            mergeTarget = nil
        }
        pager.allowsExtraPage = false
        if case .folder(let fid) = d.source, let c = iconCenter(of: fid) {
            land(at: c, scale: 0.32, opacity: 0)
        } else {
            land(at: iconCenter(of: primary) ?? dragLocation)
        }
    }

    private func land(at center: CGPoint, scale: CGFloat = 1, opacity: CGFloat = 1) {
        landing = true
        pointer = .idle
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86)) {
            dragLocation = center
            dragScale = scale
            dragOpacity = opacity
        } completion: { [weak self] in
            guard let self, self.landing else { return }
            self.finishDrag()
        }
    }

    private func finishDrag() {
        landing = false
        drag = nil
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            draggedIDs = []
            dragEntries = []
            dragPreview = nil
            folderPreview = nil
        }
        mergeTarget = nil
        selection = []
        pager.allowsExtraPage = false
        pager.clampIntoRange()
        scroller.clamp()
        if sortAfterDrag {
            sortAfterDrag = false
            scheduleAutoSort(delay: 0.1)
        }
    }

    // MARK: Keyboard

    /// Returns true when the key was handled here and must not reach the text field.
    func handleKey(_ e: NSEvent) -> Bool {
        if e.type == .flagsChanged {
            let option = e.modifierFlags.contains(.option) && !e.modifierFlags.contains(.command)
            if prefs.optionToDelete, option != optionHeld, !isDragging {
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { optionHeld = option }
            }
            return false
        }
        let code = Int(e.keyCode)
        let cmd = e.modifierFlags.contains(.command)

        if let c = confirmation {
            if code == 53 { confirmation = nil; return true }
            if code == 36 || code == 76 { confirmation = nil; c.action(c.optionValue); return true }
            return true
        }
        if renamingID != nil {
            if code == 53 { cancelRename(); return true }
            return false
        }
        if currentFocus == .folderTitle {
            if code == 53 {
                folderTitle = openFolder?.name ?? folderTitle
                requestFocus(.search)
                return true
            }
            if code == 36 || code == 76 {
                commitFolderTitle()
                requestFocus(.search)
                return true
            }
            return false
        }

        switch code {
        case 53: // Escape
            escape()
            return true
        case 36, 76: // Return
            activateSelection()
            return true
        case 123, 124, 125, 126:
            let dx = code == 123 ? -1 : (code == 124 ? 1 : 0)
            let dy = code == 126 ? -1 : (code == 125 ? 1 : 0)
            if cmd {
                if geometry.continuous {
                    if dy != 0 { scroller.animator.animate(to: dy < 0 ? 0 : scroller.maxOffset(), response: 0.4, damping: 1) }
                } else if folderIsOpen {
                    folderPager.go(to: folderPager.targetPage + dx)
                } else if dx != 0 {
                    pager.go(to: pager.targetPage + dx)
                } else {
                    pager.go(to: dy < 0 ? 0 : displayPages.count - 1)
                }
            } else {
                moveSelection(dx: dx, dy: dy)
            }
            return true
        case 48: // Tab
            moveSelection(dx: e.modifierFlags.contains(.shift) ? -1 : 1, dy: 0)
            return true
        default:
            break
        }
        if cmd, e.charactersIgnoringModifiers == "," {
            controller?.openSettings()
            return true
        }
        if cmd, e.charactersIgnoringModifiers == "f" {
            requestFocus(.search)
            return true
        }
        if cmd, e.charactersIgnoringModifiers == "a", query.isEmpty, !folderIsOpen {
            selection = Set(displayPages.flatMap { $0 }.map(\.id))
            return true
        }
        if !cmd, currentFocus != .search { requestFocus(.search) }
        return false
    }

    private func escape() {
        if isDragging { cancelDrag(); return }
        if rubberBand != nil { rubberBand = nil; pointer = .idle; return }
        if folderIsOpen { closeFolder(animated: true); return }
        if isSearching { query = ""; return }
        if editMode { exitEditMode(); return }
        if !selection.isEmpty { selection = []; return }
        controller?.hide()
    }

    func activateSelection() {
        if folderIsOpen {
            if let id = keyboardSelection, folderApps.contains(id) { launch(id) }
            return
        }
        guard let id = keyboardSelection ?? (isSearching ? results.first : nil) else { return }
        let pages = displayPages
        guard let loc = LayoutMath.locate(id, in: pages) else { return }
        let entry = pages[loc.page][loc.index]
        switch entry {
        case .app(let appID): launch(appID)
        case .folder(let f):
            let center = geometry.windowPoint(geometry.iconCenter(page: loc.page, slot: loc.index), pageOffset: pageOffset, scrollY: scrollY)
            let size = geometry.iconSize * folderPlateScale
            openFolder(f.id, from: CGRect(center: center, size: CGSize(width: size, height: size)), selectFirst: true)
        }
    }

    private func moveSelection(dx: Int, dy: Int) {
        if folderIsOpen {
            moveFolderSelection(dx: dx, dy: dy)
            return
        }
        let pages = displayPages
        guard pages.contains(where: { !$0.isEmpty }) else { return }
        let cols = geometry.columns
        guard let current = keyboardSelection, let loc = LayoutMath.locate(current, in: pages) else {
            let page = geometry.continuous ? 0 : min(pager.targetPage, pages.count - 1)
            if let first = pages[page].first ?? pages.first(where: { !$0.isEmpty })?.first { keyboardSelection = first.id }
            return
        }
        var page = loc.page, index = loc.index
        if dx != 0 {
            index += dx
            if index >= pages[page].count {
                if page + 1 < pages.count { page += 1; index = 0 } else { index = pages[page].count - 1 }
            } else if index < 0 {
                if page > 0 { page -= 1; index = pages[page].count - 1 } else { index = 0 }
            }
        }
        if dy != 0 {
            let next = index + dy * cols
            if next >= 0, next < pages[page].count {
                index = next
            } else if dy > 0, index / cols < (pages[page].count - 1) / cols {
                index = pages[page].count - 1
            }
        }
        keyboardSelection = pages[page][index].id
        reveal(page: page, index: index)
    }

    private func moveFolderSelection(dx: Int, dy: Int) {
        let apps = folderApps
        guard !apps.isEmpty else { return }
        let fg = folderGeometry
        guard let current = keyboardSelection, let i = apps.firstIndex(of: current) else {
            keyboardSelection = apps[min(folderPager.targetPage * fg.capacity, apps.count - 1)]
            return
        }
        var next = i + dx + dy * fg.columns
        if dy != 0, next < 0 || next >= apps.count { next = i }
        next = next.clamped(0...(apps.count - 1))
        keyboardSelection = apps[next]
        let page = next / fg.capacity
        if page != folderPager.targetPage { folderPager.go(to: page) }
    }

    private func reveal(page: Int, index: Int) {
        let g = geometry
        if g.continuous {
            let c = g.cellCenter(page: 0, slot: index)
            scroller.scrollToReveal(top: c.y - g.cell.height / 2, bottom: c.y + g.cell.height / 2)
        } else if page != pager.targetPage {
            pager.go(to: page)
        }
    }

    // MARK: Renaming

    func beginRename(_ id: String) {
        renamingID = id
        if let folder = (store.pages.lazy.flatMap { $0 }.first { $0.id == id })?.folder {
            renameText = folder.name
        } else {
            renameText = name(for: id)
        }
        requestFocus(.rename)
    }

    func commitRename() {
        guard let id = renamingID else { return }
        renamingID = nil
        if id.hasPrefix("folder:") {
            store.renameFolder(id, to: renameText)
        } else {
            let original = catalog.apps[id]?.name
            store.setAlias(id, renameText == original ? nil : renameText)
            if isSearching { queryChanged() }
        }
        requestFocus(.search)
    }

    func cancelRename() {
        renamingID = nil
        requestFocus(.search)
    }

    // MARK: Changes from menus

    func hide(_ ids: [String]) {
        withAnimation(Self.reflow) { store.hide(ids) }
        selection = []
        if isSearching { queryChanged() }
    }

    func requestUninstall(_ id: String) {
        guard let app = catalog.apps[id], app.isRemovable else { return }
        let leftovers = Uninstaller.leftovers(for: app)
        let title = name(for: id)
        confirmation = Confirmation(
            title: "Move \u{201C}\(title)\u{201D} to the Trash?",
            message: leftovers.isEmpty ? "You can put it back from the Trash." : "You can put it back from the Trash.",
            confirmTitle: "Move to Trash",
            destructive: true,
            iconAppID: id,
            option: leftovers.isEmpty ? nil : "Also remove its settings and caches",
            optionValue: true
        ) { [weak self] includeLeftovers in
            Uninstaller.uninstall(app, leftovers: includeLeftovers ? leftovers : []) { error in
                guard let self else { return }
                if let error {
                    let alert = NSAlert()
                    alert.messageText = "\u{201C}\(title)\u{201D} couldn\u{2019}t be moved to the Trash."
                    alert.informativeText = error.localizedDescription
                    self.controller?.hide()
                    alert.runModal()
                } else {
                    withAnimation(Self.reflow) { self.catalog.reload() }
                }
            }
        }
    }

    func confirmArrange(_ order: ArrangeOrder, folders: FolderPlacement) {
        let what = folders == .ungroup ? "Take every app out of its folder and arrange" : "Arrange"
        confirmation = Confirmation(
            title: "\(what) all apps by \(order.title.lowercased())?",
            message: "You can undo this from the launcher\u{2019}s menu.",
            confirmTitle: "Arrange",
            destructive: false
        ) { [weak self] _ in
            guard let self else { return }
            withAnimation(Self.reflow) {
                self.store.arrange(by: order, folders: folders, apps: self.catalog.apps, names: self.name(for:))
            }
            self.pager.set(page: 0)
        }
    }

    func newFolder(from ids: [String]) {
        let appIDs = ids.flatMap { id in (store.pages.lazy.flatMap { $0 }.first { $0.id == id })?.appIDs ?? [] }
        let name = catalog.folderName(for: appIDs)
        var folderID: String?
        withAnimation(Self.reflow) { folderID = store.newFolder(with: ids, name: name) }
        selection = []
        if let folderID { beginRename(folderID) }
    }
}

private extension LauncherModel.PointerMode {
    var isDragging: Bool { if case .dragging = self { return true } else { return false } }
}

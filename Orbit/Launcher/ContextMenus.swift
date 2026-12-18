import AppKit
import SwiftUI

extension LauncherModel {
    /// The right-click menu for whatever is under the pointer.
    func contextMenu(at p: CGPoint) -> NSMenu {
        if renamingID != nil { commitRename() }
        if folderIsOpen {
            if let hit = folderHit(p), case .app(let id) = hit.entry {
                return appMenu(id, inFolder: true, topLevel: false)
            }
            return NSMenu()
        }
        if let hit = gridHit(p) {
            if !isSearching, selection.contains(hit.entry.id), selection.count > 1 {
                return selectionMenu()
            }
            switch hit.entry {
            case .app(let id): return appMenu(id, inFolder: false, topLevel: !isSearching)
            case .folder(let f): return folderMenu(f, hit: hit)
            }
        }
        return backgroundMenu()
    }

    private var ellipsis: String { "\u{2026}" }

    private func appMenu(_ id: String, inFolder: Bool, topLevel: Bool) -> NSMenu {
        let menu = NSMenu()
        guard let app = catalog.apps[id] else { return menu }
        menu.addItem(ActionMenuItem("Open") { [weak self] in self?.launch(id) })
        menu.addItem(ActionMenuItem("Show in Finder") { [weak self] in
            self?.controller?.hide()
            NSWorkspace.shared.activateFileViewerSelecting([app.url])
        })
        menu.addItem(ActionMenuItem("Get Info") { [weak self] in
            self?.controller?.hide()
            FinderService.showInfo(app.url)
        })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Rename" + ellipsis) { [weak self] in self?.beginRename(id) })
        if store.aliases[id] != nil {
            menu.addItem(ActionMenuItem("Use Original Name") { [weak self] in
                self?.store.setAlias(id, nil)
            })
        }
        if inFolder {
            menu.addItem(ActionMenuItem("Remove from Folder") { [weak self] in
                guard let self else { return }
                withAnimation(Self.reflow) { self.store.removeFromFolder(id) }
                if self.openFolder == nil { self.closeFolder(animated: true) }
            })
        }
        if topLevel {
            addMoveToFolder(menu, ids: [id])
            addMoveToPage(menu, ids: [id])
        }
        menu.addItem(ActionMenuItem(DockService.contains(app.url) ? "In Dock" : "Add to Dock") {
            DockService.add(app.url)
        })
        if DockService.contains(app.url) { menu.items.last?.isEnabled = false }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Hide") { [weak self] in self?.hide([id]) })
        if app.isRemovable {
            menu.addItem(ActionMenuItem("Move to Trash" + ellipsis) { [weak self] in self?.requestUninstall(id) })
        }
        return menu
    }

    private func folderMenu(_ folder: Folder, hit: Hit) -> NSMenu {
        let menu = NSMenu()
        menu.addItem(ActionMenuItem("Open") { [weak self] in self?.activate(hit) })
        menu.addItem(ActionMenuItem("Rename" + ellipsis) { [weak self] in self?.beginRename(folder.id) })
        addMoveToPage(menu, ids: [folder.id])
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Ungroup") { [weak self] in
            guard let self else { return }
            withAnimation(Self.reflow) { self.store.dissolveFolder(folder.id) }
        })
        menu.addItem(ActionMenuItem("Hide Folder") { [weak self] in self?.hide([folder.id]) })
        return menu
    }

    private func selectionMenu() -> NSMenu {
        let menu = NSMenu()
        let ids = displayPages.flatMap { $0 }.map(\.id).filter { selection.contains($0) }
        menu.addItem(ActionMenuItem("New Folder with \(ids.count) Items") { [weak self] in self?.newFolder(from: ids) })
        let appIDs = ids.filter { !$0.hasPrefix("folder:") }
        if appIDs.count == ids.count { addMoveToFolder(menu, ids: appIDs) }
        addMoveToPage(menu, ids: ids)
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Hide \(ids.count) Items") { [weak self] in self?.hide(ids) })
        menu.addItem(ActionMenuItem("Deselect All") { [weak self] in self?.selection = [] })
        return menu
    }

    func backgroundMenu() -> NSMenu {
        let menu = NSMenu()
        if let release = Updater.shared.available {
            menu.addItem(ActionMenuItem("Update to Orbit \(release.version)", symbol: "arrow.down.circle") { [weak self] in
                self?.controller?.hide()
                Updater.shared.installNow()
            })
            menu.addItem(.separator())
        }
        menu.addSubmenu("Keep Sorted By") { sub in
            for mode in SortMode.allCases {
                sub.addItem(ActionMenuItem(mode.title, state: prefs.sortMode == mode ? .on : .off) { [weak self] in
                    self?.prefs.sortMode = mode
                })
            }
        }
        if !isSorted {
            menu.addSubmenu("Arrange By") { sub in
                for order in ArrangeOrder.allCases {
                    sub.addItem(ActionMenuItem(order.title + ellipsis) { [weak self] in self?.confirmArrange(order, folders: .keep) })
                }
                sub.addItem(.separator())
                sub.addItem(ActionMenuItem("Name, Folders First" + ellipsis) { [weak self] in self?.confirmArrange(.name, folders: .first) })
                sub.addItem(ActionMenuItem("Name, Folders Last" + ellipsis) { [weak self] in self?.confirmArrange(.name, folders: .last) })
                sub.addItem(ActionMenuItem("Name, Without Folders" + ellipsis) { [weak self] in self?.confirmArrange(.name, folders: .ungroup) })
            }
        }
        if store.canUndo {
            menu.addItem(ActionMenuItem("Undo Arrange") { [weak self] in
                guard let self else { return }
                withAnimation(Self.reflow) { self.store.undo() }
            })
        }
        menu.addSubmenu("View") { sub in
            for style in ScrollStyle.allCases {
                sub.addItem(ActionMenuItem(style.title, state: prefs.scrollStyle == style ? .on : .off) { [weak self] in
                    self?.prefs.scrollStyle = style
                })
            }
            sub.addItem(.separator())
            for style in PresentationStyle.allCases {
                sub.addItem(ActionMenuItem(style.title, state: prefs.presentationStyle == style ? .on : .off) { [weak self] in
                    self?.prefs.presentationStyle = style
                })
            }
            sub.addItem(.separator())
            sub.addItem(ActionMenuItem("Show App Names", state: prefs.showLabels ? .on : .off) { [weak self] in
                guard let self else { return }
                self.prefs.showLabels.toggle()
            })
        }
        menu.addItem(ActionMenuItem(editMode ? "Done Editing" : "Edit Apps") { [weak self] in
            guard let self else { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { self.editMode.toggle() }
        })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Orbit Settings" + ellipsis, key: ",") { [weak self] in self?.controller?.openSettings() })
        if Updater.shared.available == nil {
            menu.addItem(ActionMenuItem("Check for Updates" + ellipsis) { [weak self] in
                self?.controller?.hide()
                Updater.shared.checkNow()
            })
        }
        menu.addItem(ActionMenuItem("Quit Orbit") { NSApp.terminate(nil) })
        return menu
    }

    private func addMoveToFolder(_ menu: NSMenu, ids: [String]) {
        let folders = store.pages.flatMap { $0 }.compactMap(\.folder)
        menu.addSubmenu("Move to Folder") { sub in
            for folder in folders {
                sub.addItem(ActionMenuItem(folder.name) { [weak self] in
                    guard let self else { return }
                    withAnimation(Self.reflow) { self.store.moveApps(ids, toFolder: folder.id) }
                    self.selection = []
                })
            }
            if !folders.isEmpty { sub.addItem(.separator()) }
            sub.addItem(ActionMenuItem("New Folder") { [weak self] in self?.newFolder(from: ids) })
        }
    }

    private func addMoveToPage(_ menu: NSMenu, ids: [String]) {
        guard !geometry.continuous, !isSorted else { return }
        let count = store.pages.count
        let current = ids.first.flatMap { LayoutMath.locate($0, in: store.pages)?.page }
        menu.addSubmenu("Move to Page") { sub in
            for page in 0..<count {
                let item = ActionMenuItem("Page \(page + 1)") { [weak self] in
                    guard let self else { return }
                    withAnimation(Self.reflow) { self.store.move(ids, toPage: page) }
                    self.selection = []
                }
                if page == current, ids.count == 1 { item.isEnabled = false }
                sub.addItem(item)
            }
            sub.addItem(.separator())
            sub.addItem(ActionMenuItem("New Page") { [weak self] in
                guard let self else { return }
                withAnimation(Self.reflow) { self.store.move(ids, toPage: count) }
                self.selection = []
            })
        }
    }
}

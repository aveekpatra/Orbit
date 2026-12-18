import AppKit
import Combine
import ServiceManagement
import SwiftUI
import UniformTypeIdentifiers

/// The settings window: toolbar tabs, one grouped form per tab, like Apple's own apps.
@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    init(model: LauncherModel) {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        // The window title follows the selected tab, as in Apple's settings windows.
        tabs.canPropagateSelectedChildViewControllerTitle = true

        func tab<V: View>(_ title: String, _ symbol: String, _ view: V) -> NSTabViewItem {
            let host = NSHostingController(rootView: view.frame(width: 540))
            host.sizingOptions = [.preferredContentSize]
            host.title = title
            let item = NSTabViewItem(viewController: host)
            item.label = title
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            return item
        }

        tabs.addTabViewItem(tab("General", "gearshape", GeneralPane()))
        tabs.addTabViewItem(tab("Appearance", "paintpalette", AppearancePane()))
        tabs.addTabViewItem(tab("Layout", "square.grid.3x3", LayoutPane(model: model)))
        tabs.addTabViewItem(tab("Apps", "app.badge", AppsPane(model: model)))

        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.toolbarStyle = .preference
        window.title = "General"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("OrbitSettings")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func present() {
        NSApp.activate(ignoringOtherApps: true)
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if !Preferences.shared.showInDock { NSApp.hide(nil) }
    }
}

// MARK: - General

private struct UpdatesSection: View {
    @Bindable private var updater = Updater.shared

    var body: some View {
        Section("Updates") {
            Toggle("Check for updates automatically", isOn: $updater.automatic)
            LabeledContent {
                if updater.isBusy {
                    ProgressView().controlSize(.small)
                } else if updater.available != nil {
                    Button("Update Now") { updater.installNow() }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Check Now") { Task { await updater.check() } }
                }
            } label: {
                Text("Orbit \(updater.currentVersion)")
                if let status { Text(status) }
            }
        }
    }

    private var status: String? {
        switch updater.phase {
        case .checking: return "Checking\u{2026}"
        case .downloading: return "Downloading Orbit \(updater.available?.version ?? "")\u{2026}"
        case .installing: return "Installing. Orbit will restart."
        case .failed(let message): return message
        case .upToDate: return "Orbit is up to date."
        case .idle:
            if let release = updater.available { return "Orbit \(release.version) is available." }
            return nil
        }
    }
}

private struct GeneralPane: View {
    @Bindable private var prefs = Preferences.shared
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var trusted = SystemKeyTap.isTrusted
    private let poll = Timer.publish(every: 1.5, on: .main, in: .common).autoconnect()

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $prefs.replaceSystemApps) {
                    Text("Use Orbit instead of Apps")
                    Text(prefs.replaceSystemApps && !trusted
                         ? "Orbit needs Accessibility access to catch the Apps view in Spotlight."
                         : "Spotlight\u{2019}s Apps view, the Apps icon in the Dock and the pinch open Orbit.")
                }
                .onChange(of: prefs.replaceSystemApps) { _, on in
                    if on, !SystemKeyTap.isTrusted { SystemKeyTap.requestAccess() }
                }
            }
            Section("Open Orbit With") {
                LabeledContent("Keyboard shortcut") {
                    ShortcutRecorder(shortcut: $prefs.hotKey)
                }
                Toggle(isOn: $prefs.useF4Key) {
                    Text("Launchpad key (F4)")
                    if prefs.useF4Key, !trusted {
                        Text("Orbit needs Accessibility access to use this key.")
                    }
                }
                .onChange(of: prefs.useF4Key) { _, on in
                    if on, !SystemKeyTap.isTrusted { SystemKeyTap.requestAccess() }
                }
                if (prefs.useF4Key || prefs.replaceSystemApps), !trusted {
                    HStack {
                        Spacer()
                        Button("Open Accessibility Settings") {
                            SystemKeyTap.requestAccess()
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                }
                Picker(selection: $prefs.pinch) {
                    ForEach(PinchGesture.allCases) { Text($0.title).tag($0) }
                } label: {
                    Text("Trackpad pinch")
                    Text("Keep \u{201C}Apps\u{201D} off in Trackpad settings > More Gestures, so only Orbit opens.")
                }
                Picker("Hot corner", selection: $prefs.hotCorner) {
                    ForEach(HotCorner.allCases) { Text($0.title).tag($0) }
                }
                if prefs.hotCorner != .none {
                    Picker("Only while holding", selection: $prefs.hotCornerModifier) {
                        ForEach(CornerModifier.allCases) { Text($0.title).tag($0) }
                    }
                }
            }
            Section {
                Toggle("Open at login", isOn: $launchAtLogin)
                    .onChange(of: launchAtLogin) { _, on in
                        do {
                            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                        } catch {
                            launchAtLogin = SMAppService.mainApp.status == .enabled
                        }
                    }
                Toggle("Show in Dock", isOn: $prefs.showInDock)
            }
            UpdatesSection()
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear(perform: refresh)
        .onReceive(poll) { _ in refresh() }
        .onChange(of: prefs.pinch) { _, _ in refresh() }
    }

    private func refresh() {
        trusted = SystemKeyTap.isTrusted
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }
}

// MARK: - Appearance

private struct AppearancePane: View {
    @Bindable private var prefs = Preferences.shared

    var body: some View {
        Form {
            Section {
                Picker("Style", selection: $prefs.presentationStyle) {
                    ForEach(PresentationStyle.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                if prefs.presentationStyle == .fullScreen {
                    Picker("Background", selection: $prefs.backgroundStyle) {
                        ForEach(BackgroundStyle.allCases) { Text($0.title).tag($0) }
                    }
                    if prefs.backgroundStyle == .glass {
                        LabeledContent("Strength") {
                            Slider(value: $prefs.glassStrength, in: 0...1) {
                                EmptyView()
                            } minimumValueLabel: {
                                Image(systemName: "circle.dotted").foregroundStyle(.secondary)
                            } maximumValueLabel: {
                                Image(systemName: "circle.fill").foregroundStyle(.secondary)
                            }
                            .frame(width: 240)
                        }
                    }
                    if prefs.backgroundStyle == .wallpaper {
                        LabeledContent("Blur") {
                            Slider(value: $prefs.blur, in: 0...1) {
                                EmptyView()
                            } minimumValueLabel: {
                                Image(systemName: "circle.dotted").foregroundStyle(.secondary)
                            } maximumValueLabel: {
                                Image(systemName: "circle.fill").foregroundStyle(.secondary)
                            }
                            .frame(width: 240)
                        }
                    }
                }
            }
            Section("Icons") {
                LabeledContent("Size") {
                    Slider(value: $prefs.iconScale, in: 0.7...1.3, step: 0.05) {
                        EmptyView()
                    } minimumValueLabel: {
                        Image(systemName: "app").font(.system(size: 9)).foregroundStyle(.secondary)
                    } maximumValueLabel: {
                        Image(systemName: "app").font(.system(size: 15)).foregroundStyle(.secondary)
                    }
                    .frame(width: 240)
                }
                Toggle("Show app names", isOn: $prefs.showLabels)
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Layout

private struct LayoutPane: View {
    let model: LauncherModel
    @Bindable private var prefs = Preferences.shared

    var body: some View {
        Form {
            Section("Grid") {
                Stepper(value: $prefs.columns, in: 3...15) {
                    LabeledContent("Columns", value: "\(prefs.columns)")
                }
                Stepper(value: $prefs.rows, in: 2...15) {
                    LabeledContent("Rows", value: "\(prefs.rows)")
                }
            }
            Section("Browsing") {
                Picker("Scrolling", selection: $prefs.scrollStyle) {
                    ForEach(ScrollStyle.allCases) { Text($0.title).tag($0) }
                }
                Picker("Reopen on", selection: $prefs.reopenPosition) {
                    ForEach(ReopenPosition.allCases) { Text($0.title).tag($0) }
                }
                Picker("Open on", selection: $prefs.screenChoice) {
                    ForEach(ScreenChoice.allCases) { Text($0.title).tag($0) }
                }
            }
            Section("Arrange") {
                Picker("Keep sorted by", selection: $prefs.sortMode) {
                    ForEach(SortMode.allCases) { Text($0.title).tag($0) }
                }
                if prefs.sortMode == .manual {
                    LabeledContent("Sort all apps once") {
                        Menu("Arrange By") {
                            ForEach(ArrangeOrder.allCases) { order in
                                Button(order.title) { arrange(order, .keep) }
                            }
                            Divider()
                            Button("Name, Folders First") { arrange(.name, .first) }
                            Button("Name, Folders Last") { arrange(.name, .last) }
                            Button("Name, Without Folders") { arrange(.name, .ungroup) }
                        }
                        .fixedSize()
                    }
                }
                LabeledContent("Start over") {
                    Button("Reset Layout\u{2026}") { reset() }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func arrange(_ order: ArrangeOrder, _ folders: FolderPlacement) {
        let alert = NSAlert()
        alert.messageText = "Arrange all apps by \(order.title.lowercased())?"
        alert.informativeText = folders == .ungroup
            ? "Every folder is taken apart. You can undo this from the launcher\u{2019}s menu."
            : "You can undo this from the launcher\u{2019}s menu."
        alert.addButton(withTitle: "Arrange")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        model.store.arrange(by: order, folders: folders, apps: model.catalog.apps, names: model.name(for:))
    }

    private func reset() {
        let alert = NSAlert()
        alert.messageText = "Reset the layout?"
        alert.informativeText = "Apple\u{2019}s apps go back to the first page and everything else follows by name. Folders, hidden apps and custom names are cleared."
        alert.addButton(withTitle: "Reset")
        alert.addButton(withTitle: "Cancel")
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        model.store.resetToDefault(apps: model.catalog.apps)
    }
}

// MARK: - Apps

private struct AppsPane: View {
    let model: LauncherModel
    @Bindable private var prefs = Preferences.shared

    var body: some View {
        let hidden = model.store.hidden.sorted { model.name(for: $0).localizedStandardCompare(model.name(for: $1)) == .orderedAscending }
        let renamed = model.store.aliases.keys.sorted { model.name(for: $0).localizedStandardCompare(model.name(for: $1)) == .orderedAscending }
        Form {
            Section("Hidden Apps") {
                if hidden.isEmpty {
                    Text("Hide an app from its right-click menu.").foregroundStyle(.secondary)
                }
                ForEach(hidden, id: \.self) { id in
                    AppRow(model: model, id: id, detail: nil) {
                        Button("Show") { model.store.unhide(id) }
                    }
                }
                Toggle("Find hidden apps in search", isOn: $prefs.searchIncludesHidden)
            }
            if !renamed.isEmpty {
                Section("Renamed Apps") {
                    ForEach(renamed, id: \.self) { id in
                        AppRow(model: model, id: id, detail: model.catalog.apps[id]?.name) {
                            Button("Use Original Name") { model.store.setAlias(id, nil) }
                        }
                    }
                }
            }
            Section("App Folders") {
                ForEach(AppCatalog.defaultSources, id: \.path) { url in
                    if FileManager.default.fileExists(atPath: url.path) {
                        LabeledContent(url.path.replacingOccurrences(of: NSHomeDirectory(), with: "~")) {
                            Text("Built in").foregroundStyle(.secondary)
                        }
                    }
                }
                ForEach(prefs.customSources, id: \.self) { path in
                    LabeledContent(path.replacingOccurrences(of: NSHomeDirectory(), with: "~")) {
                        Button("Remove") { prefs.customSources.removeAll { $0 == path } }
                    }
                }
                HStack {
                    Spacer()
                    Button("Add Folder\u{2026}", action: addSource)
                }
            }
            Section {
                Toggle("Hold Option to delete apps", isOn: $prefs.optionToDelete)
                LabeledContent("Layout backup") {
                    HStack {
                        Button("Export\u{2026}", action: exportLayout)
                        Button("Import\u{2026}", action: importLayout)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(height: 560)
    }

    private func addSource() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add"
        panel.message = "Choose folders that contain apps."
        guard panel.runModal() == .OK else { return }
        for url in panel.urls where !prefs.customSources.contains(url.path) {
            prefs.customSources.append(url.path)
        }
    }

    private func exportLayout() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "Orbit Layout.json"
        guard panel.runModal() == .OK, let url = panel.url, let data = model.store.exportData() else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func importLayout() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        guard panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) else { return }
        do {
            try model.store.importData(data, apps: model.catalog.apps)
        } catch {
            let alert = NSAlert()
            alert.messageText = "This file isn\u{2019}t an Orbit layout."
            alert.runModal()
        }
    }
}

private struct AppRow<Trailing: View>: View {
    let model: LauncherModel
    let id: String
    let detail: String?
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: id))
                .resizable()
                .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.name(for: id))
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            Spacer()
            trailing
        }
    }
}

// MARK: - Shortcut recorder

struct ShortcutRecorder: View {
    @Binding var shortcut: Shortcut?
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        HStack(spacing: 6) {
            Button {
                recording ? stop() : start()
            } label: {
                Text(recording ? "Type a Shortcut" : (shortcut?.display ?? "Record Shortcut"))
                    .frame(minWidth: 120)
            }
            if shortcut != nil, !recording {
                Button {
                    shortcut = nil
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Remove shortcut")
            }
        }
        .onDisappear(perform: stop)
    }

    private func start() {
        recording = true
        HotKeyCenter.shared.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }
            let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
            if flags.isEmpty, !Shortcut.isFunctionKey(event.keyCode) {
                NSSound.beep()
                return nil
            }
            shortcut = Shortcut(keyCode: event.keyCode, modifiers: flags.rawValue)
            stop()
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if recording {
            recording = false
            HotKeyCenter.shared.resume()
        }
    }
}

import AppKit
import SwiftUI

/// The whole launcher. Every layer reads only the state it draws, so scrolling one page
/// re-evaluates a single offset, not every icon.
struct LauncherRootView: View {
    let model: LauncherModel
    @FocusState private var focus: FocusField?

    var body: some View {
        let g = model.geometry
        ZStack(alignment: .topLeading) {
            BackgroundLayer(model: model)
            MainLayer(model: model, focus: $focus)
            FolderLayer(model: model, focus: $focus)
            DragLayer(model: model)
            SelectionBandLayer(model: model)
            ConfirmationLayer(model: model)
        }
        .frame(width: g.bounds.width, height: g.bounds.height, alignment: .topLeading)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .onChange(of: model.focusToken, initial: true) { _, _ in
            focus = model.focusRequest
        }
        .onChange(of: focus) { _, value in
            model.currentFocus = value
            if value != .folderTitle, model.folderIsOpen { model.commitFolderTitle() }
        }
    }
}

// MARK: - Background

private struct BackgroundLayer: View {
    let model: LauncherModel

    var body: some View {
        let g = model.geometry
        let p = model.presentation
        Group {
            if g.windowMode {
                Color.black.opacity(0.16)
            } else if model.prefs.backgroundStyle == .wallpaper, let image = model.backgroundImage {
                ZStack {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.medium)
                        .frame(width: g.bounds.width, height: g.bounds.height)
                    Color.black.opacity(0.2)
                }
            } else {
                let strength = model.prefs.glassStrength
                ZStack {
                    VisualEffectBlur(material: .fullScreenUI)
                        .opacity(0.55 + 0.45 * strength)
                    Color.black.opacity(0.04 + 0.32 * strength)
                }
            }
        }
        .frame(width: g.bounds.width, height: g.bounds.height)
        .opacity(Double(p.clamped(0...1)))
        .allowsHitTesting(false)
    }
}

struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

// MARK: - Main layer: search, grid, page dots

private struct MainLayer: View {
    let model: LauncherModel
    var focus: FocusState<FocusField?>.Binding

    var body: some View {
        let g = model.geometry
        ZStack(alignment: .topLeading) {
            if g.windowMode {
                RoundedRectangle(cornerRadius: g.cornerRadius, style: .continuous)
                    .fill(.clear)
                    .glassEffect(.regular, in: RoundedRectangle(cornerRadius: g.cornerRadius, style: .continuous))
                    .frame(width: g.panel.width, height: g.panel.height)
                    .offset(x: g.panel.minX, y: g.panel.minY)
            }
            PagesLayer(model: model, focus: focus)
            SearchField(model: model, focus: focus)
                .position(g.searchCenter)
            PageDots(model: model)
            NoResults(model: model)
        }
        .frame(width: g.bounds.width, height: g.bounds.height, alignment: .topLeading)
        .modifier(PresentationEffect(model: model))
        .modifier(FolderBackdropEffect(model: model))
    }
}

private struct PresentationEffect: ViewModifier {
    let model: LauncherModel

    func body(content: Content) -> some View {
        let p = model.presentation
        let windowMode = model.geometry.windowMode
        let scale = windowMode ? lerp(0.94, 1, p) : lerp(1.09, 1, p)
        content
            .scaleEffect(scale, anchor: .center)
            .opacity(Double(p.clamped(0...1)))
    }
}

private struct FolderBackdropEffect: ViewModifier {
    let model: LauncherModel

    func body(content: Content) -> some View {
        let p = model.folderProgress.clamped(0...1)
        content
            .blur(radius: 16 * p, opaque: false)
            .opacity(Double(1 - 0.35 * p))
            .allowsHitTesting(false)
    }
}

private struct PagesLayer: View {
    let model: LauncherModel
    var focus: FocusState<FocusField?>.Binding

    var body: some View {
        let g = model.geometry
        GridItems(model: model, focus: focus)
            .offset(x: g.continuous ? 0 : -model.pageOffset * g.pageWidth,
                    y: g.continuous ? -model.scrollY : 0)
            .frame(width: g.container.width, height: g.container.height, alignment: .topLeading)
            .mask {
                if g.continuous {
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 18 / max(g.container.height, 1)),
                        .init(color: .black, location: 1 - 30 / max(g.container.height, 1)),
                        .init(color: .clear, location: 1),
                    ], startPoint: .top, endPoint: .bottom)
                } else if g.windowMode {
                    RoundedRectangle(cornerRadius: g.cornerRadius, style: .continuous)
                } else {
                    Rectangle().frame(width: g.container.width * 3).offset(x: -g.container.width)
                }
            }
            .offset(x: g.container.minX, y: g.container.minY)
    }
}

private struct GridItems: View {
    let model: LauncherModel
    var focus: FocusState<FocusField?>.Binding

    var body: some View {
        let g = model.geometry
        ZStack(alignment: .topLeading) {
            ForEach(model.placedItems) { item in
                CellView(model: model, entry: item.entry, focus: focus)
                    .frame(width: g.cell.width, height: g.cell.height)
                    .position(g.cellCenter(page: item.page, slot: item.slot))
            }
        }
        .frame(width: g.container.width, height: g.container.height, alignment: .topLeading)
    }
}

// MARK: - A cell: icon, label, highlight, edit badge

struct CellView: View {
    let model: LauncherModel
    let entry: Entry
    var focus: FocusState<FocusField?>.Binding

    var body: some View {
        let g = model.geometry
        let id = entry.id
        let pressed = model.pressedID == id
        let merge = model.mergeTarget == id
        let selected = model.selection.contains(id)
        let highlighted = model.keyboardSelection == id
        VStack(spacing: g.labelGap) {
            ZStack {
                if merge, !entry.isFolder {
                    RoundedRectangle(cornerRadius: g.iconSize * 0.24, style: .continuous)
                        .fill(.white.opacity(0.22))
                        .frame(width: g.iconSize * 1.02, height: g.iconSize * 1.02)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
                EntryIcon(model: model, entry: entry, size: g.iconSize)
                    .scaleEffect(merge ? (entry.isFolder ? 1.14 : 0.86) : 1)
                    .brightness(pressed ? -0.3 : 0)
            }
            .frame(width: g.iconSize, height: g.iconSize)
            if g.showLabels {
                if model.renamingID == id {
                    RenameField(model: model, focus: focus, width: g.cell.width - 8, font: g.labelFont)
                        .frame(height: g.labelHeight)
                } else {
                    Text(model.title(for: entry))
                        .font(.system(size: g.labelFont, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .shadow(color: .black.opacity(0.45), radius: 1.5, y: 0.5)
                        .frame(width: g.cell.width - 12, height: g.labelHeight)
                        .opacity(merge ? 0 : 1)
                }
            }
        }
        .background {
            if highlighted || selected {
                RoundedRectangle(cornerRadius: g.iconSize * 0.26, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.34) : .white.opacity(0.17))
                    .overlay {
                        if selected {
                            RoundedRectangle(cornerRadius: g.iconSize * 0.26, style: .continuous)
                                .strokeBorder(Color.accentColor.opacity(0.85), lineWidth: 1.5)
                        }
                    }
                    .frame(width: min(g.cell.width - 4, g.iconSize + 30), height: g.blockHeight + 22)
            }
        }
        .overlay(alignment: .center) {
            if model.jiggling, model.isRemovable(entry) {
                DeleteBadge()
                    .offset(x: -g.iconSize * 0.36, y: -g.iconSize * 0.36 + g.iconOffsetY)
                    .transition(.scale(scale: 0.2).combined(with: .opacity))
            }
        }
        .modifier(Jiggle(active: model.jiggling, seed: abs(id.hashValue % 7)))
        .opacity(model.draggedIDs.contains(id) ? 0 : 1)
    }
}

private struct DeleteBadge: View {
    var body: some View {
        Image(systemName: "xmark")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.black.opacity(0.75))
            .frame(width: 22, height: 22)
            .background(Circle().fill(.white.opacity(0.92)))
            .shadow(color: .black.opacity(0.25), radius: 3, y: 1)
    }
}

private struct Jiggle: ViewModifier {
    let active: Bool
    let seed: Int

    func body(content: Content) -> some View {
        if active {
            content.phaseAnimator([-1.0, 1.0]) { view, phase in
                view.rotationEffect(.degrees(phase * 1.6))
            } animation: { _ in
                .easeInOut(duration: 0.12 + Double(seed) * 0.006)
            }
        } else {
            content
        }
    }
}

private struct RenameField: View {
    @Bindable var model: LauncherModel
    var focus: FocusState<FocusField?>.Binding
    let width: CGFloat
    let font: CGFloat

    var body: some View {
        TextField("", text: $model.renameText)
            .textFieldStyle(.plain)
            .font(.system(size: font, weight: .medium))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .frame(width: width)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.white.opacity(0.18)))
            .focused(focus, equals: .rename)
            .onSubmit { model.commitRename() }
    }
}

/// An app icon or a closed folder's plate of nine little icons.
struct EntryIcon: View {
    let model: LauncherModel
    let entry: Entry
    let size: CGFloat

    var body: some View {
        switch entry {
        case .app(let id):
            AppIconImage(model: model, id: id, size: size)
        case .folder(let folder):
            FolderPlate(model: model, apps: folder.apps, size: size * model.folderPlateScale)
                .frame(width: size, height: size)
        }
    }
}

struct AppIconImage: View {
    let model: LauncherModel
    let id: String
    let size: CGFloat

    var body: some View {
        if let image = model.icons.images[id] {
            Image(decorative: image, scale: 1)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            RoundedRectangle(cornerRadius: size * 0.2, style: .continuous)
                .fill(.white.opacity(0.08))
                .frame(width: size * 0.8, height: size * 0.8)
                .frame(width: size, height: size)
        }
    }
}

struct FolderPlate: View {
    let model: LauncherModel
    let apps: [String]
    let size: CGFloat

    var body: some View {
        let pad = size * 0.11
        let gap = size * 0.05
        let mini = (size - pad * 2 - gap * 2) / 3
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                .fill(.white.opacity(0.2))
                .overlay(RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.5))
            ForEach(Array(apps.prefix(9).enumerated()), id: \.element) { i, id in
                AppIconImage(model: model, id: id, size: mini * 1.18)
                    .frame(width: mini, height: mini)
                    .offset(x: pad + CGFloat(i % 3) * (mini + gap), y: pad + CGFloat(i / 3) * (mini + gap))
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - Search

private struct SearchField: View {
    @Bindable var model: LauncherModel
    var focus: FocusState<FocusField?>.Binding

    var body: some View {
        let size = model.geometry.searchSize
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))
            TextField("", text: $model.query, prompt: Text("Search").foregroundStyle(.white.opacity(0.5)))
                .textFieldStyle(.plain)
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(.white)
                .focused(focus, equals: .search)
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white.opacity(0.62))
                .frame(width: 22, height: size.height)
                .overlay {
                    // A new version is waiting in this menu.
                    if Updater.shared.available != nil {
                        Circle().fill(Color.accentColor).frame(width: 6, height: 6).offset(x: 8, y: -6)
                    }
                }
                .contentShape(Rectangle())
        }
        .padding(.leading, 13)
        .padding(.trailing, 7)
        .frame(width: size.width, height: size.height)
        .glassEffect(.regular.tint(.white.opacity(0.04)), in: Capsule())
        .opacity(model.folderIsOpen ? 0 : 1)
    }
}

private struct NoResults: View {
    let model: LauncherModel

    var body: some View {
        if model.isSearching, model.results.isEmpty {
            let g = model.geometry
            Text("No Results")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(.white.opacity(0.55))
                .position(x: g.container.midX, y: g.container.minY + g.container.height * 0.42)
        }
    }
}

private struct PageDots: View {
    let model: LauncherModel

    var body: some View {
        let g = model.geometry
        let count = model.dotCount
        if !g.continuous, count > 1 {
            let offset = model.pageOffset
            HStack(spacing: GridGeometry.dotSpacing) {
                ForEach(0..<count, id: \.self) { i in
                    Circle()
                        .fill(.white)
                        .frame(width: GridGeometry.dotSize, height: GridGeometry.dotSize)
                        .opacity(Double(0.3 + 0.65 * max(0, 1 - abs(CGFloat(i) - offset))))
                }
            }
            .shadow(color: .black.opacity(0.2), radius: 2)
            .position(g.dotsCenter)
        }
    }
}

// MARK: - Open folder

private struct FolderLayer: View {
    let model: LauncherModel
    var focus: FocusState<FocusField?>.Binding

    var body: some View {
        if model.openFolderID != nil {
            let fg = model.folderGeometry
            let p = model.folderProgress
            let src = model.folderSourceRect
            let scale = lerp(src.width / max(fg.panel.width, 1), 1, p)
            let center = CGPoint(x: lerp(src.midX, fg.panel.midX, p), y: lerp(src.midY, fg.panel.midY, p))
            let shape = RoundedRectangle(cornerRadius: fg.cornerRadius, style: .continuous)
            ZStack(alignment: .topLeading) {
                FolderTitle(model: model, focus: focus)
                    .position(fg.titleCenter)
                    .opacity(Double(((p - 0.35) / 0.65).clamped(0...1)))
                    .scaleEffect(lerp(0.9, 1, p.clamped(0...1)), anchor: .bottom)
                ZStack(alignment: .topLeading) {
                    Color.clear
                    FolderItems(model: model, focus: focus)
                        .opacity(Double(((p - 0.15) / 0.5).clamped(0...1)))
                    FolderDots(model: model)
                }
                .frame(width: fg.panel.width, height: fg.panel.height)
                .clipShape(shape)
                .background(shape.fill(.clear).glassEffect(.regular, in: shape))
                .scaleEffect(scale)
                .position(center)
                .opacity(Double((p * 3).clamped(0...1)))
            }
            .frame(width: model.geometry.bounds.width, height: model.geometry.bounds.height, alignment: .topLeading)
        }
    }
}

private struct FolderTitle: View {
    @Bindable var model: LauncherModel
    var focus: FocusState<FocusField?>.Binding

    var body: some View {
        TextField("", text: $model.folderTitle)
            .textFieldStyle(.plain)
            .font(.system(size: 26, weight: .semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
            .frame(width: 420)
            .focused(focus, equals: .folderTitle)
            .onSubmit {
                model.commitFolderTitle()
                model.requestFocus(.search)
            }
    }
}

private struct FolderItems: View {
    let model: LauncherModel
    var focus: FocusState<FocusField?>.Binding

    var body: some View {
        let fg = model.folderGeometry
        let g = model.geometry
        let apps = model.folderApps
        ZStack(alignment: .topLeading) {
            ForEach(Array(apps.enumerated()), id: \.element) { index, id in
                CellView(model: model, entry: .app(id), focus: focus)
                    .frame(width: g.cell.width, height: g.cell.height)
                    .position(fg.cellCenter(page: index / max(fg.capacity, 1), slot: index % max(fg.capacity, 1)))
            }
        }
        .frame(width: fg.panel.width, height: fg.panel.height, alignment: .topLeading)
        .offset(x: -model.folderPageOffset * fg.panel.width)
    }
}

private struct FolderDots: View {
    let model: LauncherModel

    var body: some View {
        let fg = model.folderGeometry
        if fg.pages > 1 {
            HStack(spacing: 8) {
                ForEach(0..<fg.pages, id: \.self) { i in
                    Circle()
                        .fill(.white)
                        .frame(width: 7, height: 7)
                        .opacity(Double(0.3 + 0.65 * max(0, 1 - abs(CGFloat(i) - model.folderPageOffset))))
                }
            }
            .position(fg.dotsCenter)
        }
    }
}

// MARK: - Dragged icons

private struct DragLayer: View {
    let model: LauncherModel

    var body: some View {
        let entries = model.dragEntries
        if !entries.isEmpty {
            let g = model.geometry
            ZStack {
                ForEach(Array(entries.prefix(3).enumerated().reversed()), id: \.element.id) { i, entry in
                    EntryIcon(model: model, entry: entry, size: g.iconSize)
                        .offset(x: CGFloat(i) * 5, y: CGFloat(i) * -5)
                }
                if entries.count > 1 {
                    Text("\(entries.count)")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .frame(minWidth: 22, minHeight: 22)
                        .background(Capsule().fill(Color.red))
                        .offset(x: g.iconSize * 0.4, y: -g.iconSize * 0.4)
                }
            }
            .frame(width: g.iconSize, height: g.iconSize)
            .shadow(color: .black.opacity(0.28), radius: 14, y: 8)
            .scaleEffect(model.dragScale)
            .opacity(Double(model.dragOpacity))
            .position(model.dragLocation)
            .allowsHitTesting(false)
        }
    }
}

private struct SelectionBandLayer: View {
    let model: LauncherModel

    var body: some View {
        if let rect = model.rubberBand {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(.white.opacity(0.1))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.white.opacity(0.55), lineWidth: 1))
                .frame(width: rect.width, height: rect.height)
                .offset(x: rect.minX, y: rect.minY)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Confirmation

private struct ConfirmationLayer: View {
    @Bindable var model: LauncherModel

    var body: some View {
        if let c = model.confirmation {
            let g = model.geometry
            ZStack {
                Color.black.opacity(0.28)
                    .onTapGesture { model.confirmation = nil }
                VStack(spacing: 14) {
                    if let id = c.iconAppID {
                        AppIconImage(model: model, id: id, size: 64)
                    }
                    VStack(spacing: 6) {
                        Text(c.title)
                            .font(.system(size: 14, weight: .semibold))
                            .multilineTextAlignment(.center)
                        Text(c.message)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    if let option = c.option {
                        Toggle(option, isOn: Binding(
                            get: { model.confirmation?.optionValue ?? false },
                            set: { model.confirmation?.optionValue = $0 }))
                            .toggleStyle(.checkbox)
                            .font(.system(size: 12))
                    }
                    HStack(spacing: 10) {
                        Button("Cancel") { model.confirmation = nil }
                            .keyboardShortcut(.cancelAction)
                            .frame(maxWidth: .infinity)
                        Button(c.confirmTitle) {
                            let action = c.action
                            let value = model.confirmation?.optionValue ?? c.optionValue
                            model.confirmation = nil
                            action(value)
                        }
                        .keyboardShortcut(.defaultAction)
                        .tint(c.destructive ? .red : .accentColor)
                        .frame(maxWidth: .infinity)
                    }
                    .controlSize(.large)
                    .buttonStyle(.glass)
                }
                .padding(22)
                .frame(width: 300)
                .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
            .frame(width: g.bounds.width, height: g.bounds.height)
        }
    }
}

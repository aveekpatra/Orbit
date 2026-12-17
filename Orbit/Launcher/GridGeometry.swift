import CoreGraphics
import Foundation

/// Where everything sits. All points are top-left based. "Window" coordinates span the launcher
/// window; "content" coordinates are inside `container`, before the page or scroll offset.
struct GridGeometry: Equatable {
    var bounds = CGSize(width: 1440, height: 900)
    var container = CGRect(x: 0, y: 0, width: 1440, height: 900)
    var columns = 7
    var rows = 5
    var cell = CGSize(width: 160, height: 150)
    var gridOrigin = CGPoint.zero
    var iconSize: CGFloat = 88
    var labelFont: CGFloat = 13
    var labelHeight: CGFloat = 17
    var labelGap: CGFloat = 8
    var showLabels = true
    var searchCenter = CGPoint.zero
    var searchSize = CGSize(width: 260, height: 34)
    var dotsCenter = CGPoint.zero
    var windowMode = false
    var continuous = false
    /// The window-mode panel (the whole screen in full-screen mode).
    var panel = CGRect(x: 0, y: 0, width: 1440, height: 900)

    var pageWidth: CGFloat { container.width }
    var capacity: Int { columns * rows }
    var blockHeight: CGFloat { iconSize + (showLabels ? labelGap + labelHeight : 0) }
    var cornerRadius: CGFloat { windowMode ? 30 : 0 }
    var searchRect: CGRect { CGRect(center: searchCenter, size: searchSize) }
    /// The three-dot button at the trailing end of the search field.
    var searchMenuRect: CGRect {
        CGRect(x: searchRect.maxX - 34, y: searchRect.minY, width: 34, height: searchRect.height)
    }

    struct Inputs: Equatable {
        var bounds: CGSize
        var safeTop: CGFloat
        var columns: Int
        var rows: Int
        var iconScale: CGFloat
        var showLabels: Bool
        var windowMode: Bool
        var continuous: Bool
    }

    static func make(_ i: Inputs) -> GridGeometry {
        var g = GridGeometry()
        g.bounds = i.bounds
        g.columns = i.columns
        g.rows = i.rows
        g.showLabels = i.showLabels
        g.windowMode = i.windowMode
        g.continuous = i.continuous
        let w = i.bounds.width, h = i.bounds.height

        let area: CGRect
        let top: CGFloat
        let bottom: CGFloat
        let widthFraction: CGFloat
        if i.windowMode {
            let pw = min(w * 0.74, 1180).rounded()
            let ph = min(h * 0.8, 860).rounded()
            area = CGRect(x: ((w - pw) / 2).rounded(), y: ((h - ph) / 2 - h * 0.01).rounded(), width: pw, height: ph)
            g.searchSize = CGSize(width: 260, height: 32)
            g.searchCenter = CGPoint(x: area.midX, y: area.minY + 38)
            top = 74
            bottom = i.continuous ? 0 : 50
            g.dotsCenter = CGPoint(x: area.midX, y: area.maxY - 26)
            widthFraction = 0.94
        } else {
            area = CGRect(origin: .zero, size: i.bounds)
            let topInset = max(i.safeTop, 22)
            g.searchSize = CGSize(width: 280, height: 34)
            g.searchCenter = CGPoint(x: w / 2, y: topInset + 30)
            top = g.searchCenter.y + 17 + max(30, h * 0.04)
            let dotsY = h - max(36, h * 0.05)
            g.dotsCenter = CGPoint(x: w / 2, y: dotsY)
            bottom = i.continuous ? 0 : h - dotsY + 26
            let c = CGFloat(i.columns)
            widthFraction = c >= 7 ? min(0.93, 0.8 + 0.018 * (c - 7)) : max(0.5, 0.8 - 0.05 * (7 - c))
        }
        g.panel = area

        let gridWidth = (area.width * widthFraction).rounded()
        let gridHeight: CGFloat
        if i.continuous {
            // Rows keep the height they would have on a page; the area below the search field scrolls.
            let pagedBottom: CGFloat = i.windowMode ? 50 : (h - g.dotsCenter.y + 26)
            gridHeight = area.height - top - pagedBottom
            g.container = CGRect(x: area.minX, y: area.minY + top - 18, width: area.width, height: area.height - (top - 18))
        } else {
            gridHeight = area.height - top - bottom
            g.container = area
        }
        g.cell = CGSize(width: (gridWidth / CGFloat(i.columns)).rounded(.down),
                        height: max(60, (gridHeight / CGFloat(i.rows)).rounded(.down)))

        let labelReserve: CGFloat = i.showLabels ? 26 : 0
        var icon = min(g.cell.width * 0.6, (g.cell.height - labelReserve) * 0.84)
        icon = (icon * i.iconScale).clamped(28...180).rounded()
        g.iconSize = icon
        g.labelFont = (icon * 0.14).clamped(11...14).rounded()
        g.labelHeight = (g.labelFont * 1.3).rounded(.up)
        g.labelGap = (icon * 0.085).clamped(4...10).rounded()

        let originY = i.continuous ? 18 : top
        g.gridOrigin = CGPoint(x: ((area.width - CGFloat(i.columns) * g.cell.width) / 2).rounded(), y: originY)
        return g
    }

    // MARK: Slots

    func cellCenter(page: Int, slot: Int) -> CGPoint {
        let col = slot % columns
        let row = slot / columns
        let pageShift = continuous ? 0 : CGFloat(page) * pageWidth
        return CGPoint(x: pageShift + gridOrigin.x + (CGFloat(col) + 0.5) * cell.width,
                       y: gridOrigin.y + (CGFloat(row) + 0.5) * cell.height)
    }

    /// The icon's center sits above the cell center by half the label block.
    var iconOffsetY: CGFloat { -(blockHeight - iconSize) / 2 }

    func iconCenter(page: Int, slot: Int) -> CGPoint {
        let c = cellCenter(page: page, slot: slot)
        return CGPoint(x: c.x, y: c.y + iconOffsetY)
    }

    /// Nearest slot to a point in page-local content coordinates.
    func slot(atLocal p: CGPoint, limit: Int? = nil) -> Int {
        let col = Int(((p.x - gridOrigin.x) / cell.width).rounded(.down)).clamped(0...(columns - 1))
        var row = Int(((p.y - gridOrigin.y) / cell.height).rounded(.down))
        row = max(0, continuous ? row : min(row, rows - 1))
        let slot = row * columns + col
        if let limit { return min(slot, limit) }
        return slot
    }

    func contentHeight(count: Int) -> CGFloat {
        let rowsUsed = (count + columns - 1) / columns
        return gridOrigin.y + CGFloat(rowsUsed) * cell.height + 40
    }

    func maxScroll(count: Int) -> CGFloat {
        max(0, contentHeight(count: count) - container.height)
    }

    /// Converts a window point to content coordinates for the current page offset or scroll.
    func contentPoint(_ p: CGPoint, pageOffset: CGFloat, scrollY: CGFloat) -> CGPoint {
        CGPoint(x: p.x - container.minX + (continuous ? 0 : pageOffset * pageWidth),
                y: p.y - container.minY + (continuous ? scrollY : 0))
    }

    func windowPoint(_ c: CGPoint, pageOffset: CGFloat, scrollY: CGFloat) -> CGPoint {
        CGPoint(x: c.x + container.minX - (continuous ? 0 : pageOffset * pageWidth),
                y: c.y + container.minY - (continuous ? scrollY : 0))
    }

    // MARK: Page dots

    static let dotSize: CGFloat = 8
    static let dotSpacing: CGFloat = 10

    func dotIndex(at p: CGPoint, count: Int) -> Int? {
        guard !continuous, count > 1, abs(p.y - dotsCenter.y) < 14 else { return nil }
        let step = Self.dotSize + Self.dotSpacing
        let x0 = dotsCenter.x - CGFloat(count - 1) * step / 2
        let i = Int(((p.x - x0) / step).rounded())
        guard i >= 0, i < count, abs(p.x - (x0 + CGFloat(i) * step)) < step / 2 + 2 else { return nil }
        return i
    }
}

/// An open folder: a panel in the middle of the launcher with its own paged grid.
struct FolderGeometry: Equatable {
    var panel: CGRect = .zero
    var columns = 5
    var rows = 3
    var visibleRows = 1
    var cell = CGSize.zero
    var padding = CGSize(width: 26, height: 22)
    var pages = 1
    var titleCenter = CGPoint.zero
    var dotsCenter = CGPoint.zero
    var cornerRadius: CGFloat = 32

    var capacity: Int { columns * rows }

    static func make(count: Int, main g: GridGeometry) -> FolderGeometry {
        var f = FolderGeometry()
        let maxColumns = min(5, max(3, g.columns - 1))
        f.columns = min(maxColumns, max(3, count))
        f.rows = min(3, max(2, g.rows - 1))
        f.cell = g.cell
        let perPage = f.columns * f.rows
        f.pages = max(1, (count + perPage - 1) / perPage)
        f.visibleRows = f.pages > 1 ? f.rows : max(1, min(f.rows, (count + f.columns - 1) / f.columns))
        let dots: CGFloat = f.pages > 1 ? 26 : 0
        let width = CGFloat(f.columns) * f.cell.width + f.padding.width * 2
        let height = CGFloat(f.visibleRows) * f.cell.height + f.padding.height * 2 + dots
        let center = g.windowMode ? g.panel.center : CGPoint(x: g.bounds.width / 2, y: g.bounds.height / 2 + 12)
        f.panel = CGRect(center: center, size: CGSize(width: width.rounded(), height: height.rounded()))
        f.titleCenter = CGPoint(x: f.panel.midX, y: f.panel.minY - 40)
        f.dotsCenter = CGPoint(x: f.panel.width / 2, y: f.panel.height - 20)
        f.cornerRadius = min(34, g.iconSize * 0.36)
        return f
    }

    /// Panel-local content coordinates (page offset not applied).
    func cellCenter(page: Int, slot: Int) -> CGPoint {
        let col = slot % columns
        let row = slot / columns
        return CGPoint(x: CGFloat(page) * panel.width + padding.width + (CGFloat(col) + 0.5) * cell.width,
                       y: padding.height + (CGFloat(row) + 0.5) * cell.height)
    }

    func slot(atLocal p: CGPoint) -> Int {
        let col = Int(((p.x - padding.width) / cell.width).rounded(.down)).clamped(0...(columns - 1))
        let row = Int(((p.y - padding.height) / cell.height).rounded(.down)).clamped(0...(rows - 1))
        return row * columns + col
    }
}

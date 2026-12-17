import AppKit
import Observation

/// App icons pre-rendered at the exact pixel size the grid draws them, so scrolling never resamples.
@MainActor
@Observable
final class IconStore {
    private(set) var images: [String: CGImage] = [:]

    @ObservationIgnored private var pixelSize = 0
    @ObservationIgnored private var stamps: [String: Date] = [:]
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var menuIcons: [String: NSImage] = [:]

    func update(apps: [AppInfo], pointSize: CGFloat, scale: CGFloat, force: Bool = false) {
        let pixels = Int((pointSize * scale * 1.15).rounded(.up)).clamped(32...1024)
        let sizeChanged = pixels != pixelSize
        if sizeChanged || force { stamps = [:] }
        pixelSize = pixels
        let ids = Set(apps.map(\.id))
        let stale = apps.filter { app in
            images[app.id] == nil || stamps[app.id] != (app.modified ?? .distantPast)
        }
        if images.keys.contains(where: { !ids.contains($0) }) {
            images = images.filter { ids.contains($0.key) }
        }
        guard !stale.isEmpty else { return }
        generation += 1
        let gen = generation
        let appearance = NSApp.effectiveAppearance
        let jobs = stale.map { ($0.id, $0.modified ?? .distantPast) }
        Task.detached(priority: .userInitiated) {
            let rendered = IconStore.render(jobs.map(\.0), pixels: pixels, appearance: appearance)
            await MainActor.run {
                guard gen == self.generation else { return }
                var next = self.images
                for (id, image) in rendered { next[id] = image }
                for (id, stamp) in jobs { self.stamps[id] = stamp }
                self.images = next
            }
        }
    }

    func menuIcon(for app: AppInfo) -> NSImage {
        if let icon = menuIcons[app.id] { return icon }
        let icon = NSWorkspace.shared.icon(forFile: app.id)
        icon.size = NSSize(width: 16, height: 16)
        menuIcons[app.id] = icon
        return icon
    }

    nonisolated static func render(_ paths: [String], pixels: Int, appearance: NSAppearance) -> [(String, CGImage)] {
        var out = [(String, CGImage)?](repeating: nil, count: paths.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: paths.count) { i in
            guard let image = renderOne(paths[i], pixels: pixels, appearance: appearance) else { return }
            lock.lock()
            out[i] = (paths[i], image)
            lock.unlock()
        }
        return out.compactMap { $0 }
    }

    /// Calendar shows today's date, as it does in the Dock.
    func refreshCalendar() {
        guard pixelSize > 0, let id = images.keys.first(where: Self.isCalendar) else { return }
        let pixels = pixelSize
        Task.detached(priority: .utility) {
            let image = IconStore.renderCalendar(pixels: pixels, date: Date())
            await MainActor.run { if let image { self.images[id] = image } }
        }
    }

    nonisolated static func isCalendar(_ path: String) -> Bool {
        path.hasSuffix("/Calendar.app") && path.hasPrefix("/System/")
    }

    nonisolated static func renderCalendar(pixels: Int, date: Date) -> CGImage? {
        let space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        // Dark icons only when the system icon style is dark.
        let dark = (UserDefaults.standard.string(forKey: "AppleIconAppearanceTheme") ?? "").lowercased().contains("dark")
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let s = CGFloat(pixels) / 1024
        let body = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
        let squircle = NSBezierPath(roundedRect: body, xRadius: 185 * s, yRadius: 185 * s)
        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.28)
        shadow.shadowBlurRadius = 18 * s
        shadow.shadowOffset = NSSize(width: 0, height: -8 * s)
        shadow.set()
        (dark ? NSColor(srgbRed: 0.12, green: 0.12, blue: 0.13, alpha: 1) : NSColor.white).setFill()
        squircle.fill()
        NSGraphicsContext.restoreGraphicsState()

        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.setLocalizedDateFormatFromTemplate("MMM")
        let month = formatter.string(from: date).uppercased().replacingOccurrences(of: ".", with: "")
        let day = String(Calendar.current.component(.day, from: date))
        func draw(_ text: String, size: CGFloat, weight: NSFont.Weight, color: NSColor, centerY: CGFloat) {
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color]
            let string = NSAttributedString(string: text, attributes: attributes)
            let bounds = string.boundingRect(with: NSSize(width: 2000, height: 2000), options: [.usesLineFragmentOrigin])
            string.draw(at: NSPoint(x: body.midX - bounds.width / 2, y: centerY - bounds.height / 2))
        }
        draw(month, size: 150 * s, weight: .semibold, color: NSColor(srgbRed: 1, green: 0.23, blue: 0.19, alpha: 1),
             centerY: body.maxY - 190 * s)
        draw(day, size: 450 * s, weight: .regular, color: dark ? .white : NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1),
             centerY: body.midY - 70 * s)
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }

    nonisolated static func renderOne(_ path: String, pixels: Int, appearance: NSAppearance) -> CGImage? {
        if isCalendar(path) { return renderCalendar(pixels: pixels, date: Date()) }
        let icon = NSWorkspace.shared.icon(forFile: path)
        let space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.interpolationQuality = .high
        let rect = NSRect(x: 0, y: 0, width: pixels, height: pixels)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        appearance.performAsCurrentDrawingAppearance {
            icon.draw(in: rect, from: .zero, operation: .copy, fraction: 1, respectFlipped: true,
                      hints: [.interpolation: NSImageInterpolation.high.rawValue])
        }
        NSGraphicsContext.restoreGraphicsState()
        return ctx.makeImage()
    }
}

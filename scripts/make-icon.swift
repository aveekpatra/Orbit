// Draws Orbit's app icon: the Command key symbol on a white (light) or graphite (dark) squircle.
import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])

func draw(_ px: Int, dark: Bool) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    // Apple's macOS icon grid: an 824 pt squircle centred on the 1024 canvas.
    let body = NSRect(x: 100 * s, y: 100 * s, width: 824 * s, height: 824 * s)
    let squircle = NSBezierPath(roundedRect: body, xRadius: 185 * s, yRadius: 185 * s)
    let shadow = NSShadow()
    shadow.shadowColor = NSColor.black.withAlphaComponent(dark ? 0.45 : 0.22)
    shadow.shadowBlurRadius = 20 * s
    shadow.shadowOffset = NSSize(width: 0, height: -10 * s)
    NSGraphicsContext.saveGraphicsState()
    shadow.set()
    (dark ? NSColor(srgbRed: 0.13, green: 0.13, blue: 0.14, alpha: 1) : NSColor.white).setFill()
    squircle.fill()
    NSGraphicsContext.restoreGraphicsState()
    squircle.lineWidth = 2 * s
    (dark ? NSColor.white.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.08)).setStroke()
    squircle.stroke()

    let config = NSImage.SymbolConfiguration(pointSize: 460 * s, weight: .medium)
        .applying(.init(paletteColors: [dark ? .white : NSColor(srgbRed: 0.11, green: 0.11, blue: 0.12, alpha: 1)]))
    if let glyph = NSImage(systemSymbolName: "command", accessibilityDescription: nil)?.withSymbolConfiguration(config) {
        let size = glyph.size
        let rect = NSRect(x: body.midX - size.width / 2, y: body.midY - size.height / 2, width: size.width, height: size.height)
        glyph.draw(in: rect)
    }
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let iconSet = out.appendingPathComponent("AppIcon.appiconset")
try? FileManager.default.removeItem(at: iconSet)
try! FileManager.default.createDirectory(at: iconSet, withIntermediateDirectories: true)
var images: [[String: Any]] = []
for (pt, scale) in [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)] {
    // macOS app icon sets have no dark slot; the Dock tile switches at run time instead.
    let name = "icon_\(pt)x\(pt)\(scale == 2 ? "@2x" : "").png"
    try! draw(pt * scale, dark: false).write(to: iconSet.appendingPathComponent(name))
    images.append(["idiom": "mac", "size": "\(pt)x\(pt)", "scale": "\(scale)x", "filename": name])
}
let info: [String: Any] = ["author": "xcode", "version": 1]
try! JSONSerialization.data(withJSONObject: ["images": images, "info": info], options: [.prettyPrinted, .sortedKeys])
    .write(to: iconSet.appendingPathComponent("Contents.json"))

// Full-size copies for the Dock tile, swapped with the system appearance at run time.
for (name, dark) in [("DockIconLight", false), ("DockIconDark", true)] {
    let set = out.appendingPathComponent("\(name).imageset")
    try? FileManager.default.removeItem(at: set)
    try! FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
    try! draw(1024, dark: dark).write(to: set.appendingPathComponent("\(name).png"))
    let json: [String: Any] = ["images": [["idiom": "universal", "filename": "\(name).png"]], "info": info]
    try! JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys])
        .write(to: set.appendingPathComponent("Contents.json"))
}

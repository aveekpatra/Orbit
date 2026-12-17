import AppKit
import CoreImage

/// The desktop picture, blurred once per wallpaper, screen size and blur setting.
@MainActor
final class WallpaperService {
    static let shared = WallpaperService()

    private var cacheKey: String?
    private var cached: CGImage?
    private var inflightKey: String?
    private var waiting: [(CGImage?) -> Void] = []

    nonisolated private static let context = CIContext(options: [.cacheIntermediates: false])

    func image(for screen: NSScreen, blur: Double, completion: @escaping (CGImage?) -> Void) {
        guard let url = NSWorkspace.shared.desktopImageURL(for: screen) else { completion(nil); return }
        let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate?.timeIntervalSince1970 ?? 0
        let size = screen.frame.size
        let key = "\(url.path)|\(modified)|\(Int(size.width))x\(Int(size.height))|\(Int(blur * 100))"
        if key == cacheKey, let cached { completion(cached); return }
        if key == cacheKey, cached == nil, inflightKey == nil { completion(nil); return }
        waiting.append(completion)
        guard inflightKey != key else { return }
        inflightKey = key

        let options = NSWorkspace.shared.desktopImageOptions(for: screen) ?? [:]
        let allowClipping = (options[.allowClipping] as? Bool) ?? true
        let scalingRaw = (options[.imageScaling] as? NSNumber)?.uintValue ?? NSImageScaling.scaleProportionallyUpOrDown.rawValue
        let fit = !allowClipping && scalingRaw == NSImageScaling.scaleProportionallyUpOrDown.rawValue
        let fill = (options[.fillColor] as? NSColor)?.usingColorSpace(.sRGB)?.cgColor ?? CGColor(gray: 0, alpha: 1)

        Task.detached(priority: .userInitiated) {
            let image = WallpaperService.render(url: url, size: size, blur: blur, fit: fit, fill: fill)
            await MainActor.run {
                guard self.inflightKey == key else { return }
                self.inflightKey = nil
                self.cacheKey = key
                self.cached = image
                let callbacks = self.waiting
                self.waiting = []
                callbacks.forEach { $0(image) }
            }
        }
    }

    nonisolated static func render(url: URL, size: CGSize, blur: Double, fit: Bool, fill: CGColor) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0 else { return nil }
        // Blurred, one pixel per point is plenty; unblurred needs the full Retina size.
        let pixelScale: CGFloat = blur < 0.04 ? 2 : 1
        let target = CGSize(width: (size.width * pixelScale).rounded(), height: (size.height * pixelScale).rounded())
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(max(target.width, target.height)),
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else { return nil }
        let space = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: Int(target.width), height: Int(target.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.setFillColor(fill)
        ctx.fill(CGRect(origin: .zero, size: target))
        let iw = CGFloat(thumb.width), ih = CGFloat(thumb.height)
        let scale = fit ? min(target.width / iw, target.height / ih) : max(target.width / iw, target.height / ih)
        let drawSize = CGSize(width: iw * scale, height: ih * scale)
        ctx.interpolationQuality = .high
        ctx.draw(thumb, in: CGRect(x: (target.width - drawSize.width) / 2, y: (target.height - drawSize.height) / 2,
                                   width: drawSize.width, height: drawSize.height))
        guard let base = ctx.makeImage() else { return nil }
        guard blur >= 0.04 else { return base }

        let extent = CGRect(origin: .zero, size: target)
        let sigma = 6 + blur * 54
        let blurred = CIImage(cgImage: base)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: sigma)
            .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.18, kCIInputBrightnessKey: -0.015])
            .cropped(to: extent)
        return context.createCGImage(blurred, from: extent, format: .BGRA8, colorSpace: space)
    }
}

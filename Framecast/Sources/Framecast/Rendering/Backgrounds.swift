import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import AppKit

/// Built-in gradient wallpapers (generated, so no image assets are needed).
struct GradientPreset: Identifiable {
    let id: String
    let from: RGBA
    let to: RGBA
    let angle: Double

    static let all: [GradientPreset] = [
        .init(id: "Dusk", from: RGBA(hex: 0x6A5BFF), to: RGBA(hex: 0xFF6FB1), angle: 35),
        .init(id: "Ocean", from: RGBA(hex: 0x0EA5E9), to: RGBA(hex: 0x1E3A8A), angle: 120),
        .init(id: "Sunset", from: RGBA(hex: 0xFF8A00), to: RGBA(hex: 0xE52E71), angle: 45),
        .init(id: "Forest", from: RGBA(hex: 0x11998E), to: RGBA(hex: 0x38EF7D), angle: 60),
        .init(id: "Peach", from: RGBA(hex: 0xFFD3A5), to: RGBA(hex: 0xFD6585), angle: 20),
        .init(id: "Night", from: RGBA(hex: 0x0F2027), to: RGBA(hex: 0x2C5364), angle: 90),
        .init(id: "Lavender", from: RGBA(hex: 0xC471F5), to: RGBA(hex: 0xFA71CD), angle: 140),
        .init(id: "Mint", from: RGBA(hex: 0xD4FC79), to: RGBA(hex: 0x96E6A1), angle: 30),
        .init(id: "Graphite", from: RGBA(hex: 0x232526), to: RGBA(hex: 0x414345), angle: 90),
        .init(id: "Candy", from: RGBA(hex: 0xF6D365), to: RGBA(hex: 0xFDA085), angle: 75),
        .init(id: "Aurora", from: RGBA(hex: 0x00C9FF), to: RGBA(hex: 0x92FE9D), angle: 10),
        .init(id: "Plum", from: RGBA(hex: 0x41295A), to: RGBA(hex: 0x2F0743), angle: 135),
    ]

    static let solids: [RGBA] = [
        RGBA(hex: 0x111318), RGBA(hex: 0xFFFFFF), RGBA(hex: 0xF4F1EA), RGBA(hex: 0x1E293B),
        RGBA(hex: 0x6366F1), RGBA(hex: 0x10B981), RGBA(hex: 0xF59E0B), RGBA(hex: 0xEF4444),
    ]
}

enum Wallpapers {
    /// macOS's own desktop pictures, plus images the user added.
    static func systemWallpapers() -> [URL] {
        let dirs = ["/System/Library/Desktop Pictures", "/Library/Desktop Pictures"]
        let exts: Set<String> = ["jpg", "jpeg", "png", "heic"]
        var urls: [URL] = []
        for dir in dirs {
            let url = URL(fileURLWithPath: dir)
            guard let items = try? FileManager.default.contentsOfDirectory(
                at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else { continue }
            urls += items.filter { exts.contains($0.pathExtension.lowercased()) }
        }
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func thumbnail(for url: URL, maxPixel: Int = 320) -> NSImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceCreateThumbnailWithTransform: true,
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
    }
}

/// Renders (and caches) the background for a given style and canvas size.
final class BackgroundRenderer {
    private var cacheKey: String?
    private var cached: CIImage?
    private var imageCache: [String: CIImage] = [:]

    func image(for style: BackgroundStyle, canvas: CGSize, context: CIContext) -> CIImage {
        let key = "\(canvas.width)x\(canvas.height)|\(style.kind)|\(style.gradientFrom)|\(style.gradientTo)|\(style.gradientAngle)|\(style.solid)|\(style.imagePath ?? "")|\(style.imageBlur)"
        if key == cacheKey, let cached { return cached }

        let rect = CGRect(origin: .zero, size: canvas)
        var image: CIImage
        switch style.kind {
        case .solid:
            image = CIImage(color: CIColor(cgColor: style.solid.cgColor)).cropped(to: rect)
        case .gradient:
            image = gradient(style, rect: rect)
        case .image:
            if let path = style.imagePath, let wallpaper = loadImage(path) {
                image = aspectFill(wallpaper, into: rect)
                if style.imageBlur > 0 {
                    image = image.clampedToExtent()
                        .applyingGaussianBlur(sigma: style.imageBlur * canvas.height)
                        .cropped(to: rect)
                }
            } else {
                image = gradient(style, rect: rect)
            }
        }

        // Flatten once so per-frame rendering doesn't redo the blur/scale.
        if let cg = context.createCGImage(image, from: rect) {
            image = CIImage(cgImage: cg)
        }
        cacheKey = key
        cached = image
        return image
    }

    private func gradient(_ style: BackgroundStyle, rect: CGRect) -> CIImage {
        let theta = style.gradientAngle * .pi / 180
        let dir = CGPoint(x: cos(theta), y: sin(theta))
        let half = (abs(rect.width * dir.x) + abs(rect.height * dir.y)) / 2
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let filter = CIFilter.linearGradient()
        filter.point0 = CGPoint(x: c.x - dir.x * half, y: c.y - dir.y * half)
        filter.point1 = CGPoint(x: c.x + dir.x * half, y: c.y + dir.y * half)
        filter.color0 = CIColor(cgColor: style.gradientFrom.cgColor)
        filter.color1 = CIColor(cgColor: style.gradientTo.cgColor)
        return (filter.outputImage ?? CIImage.empty()).cropped(to: rect)
    }

    private func loadImage(_ path: String) -> CIImage? {
        if let image = imageCache[path] { return image }
        let url = URL(fileURLWithPath: path)
        guard let image = CIImage(contentsOf: url, options: [.applyOrientationProperty: true]) else { return nil }
        imageCache[path] = image
        return image
    }

    private func aspectFill(_ image: CIImage, into rect: CGRect) -> CIImage {
        let e = image.extent
        guard e.width > 0, e.height > 0 else { return image }
        let s = max(rect.width / e.width, rect.height / e.height)
        let scaled = image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: s, y: s)))
        let dx = (rect.width - e.width * s) / 2
        let dy = (rect.height - e.height * s) / 2
        return scaled.transformed(by: CGAffineTransform(translationX: rect.minX + dx, y: rect.minY + dy)).cropped(to: rect)
    }
}

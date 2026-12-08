import Foundation
import CoreGraphics
import CoreText
import AppKit

/// Draws text overlays into bitmaps (cached, since text rarely changes between frames).
final class TextRenderer {
    private var cache: [String: CGImage] = [:]

    func image(for overlay: TextOverlay, canvasHeight: CGFloat) -> CGImage? {
        let fontSize = max(6, overlay.fontSize * canvasHeight)
        let key = "\(overlay.text)|\(fontSize)|\(overlay.bold)|\(overlay.color)|\(overlay.style)|\(overlay.backgroundColor)"
        if let hit = cache[key] { return hit }
        if cache.count > 64 { cache.removeAll() }
        let image = Self.draw(overlay, fontSize: fontSize)
        if let image { cache[key] = image }
        return image
    }

    private static func draw(_ overlay: TextOverlay, fontSize: CGFloat) -> CGImage? {
        let font = NSFont.systemFont(ofSize: fontSize, weight: overlay.bold ? .bold : .medium)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): overlay.color.cgColor,
        ]
        let rawLines = overlay.text.components(separatedBy: "\n")
        let lines = rawLines.map { CTLineCreateWithAttributedString(NSAttributedString(string: $0.isEmpty ? " " : $0, attributes: attributes)) }

        let ascent = font.ascender
        let descent = -font.descender
        let lineHeight = ceil((ascent + descent) * 1.15)
        var maxWidth: CGFloat = 0
        for line in lines {
            maxWidth = max(maxWidth, CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)))
        }

        let padX: CGFloat, padY: CGFloat
        switch overlay.style {
        case .plain: padX = fontSize * 0.3; padY = fontSize * 0.25
        case .pill: padX = fontSize * 0.7; padY = fontSize * 0.35
        case .banner: padX = fontSize * 1.0; padY = fontSize * 0.55
        }
        let contentHeight = lineHeight * CGFloat(lines.count)
        let width = Int(ceil(maxWidth + padX * 2))
        let height = Int(ceil(contentHeight + padY * 2))
        guard width > 0, height > 0,
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }

        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        switch overlay.style {
        case .plain:
            ctx.setShadow(offset: CGSize(width: 0, height: -fontSize * 0.04), blur: fontSize * 0.2,
                          color: CGColor(gray: 0, alpha: 0.6))
        case .pill:
            let r = min(min(bounds.width, bounds.height) / 2, fontSize * 0.9)
            ctx.addPath(CGPath(roundedRect: bounds, cornerWidth: r, cornerHeight: r, transform: nil))
            ctx.setFillColor(overlay.backgroundColor.cgColor)
            ctx.fillPath()
        case .banner:
            let r = fontSize * 0.18
            ctx.addPath(CGPath(roundedRect: bounds, cornerWidth: r, cornerHeight: r, transform: nil))
            ctx.setFillColor(overlay.backgroundColor.cgColor)
            ctx.fillPath()
            // Accent bar on the left.
            ctx.setFillColor(overlay.color.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: max(2, fontSize * 0.12), height: bounds.height))
        }

        ctx.textMatrix = .identity
        for (i, line) in lines.enumerated() {
            let lineWidth = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
            let x: CGFloat = overlay.style == .banner ? padX : (CGFloat(width) - lineWidth) / 2
            let y = CGFloat(height) - padY - ascent - CGFloat(i) * lineHeight
            ctx.textPosition = CGPoint(x: x, y: y)
            CTLineDraw(line, ctx)
        }
        return ctx.makeImage()
    }
}

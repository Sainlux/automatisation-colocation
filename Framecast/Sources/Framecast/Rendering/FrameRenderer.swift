import Foundation
import CoreImage
import CoreImage.CIFilterBuiltins
import CoreVideo
import CoreMedia
import Metal

/// Everything the renderer needs to know about a project that doesn't change per frame.
final class SceneDescription: @unchecked Sendable {
    let edit: EditState
    let info: RecordingInfo
    let cursor: CursorTrack
    let screenTrackID: CMPersistentTrackID
    let cameraTrackID: CMPersistentTrackID?
    let cameraAspect: Double

    init(edit: EditState, info: RecordingInfo, cursor: CursorTrack,
         screenTrackID: CMPersistentTrackID, cameraTrackID: CMPersistentTrackID?, cameraAspect: Double) {
        self.edit = edit
        self.info = info
        self.cursor = cursor
        self.screenTrackID = screenTrackID
        self.cameraTrackID = cameraTrackID
        self.cameraAspect = cameraAspect
    }
}

/// Composes one output frame: wallpaper → screen (rounded, shadowed, zoomed) → camera → text.
final class FrameRenderer {
    static let context: CIContext = {
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: [.cacheIntermediates: false])
        }
        return CIContext(options: [.cacheIntermediates: false])
    }()

    static let colorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    private let backgrounds = BackgroundRenderer()
    private let texts = TextRenderer()

    func render(scene: SceneDescription, sourceTime t: Double, screen: CVPixelBuffer?, camera: CVPixelBuffer?,
                into output: CVPixelBuffer, canvas: CGSize) {
        let image = compose(scene: scene, t: t,
                            screen: screen.map { CIImage(cvPixelBuffer: $0) },
                            camera: camera.map { CIImage(cvPixelBuffer: $0) },
                            canvas: canvas)
        Self.context.render(image, to: output, bounds: CGRect(origin: .zero, size: canvas), colorSpace: Self.colorSpace)
    }

    func compose(scene: SceneDescription, t: Double, screen: CIImage?, camera: CIImage?, canvas: CGSize) -> CIImage {
        let edit = scene.edit
        let W = canvas.width, H = canvas.height
        let m = min(W, H)
        let full = CGRect(origin: .zero, size: canvas)

        // Layout depends on whether the project has a camera, not on whether this frame has one,
        // so a missing camera frame doesn't make the screen jump.
        let hasCamera = scene.info.hasCamera && scene.cameraTrackID != nil
        let geo = SceneGeometry.animatedLayout(
            at: t, edit: edit, canvas: canvas, screenAspect: scene.info.screenAspect,
            cameraAspect: scene.cameraAspect, hasCamera: hasCamera)

        // 1. Background
        var scene2D = backgrounds.image(for: edit.background, canvas: canvas, context: Self.context)

        // 2. Screen with shadow and rounded corners
        if let screen, geo.screenOpacity > 0.001 {
            let rect = ciRect(geo.screenRect, H: H)
            let radius = edit.background.cornerRadius * m
            if edit.background.shadow > 0 {
                let shadowRect = rect.offsetBy(dx: 0, dy: -m * 0.012)
                let shadow = roundedRect(shadowRect, radius: radius,
                                         color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.55 * edit.background.shadow))
                    .applyingGaussianBlur(sigma: m * 0.025)
                    .cropped(to: full)
                scene2D = withOpacity(shadow, geo.screenOpacity).composited(over: scene2D)
            }
            let placed = place(screen, into: rect, fill: false)
            let masked = mask(placed, rect: rect, radius: radius)
            scene2D = withOpacity(masked, geo.screenOpacity).composited(over: scene2D)

            // Click ripples (drawn on the screen layer so they follow the zoom).
            if edit.showClickEffects {
                for click in scene.cursor.clicks where t >= click.t && t < click.t + 0.5 {
                    let p = (t - click.t) / 0.5
                    let center = CGPoint(x: rect.minX + click.x * rect.width,
                                         y: rect.maxY - click.y * rect.height)
                    let r = m * (0.012 + 0.03 * p)
                    let ripple = CIFilter.radialGradient()
                    ripple.center = center
                    ripple.radius0 = Float(r * 0.75)
                    ripple.radius1 = Float(r)
                    ripple.color0 = CIColor(red: 1, green: 1, blue: 1, alpha: 0.45 * (1 - p))
                    ripple.color1 = CIColor(red: 1, green: 1, blue: 1, alpha: 0)
                    if let img = ripple.outputImage {
                        let bounds = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                        scene2D = withOpacity(img.cropped(to: bounds), geo.screenOpacity).composited(over: scene2D)
                    }
                }
            }
        }

        // 3. Zoom (applies to background + screen)
        let zoom = SceneGeometry.zoom(at: t, edit: edit, cursor: scene.cursor)
        if zoom.scale > 1.001 {
            let focus = CGPoint(x: geo.screenRect.minX + zoom.focus.x * geo.screenRect.width,
                                y: geo.screenRect.minY + zoom.focus.y * geo.screenRect.height)
            let vp = SceneGeometry.viewport(canvas: canvas, scale: zoom.scale, focus: focus)
            let vpCI = ciRect(vp, H: H)
            let transform = CGAffineTransform(translationX: -vpCI.minX, y: -vpCI.minY)
                .concatenating(CGAffineTransform(scaleX: zoom.scale, y: zoom.scale))
            scene2D = scene2D.clampedToExtent().transformed(by: transform).cropped(to: full)
        }

        // 4. Camera
        if hasCamera, let camera, geo.cameraOpacity > 0.001 {
            let rect = ciRect(geo.cameraRect, H: H)
            var cam = camera
            if edit.cameraStyle.mirror {
                let e = cam.extent
                cam = cam.transformed(by: CGAffineTransform(scaleX: -1, y: 1).translatedBy(x: -e.maxX - e.minX, y: 0))
            }
            let radius = min(geo.cameraCornerRadius, min(rect.width, rect.height) / 2)
            if edit.cameraStyle.shadow > 0 {
                let shadow = roundedRect(rect.offsetBy(dx: 0, dy: -m * 0.008), radius: radius,
                                         color: CIColor(red: 0, green: 0, blue: 0, alpha: 0.5 * edit.cameraStyle.shadow))
                    .applyingGaussianBlur(sigma: m * 0.018)
                    .cropped(to: full)
                scene2D = withOpacity(shadow, geo.cameraOpacity).composited(over: scene2D)
            }
            let bw = edit.cameraStyle.borderWidth * m
            if bw > 0.5 {
                let borderRect = rect.insetBy(dx: -bw, dy: -bw)
                let border = roundedRect(borderRect, radius: radius + bw,
                                         color: CIColor(cgColor: edit.cameraStyle.borderColor.cgColor))
                scene2D = withOpacity(border, geo.cameraOpacity).composited(over: scene2D)
            }
            let placed = place(cam, into: rect, fill: true)
            let masked = mask(placed, rect: rect, radius: radius)
            scene2D = withOpacity(masked, geo.cameraOpacity).composited(over: scene2D)
        }

        // 5. Text overlays
        for overlay in edit.texts where overlay.span.contains(t) && !overlay.text.isEmpty {
            guard let cg = texts.image(for: overlay, canvasHeight: H) else { continue }
            let fade = min(1, (t - overlay.span.start) / 0.2, (overlay.span.end - t) / 0.2)
            let img = CIImage(cgImage: cg)
            let cx = overlay.x * W
            let cy = H - overlay.y * H
            let placed = img.transformed(by: CGAffineTransform(translationX: cx - CGFloat(cg.width) / 2,
                                                                y: cy - CGFloat(cg.height) / 2))
            scene2D = withOpacity(placed, max(0, fade)).composited(over: scene2D)
        }

        return scene2D.cropped(to: full)
    }

    // MARK: Helpers

    /// Converts a top-left-origin rect to Core Image's bottom-left origin.
    private func ciRect(_ r: CGRect, H: CGFloat) -> CGRect {
        CGRect(x: r.minX, y: H - r.maxY, width: r.width, height: r.height)
    }

    /// Scales an image to fit (or fill) a rect and moves it there.
    private func place(_ image: CIImage, into rect: CGRect, fill: Bool) -> CIImage {
        let e = image.extent
        guard e.width > 0, e.height > 0, rect.width > 0, rect.height > 0 else { return CIImage.empty() }
        let sx = rect.width / e.width, sy = rect.height / e.height
        let s = fill ? max(sx, sy) : min(sx, sy)
        let w = e.width * s, h = e.height * s
        let t = CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(translationX: rect.midX - w / 2, y: rect.midY - h / 2))
        return image.transformed(by: t).cropped(to: rect)
    }

    private func roundedRect(_ rect: CGRect, radius: CGFloat, color: CIColor) -> CIImage {
        let f = CIFilter.roundedRectangleGenerator()
        f.extent = rect
        f.radius = Float(max(0, radius))
        f.color = color
        return f.outputImage ?? CIImage.empty()
    }

    private func mask(_ image: CIImage, rect: CGRect, radius: CGFloat) -> CIImage {
        guard radius > 0.5 else { return image.cropped(to: rect) }
        let maskImage = roundedRect(rect, radius: radius, color: .white)
        let f = CIFilter.blendWithAlphaMask()
        f.inputImage = image
        f.backgroundImage = CIImage.empty()
        f.maskImage = maskImage
        return (f.outputImage ?? image).cropped(to: rect)
    }

    private func withOpacity(_ image: CIImage, _ opacity: Double) -> CIImage {
        guard opacity < 0.999 else { return image }
        let f = CIFilter.colorMatrix()
        f.inputImage = image
        f.aVector = CIVector(x: 0, y: 0, z: 0, w: CGFloat(max(0, opacity)))
        return f.outputImage ?? image
    }
}

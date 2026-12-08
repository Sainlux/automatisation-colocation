import Foundation
import CoreGraphics

/// Where things go on the canvas at a given instant. All rects use a top-left origin, in pixels.
struct LayoutGeometry {
    var screenRect: CGRect
    var screenOpacity: Double
    var cameraRect: CGRect
    var cameraOpacity: Double
    var cameraCornerRadius: CGFloat

    func lerp(to other: LayoutGeometry, _ f: Double) -> LayoutGeometry {
        LayoutGeometry(
            screenRect: screenRect.lerp(to: other.screenRect, f),
            screenOpacity: screenOpacity + (other.screenOpacity - screenOpacity) * f,
            cameraRect: cameraRect.lerp(to: other.cameraRect, f),
            cameraOpacity: cameraOpacity + (other.cameraOpacity - cameraOpacity) * f,
            cameraCornerRadius: cameraCornerRadius + (other.cameraCornerRadius - cameraCornerRadius) * f)
    }
}

extension CGRect {
    func lerp(to other: CGRect, _ f: Double) -> CGRect {
        let f = CGFloat(f)
        return CGRect(
            x: minX + (other.minX - minX) * f,
            y: minY + (other.minY - minY) * f,
            width: width + (other.width - width) * f,
            height: height + (other.height - height) * f)
    }

    /// Largest rect with `aspect` (w/h) that fits inside self, centered.
    func fitting(aspect: Double) -> CGRect {
        guard width > 0, height > 0, aspect > 0 else { return self }
        if width / height > aspect {
            let w = height * aspect
            return CGRect(x: midX - w / 2, y: minY, width: w, height: height)
        } else {
            let h = width / aspect
            return CGRect(x: minX, y: midY - h / 2, width: width, height: h)
        }
    }
}

/// Smoothstep easing.
func ease(_ x: Double) -> Double {
    let t = min(max(x, 0), 1)
    return t * t * (3 - 2 * t)
}

enum SceneGeometry {
    static let layoutTransition = 0.45

    static func layoutGeometry(layout: CameraLayout, edit: EditState, canvas: CGSize,
                               screenAspect: Double, cameraAspect: Double, hasCamera: Bool) -> LayoutGeometry {
        let W = canvas.width, H = canvas.height
        let m = min(W, H)
        let pad = edit.background.padding * m
        let full = CGRect(origin: .zero, size: canvas)
        let screenCorner = edit.background.cornerRadius * m

        // Default: screen centered with padding.
        let centeredScreen = full.insetBy(dx: pad, dy: pad).fitting(aspect: screenAspect)

        // Bubble rect (also used as the "hidden" camera position so layouts fade smoothly).
        let d = layout.size * m
        let bubbleSize: CGSize
        let bubbleRadius: CGFloat
        switch edit.cameraStyle.shape {
        case .circle:
            bubbleSize = CGSize(width: d, height: d); bubbleRadius = d / 2
        case .roundedRect:
            bubbleSize = CGSize(width: d * min(max(cameraAspect, 1), 1.5), height: d); bubbleRadius = d * 0.16
        case .square:
            bubbleSize = CGSize(width: d, height: d); bubbleRadius = d * 0.06
        }
        let margin = max(pad * 0.5, m * 0.03)
        let bubbleOrigin: CGPoint
        switch layout.corner {
        case .topLeft: bubbleOrigin = CGPoint(x: margin, y: margin)
        case .topRight: bubbleOrigin = CGPoint(x: W - margin - bubbleSize.width, y: margin)
        case .bottomLeft: bubbleOrigin = CGPoint(x: margin, y: H - margin - bubbleSize.height)
        case .bottomRight: bubbleOrigin = CGPoint(x: W - margin - bubbleSize.width, y: H - margin - bubbleSize.height)
        }
        let bubble = CGRect(origin: bubbleOrigin, size: bubbleSize)

        let kind = hasCamera ? layout.kind : .screenOnly
        switch kind {
        case .bubble:
            return LayoutGeometry(screenRect: centeredScreen, screenOpacity: 1,
                                  cameraRect: bubble, cameraOpacity: 1, cameraCornerRadius: bubbleRadius)

        case .screenOnly:
            return LayoutGeometry(screenRect: centeredScreen, screenOpacity: 1,
                                  cameraRect: bubble, cameraOpacity: 0, cameraCornerRadius: bubbleRadius)

        case .cameraOnly:
            let cam = full.insetBy(dx: pad, dy: pad)
            return LayoutGeometry(screenRect: centeredScreen, screenOpacity: 0,
                                  cameraRect: cam, cameraOpacity: 1, cameraCornerRadius: screenCorner)

        case .sideBySide:
            let gap = max(pad * 0.6, m * 0.02)
            if W >= H {
                // Camera column on one side, screen on the other.
                let camWidth = (W - pad * 2 - gap) * 0.3
                let screenRegionWidth = W - pad * 2 - gap - camWidth
                let screenX = layout.cameraOnLeft ? pad + camWidth + gap : pad
                let camX = layout.cameraOnLeft ? pad : pad + screenRegionWidth + gap
                let screenRegion = CGRect(x: screenX, y: pad, width: screenRegionWidth, height: H - pad * 2)
                let screen = screenRegion.fitting(aspect: screenAspect)
                let cam = CGRect(x: camX, y: screen.minY, width: camWidth, height: screen.height)
                return LayoutGeometry(screenRect: screen, screenOpacity: 1,
                                      cameraRect: cam, cameraOpacity: 1, cameraCornerRadius: screenCorner)
            } else {
                // Vertical canvas: screen on top, camera below.
                let camHeight = (H - pad * 2 - gap) * 0.4
                let screenRegion = CGRect(x: pad, y: pad, width: W - pad * 2, height: H - pad * 2 - gap - camHeight)
                let screen = screenRegion.fitting(aspect: screenAspect)
                let cam = CGRect(x: pad, y: screenRegion.maxY + gap, width: W - pad * 2, height: camHeight)
                return LayoutGeometry(screenRect: screen, screenOpacity: 1,
                                      cameraRect: cam, cameraOpacity: 1, cameraCornerRadius: screenCorner)
            }
        }
    }

    /// Layout at time `t`, animated across layout changes.
    static func animatedLayout(at t: Double, edit: EditState, canvas: CGSize,
                               screenAspect: Double, cameraAspect: Double, hasCamera: Bool) -> LayoutGeometry {
        func geo(_ layout: CameraLayout) -> LayoutGeometry {
            layoutGeometry(layout: layout, edit: edit, canvas: canvas,
                           screenAspect: screenAspect, cameraAspect: cameraAspect, hasCamera: hasCamera)
        }
        let current = geo(edit.layout(at: t))
        // Most recent layout boundary at or before t.
        let boundaries = edit.layoutSegments.flatMap { [$0.span.start, $0.span.end] }.filter { $0 <= t }
        guard let b = boundaries.max(), t - b < layoutTransition, b > 0 else { return current }
        let previousLayout = edit.layout(at: b - 0.0001)
        if previousLayout == edit.layout(at: t) { return current }
        let f = ease((t - b) / layoutTransition)
        return geo(previousLayout).lerp(to: current, f)
    }

    /// Zoom factor and focus point (normalized to the screen recording) at time `t`.
    static func zoom(at t: Double, edit: EditState, cursor: CursorTrack) -> (scale: Double, focus: CGPoint) {
        var best: (scale: Double, focus: CGPoint) = (1, CGPoint(x: 0.5, y: 0.5))
        for z in edit.zooms where z.span.contains(t) {
            let ramp = min(0.6, z.span.duration / 3)
            let f = ramp > 0 ? min(ease((t - z.span.start) / ramp), ease((z.span.end - t) / ramp)) : 1
            let scale = 1 + (z.scale - 1) * f
            var focus = CGPoint(x: z.focusX, y: z.focusY)
            if z.followCursor, let p = cursor.smoothedPosition(at: t) {
                focus = CGPoint(x: min(max(p.x, 0), 1), y: min(max(p.y, 0), 1))
            }
            if scale > best.scale { best = (scale, focus) }
        }
        return best
    }

    /// Visible part of the canvas (top-left origin) for a zoom into `focus` (canvas pixels).
    static func viewport(canvas: CGSize, scale: Double, focus: CGPoint) -> CGRect {
        let s = max(scale, 1)
        let vw = canvas.width / s, vh = canvas.height / s
        let cx = min(max(focus.x, vw / 2), canvas.width - vw / 2)
        let cy = min(max(focus.y, vh / 2), canvas.height - vh / 2)
        return CGRect(x: cx - vw / 2, y: cy - vh / 2, width: vw, height: vh)
    }

    /// Suggests zooms around clusters of clicks (Screen Studio–style auto zoom).
    static func autoZooms(from clicks: [ClickEvent], duration: Double) -> [ZoomSegment] {
        var result: [ZoomSegment] = []
        var cluster: [ClickEvent] = []
        func flush() {
            guard let first = cluster.first, let last = cluster.last else { return }
            let start = max(0, first.t - 0.8)
            let end = min(duration, last.t + 1.8)
            let fx = cluster.map(\.x).reduce(0, +) / Double(cluster.count)
            let fy = cluster.map(\.y).reduce(0, +) / Double(cluster.count)
            if end - start > 1 {
                result.append(ZoomSegment(span: TimeSpan(start: start, end: end), scale: 1.8,
                                          focusX: fx, focusY: fy, followCursor: true))
            }
            cluster.removeAll()
        }
        for click in clicks.sorted(by: { $0.t < $1.t }) {
            if let last = cluster.last, click.t - last.t > 2.5 { flush() }
            cluster.append(click)
        }
        flush()
        // Merge overlapping suggestions.
        var merged: [ZoomSegment] = []
        for z in result {
            if var last = merged.last, z.span.start <= last.span.end {
                last.span.end = max(last.span.end, z.span.end)
                merged[merged.count - 1] = last
            } else {
                merged.append(z)
            }
        }
        return merged
    }
}

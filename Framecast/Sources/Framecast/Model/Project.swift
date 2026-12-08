import Foundation
import CoreGraphics

// MARK: - Basic value types

struct RGBA: Codable, Hashable {
    var r: Double
    var g: Double
    var b: Double
    var a: Double = 1

    static let white = RGBA(r: 1, g: 1, b: 1)
    static let black = RGBA(r: 0, g: 0, b: 0)

    init(r: Double, g: Double, b: Double, a: Double = 1) {
        self.r = r; self.g = g; self.b = b; self.a = a
    }

    init(hex: UInt32, alpha: Double = 1) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
        a = alpha
    }

    var cgColor: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
}

/// A time range in seconds, measured on the *source* timeline (the raw recording).
struct TimeSpan: Codable, Hashable {
    var start: Double
    var end: Double

    var duration: Double { max(0, end - start) }
    func contains(_ t: Double) -> Bool { t >= start && t < end }
}

// MARK: - Recording metadata (written once, at the end of a recording)

struct CursorSample: Codable, Hashable {
    /// Seconds since the start of the recording.
    var t: Double
    /// Position normalized to the captured area, origin top-left (0...1).
    var x: Double
    var y: Double
}

struct ClickEvent: Codable, Hashable {
    var t: Double
    var x: Double
    var y: Double
}

struct CursorTrack: Codable {
    var samples: [CursorSample] = []
    var clicks: [ClickEvent] = []

    /// Smoothed cursor position around time `t` (simple windowed average),
    /// which gives a gentle "camera follows the cursor" feel.
    func smoothedPosition(at t: Double, window: Double = 0.35) -> CGPoint? {
        guard !samples.isEmpty else { return nil }
        let lo = lowerBound(t - window)
        let hi = lowerBound(t + 0.0001)
        if lo >= hi {
            let s = samples[min(max(hi - 1, 0), samples.count - 1)]
            return CGPoint(x: s.x, y: s.y)
        }
        var sx = 0.0, sy = 0.0
        for i in lo..<hi { sx += samples[i].x; sy += samples[i].y }
        let n = Double(hi - lo)
        return CGPoint(x: sx / n, y: sy / n)
    }

    private func lowerBound(_ t: Double) -> Int {
        var lo = 0, hi = samples.count
        while lo < hi {
            let mid = (lo + hi) / 2
            if samples[mid].t < t { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}

struct RecordingInfo: Codable {
    var createdAt: Date
    var duration: Double
    /// Pixel size of the screen recording.
    var screenWidth: Double
    var screenHeight: Double
    var hasCamera: Bool
    var hasMicrophone: Bool
    var hasSystemAudio: Bool

    var screenAspect: Double { screenHeight > 0 ? screenWidth / screenHeight : 16.0 / 9.0 }
}

// MARK: - Edit state (everything the editor can change)

enum BackgroundKind: String, Codable, CaseIterable, Identifiable {
    case gradient, solid, image
    var id: String { rawValue }
    var label: String {
        switch self {
        case .gradient: "Gradient"
        case .solid: "Color"
        case .image: "Wallpaper"
        }
    }
}

struct BackgroundStyle: Codable, Equatable {
    var kind: BackgroundKind = .gradient
    var gradientFrom = RGBA(hex: 0x6A5BFF)
    var gradientTo = RGBA(hex: 0xFF6FB1)
    /// Gradient angle in degrees (0 = left→right, 90 = bottom→top).
    var gradientAngle: Double = 35
    var solid = RGBA(hex: 0x111318)
    var imagePath: String? = nil
    /// Gaussian blur radius applied to wallpaper images, as a fraction of canvas height.
    var imageBlur: Double = 0
    /// Padding around the screen, as a fraction of the smaller canvas side.
    var padding: Double = 0.07
    /// Corner radius of the screen, as a fraction of the smaller canvas side.
    var cornerRadius: Double = 0.018
    var shadow: Double = 0.6
}

enum AspectRatio: String, Codable, CaseIterable, Identifiable {
    case wide = "16:9", vertical = "9:16", square = "1:1", classic = "4:3", auto = "Auto"
    var id: String { rawValue }

    /// Canvas size at "1080p" for this aspect ratio.
    func baseSize(screenAspect: Double) -> CGSize {
        switch self {
        case .wide: CGSize(width: 1920, height: 1080)
        case .vertical: CGSize(width: 1080, height: 1920)
        case .square: CGSize(width: 1080, height: 1080)
        case .classic: CGSize(width: 1440, height: 1080)
        case .auto:
            screenAspect >= 1
                ? CGSize(width: (1080 * screenAspect).rounded(.down).evenRounded, height: 1080)
                : CGSize(width: 1080, height: (1080 / screenAspect).rounded(.down).evenRounded)
        }
    }
}

extension Double {
    /// Video encoders want even dimensions.
    var evenRounded: Double { (self / 2).rounded() * 2 }
}

enum CameraLayoutKind: String, Codable, CaseIterable, Identifiable {
    case bubble, sideBySide, cameraOnly, screenOnly
    var id: String { rawValue }
    var label: String {
        switch self {
        case .bubble: "Bubble"
        case .sideBySide: "Side by side"
        case .cameraOnly: "Camera only"
        case .screenOnly: "Screen only"
        }
    }
    var symbol: String {
        switch self {
        case .bubble: "person.crop.circle"
        case .sideBySide: "rectangle.split.2x1"
        case .cameraOnly: "person.crop.rectangle"
        case .screenOnly: "display"
        }
    }
}

enum Corner: String, Codable, CaseIterable, Identifiable {
    case topLeft, topRight, bottomLeft, bottomRight
    var id: String { rawValue }
    var label: String {
        switch self {
        case .topLeft: "Top left"
        case .topRight: "Top right"
        case .bottomLeft: "Bottom left"
        case .bottomRight: "Bottom right"
        }
    }
}

struct CameraLayout: Codable, Equatable {
    var kind: CameraLayoutKind = .bubble
    var corner: Corner = .bottomRight
    /// Bubble diameter / width as a fraction of the smaller canvas side.
    var size: Double = 0.26
    /// For side-by-side: camera on the left instead of the right.
    var cameraOnLeft: Bool = false
}

enum CameraShape: String, Codable, CaseIterable, Identifiable {
    case circle, roundedRect, square
    var id: String { rawValue }
    var label: String {
        switch self {
        case .circle: "Circle"
        case .roundedRect: "Rounded"
        case .square: "Square"
        }
    }
}

struct CameraStyle: Codable, Equatable {
    var shape: CameraShape = .circle
    var mirror: Bool = true
    var borderWidth: Double = 0.004
    var borderColor = RGBA.white
    var shadow: Double = 0.5
}

/// A section of the timeline that uses a different camera layout than the default.
struct LayoutSegment: Codable, Identifiable, Equatable {
    var id = UUID()
    var span: TimeSpan
    var layout: CameraLayout
}

struct ZoomSegment: Codable, Identifiable, Equatable {
    var id = UUID()
    var span: TimeSpan
    var scale: Double = 2.0
    /// Focus point normalized to the screen recording (origin top-left).
    var focusX: Double = 0.5
    var focusY: Double = 0.5
    /// Follow the recorded cursor instead of a fixed focus point.
    var followCursor: Bool = true
}

enum TextStyleKind: String, Codable, CaseIterable, Identifiable {
    case plain, pill, banner
    var id: String { rawValue }
    var label: String {
        switch self {
        case .plain: "Plain"
        case .pill: "Pill"
        case .banner: "Banner"
        }
    }
}

struct TextOverlay: Codable, Identifiable, Equatable {
    var id = UUID()
    var span: TimeSpan
    var text: String = "Your text"
    /// Center of the text, normalized to the canvas (origin top-left).
    var x: Double = 0.5
    var y: Double = 0.12
    /// Font size as a fraction of canvas height.
    var fontSize: Double = 0.055
    var bold: Bool = true
    var color = RGBA.white
    var style: TextStyleKind = .pill
    var backgroundColor = RGBA(r: 0, g: 0, b: 0, a: 0.65)
}

struct AudioSettings: Codable, Equatable {
    var microphoneVolume: Double = 1
    var systemVolume: Double = 0.8
    var microphoneMuted = false
    var systemMuted = false
}

struct EditState: Codable, Equatable {
    var aspect: AspectRatio = .wide
    var background = BackgroundStyle()
    var cameraLayout = CameraLayout()
    var cameraStyle = CameraStyle()
    var layoutSegments: [LayoutSegment] = []
    var zooms: [ZoomSegment] = []
    var texts: [TextOverlay] = []
    /// Sections of the source recording removed from the final video.
    var cuts: [TimeSpan] = []
    var audio = AudioSettings()
    var showClickEffects = true

    /// Sections of the source that remain after cuts, in order.
    func keptSpans(duration: Double) -> [TimeSpan] {
        let sorted = cuts
            .map { TimeSpan(start: max(0, $0.start), end: min(duration, $0.end)) }
            .filter { $0.duration > 0.001 }
            .sorted { $0.start < $1.start }
        var result: [TimeSpan] = []
        var cursor = 0.0
        for cut in sorted {
            if cut.start > cursor + 0.001 { result.append(TimeSpan(start: cursor, end: cut.start)) }
            cursor = max(cursor, cut.end)
        }
        if duration > cursor + 0.001 { result.append(TimeSpan(start: cursor, end: duration)) }
        return result
    }

    func layout(at t: Double) -> CameraLayout {
        layoutSegments.last(where: { $0.span.contains(t) })?.layout ?? cameraLayout
    }
}

/// What is written to project.json inside a `.framecast` folder.
struct ProjectFile: Codable {
    var version = 1
    var name: String
    var info: RecordingInfo
    var edit = EditState()
}

/// File layout of a `.framecast` project folder.
struct ProjectBundle: Identifiable, Hashable {
    let url: URL
    var id: URL { url }

    var projectJSON: URL { url.appendingPathComponent("project.json") }
    var cursorJSON: URL { url.appendingPathComponent("cursor.json") }
    var screenMovie: URL { url.appendingPathComponent("screen.mov") }
    var cameraMovie: URL { url.appendingPathComponent("camera.mov") }
    var micAudio: URL { url.appendingPathComponent("mic.m4a") }
    var thumbnail: URL { url.appendingPathComponent("thumbnail.jpg") }

    func load() throws -> ProjectFile {
        let data = try Data(contentsOf: projectJSON)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ProjectFile.self, from: data)
    }

    func save(_ project: ProjectFile) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(project).write(to: projectJSON, options: .atomic)
    }

    func loadCursor() -> CursorTrack {
        guard let data = try? Data(contentsOf: cursorJSON),
              let track = try? JSONDecoder().decode(CursorTrack.self, from: data) else { return CursorTrack() }
        return track
    }

    func saveCursor(_ track: CursorTrack) throws {
        try JSONEncoder().encode(track).write(to: cursorJSON, options: .atomic)
    }
}

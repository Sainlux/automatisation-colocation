import Foundation
import ScreenCaptureKit
import AVFoundation
import AppKit

/// Something the user can record: a whole display or a single window.
enum CaptureSource: Identifiable, Hashable {
    case display(SCDisplay)
    case window(SCWindow)

    var id: String {
        switch self {
        case .display(let d): "display-\(d.displayID)"
        case .window(let w): "window-\(w.windowID)"
        }
    }

    @MainActor var title: String {
        switch self {
        case .display(let d):
            let name = NSScreen.screens.first(where: { $0.displayID == d.displayID })?.localizedName
            return name ?? "Display \(d.displayID)"
        case .window(let w):
            let app = w.owningApplication?.applicationName ?? "Window"
            if let title = w.title, !title.isEmpty { return "\(app) — \(title)" }
            return app
        }
    }

    /// Frame in global coordinates, origin at the top-left of the main display.
    var globalFrame: CGRect {
        switch self {
        case .display(let d): CGDisplayBounds(d.displayID)
        case .window(let w): w.frame
        }
    }

    static func == (lhs: CaptureSource, rhs: CaptureSource) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

extension NSScreen {
    var displayID: CGDirectDisplayID {
        (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

enum ShareableContent {
    /// Displays and on-screen windows that can be recorded (our own windows excluded).
    static func load() async throws -> (sources: [CaptureSource], content: SCShareableContent) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let myPID = ProcessInfo.processInfo.processIdentifier
        let displays = content.displays.map(CaptureSource.display)
        let windows = content.windows
            .filter { w in
                w.owningApplication?.processID != myPID
                    && w.windowLayer == 0
                    && w.frame.width > 120 && w.frame.height > 80
                    && w.owningApplication != nil
            }
            .sorted { ($0.owningApplication?.applicationName ?? "") < ($1.owningApplication?.applicationName ?? "") }
            .map(CaptureSource.window)
        return (displays + windows, content)
    }
}

/// Records the screen (and optionally system audio) with ScreenCaptureKit.
final class ScreenCapture: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    private var stream: SCStream?
    private let writer: TrackWriter
    private let sampleQueue = DispatchQueue(label: "framecast.screen.samples", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "framecast.screen.audio", qos: .userInteractive)
    var onError: ((Error) -> Void)?

    let pixelSize: CGSize
    let filter: SCContentFilter
    let configuration: SCStreamConfiguration

    /// Builds the filter and configuration for a source.
    static func make(source: CaptureSource, content: SCShareableContent, systemAudio: Bool,
                     showCursor: Bool) -> (SCContentFilter, SCStreamConfiguration, CGSize) {
        let filter: SCContentFilter
        switch source {
        case .display(let display):
            // Hide Framecast's own windows (control bar, camera bubble) from the recording.
            let me = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            filter = SCContentFilter(display: display, excludingApplications: me, exceptingWindows: [])
        case .window(let window):
            filter = SCContentFilter(desktopIndependentWindow: window)
        }

        let info = SCShareableContent.info(for: filter)
        let scale = CGFloat(info.pointPixelScale)
        var width = Int(info.contentRect.width * scale)
        var height = Int(info.contentRect.height * scale)
        // Keep dimensions even and within what the HEVC encoder accepts.
        let maxSide = 7680
        if max(width, height) > maxSide {
            let f = Double(maxSide) / Double(max(width, height))
            width = Int(Double(width) * f); height = Int(Double(height) * f)
        }
        width -= width % 2; height -= height % 2

        let config = SCStreamConfiguration()
        config.width = width
        config.height = height
        config.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        config.queueDepth = 6
        config.pixelFormat = kCVPixelFormatType_32BGRA
        config.colorSpaceName = CGColorSpace.sRGB
        config.showsCursor = showCursor
        config.capturesAudio = systemAudio
        config.excludesCurrentProcessAudio = true
        config.sampleRate = 48_000
        config.channelCount = 2
        return (filter, config, CGSize(width: width, height: height))
    }

    init(filter: SCContentFilter, configuration: SCStreamConfiguration, pixelSize: CGSize, writer: TrackWriter) {
        self.filter = filter
        self.configuration = configuration
        self.pixelSize = pixelSize
        self.writer = writer
    }

    func start() async throws {
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: sampleQueue)
        if configuration.capturesAudio {
            try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        }
        try await stream.startCapture()
        self.stream = stream
    }

    func stop() async {
        guard let stream else { return }
        try? await stream.stopCapture()
        self.stream = nil
    }

    // MARK: SCStreamOutput

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }
        if type == .screen {
            guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
                    as? [[SCStreamFrameInfo: Any]],
                  let statusRaw = attachments.first?[.status] as? Int,
                  let status = SCFrameStatus(rawValue: statusRaw),
                  status == .complete,
                  let pixelBuffer = sampleBuffer.imageBuffer else { return }
            writer.appendVideo(pixelBuffer, hostTime: sampleBuffer.presentationTimeStamp)
        } else if type == .audio {
            writer.appendAudio(sampleBuffer)
        }
    }

    // MARK: SCStreamDelegate

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        NSLog("Framecast: screen capture stopped: \(error)")
        onError?(error)
    }
}

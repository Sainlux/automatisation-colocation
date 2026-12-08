import Foundation
import AVFoundation
import CoreVideo

#if compiler(>=6.0)
typealias PixelBufferAttributes = [String: any Sendable]
#else
typealias PixelBufferAttributes = [String: Any]
#endif

/// One instruction per kept section of the recording. It knows where that section
/// starts on the source timeline so overlays, zooms and layouts stay in source time.
final class FramecastInstruction: NSObject, AVVideoCompositionInstructionProtocol, @unchecked Sendable {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID: CMPersistentTrackID = kCMPersistentTrackID_Invalid

    let sourceStart: Double
    let scene: SceneDescription

    init(timeRange: CMTimeRange, sourceStart: Double, scene: SceneDescription) {
        self.timeRange = timeRange
        self.sourceStart = sourceStart
        self.scene = scene
        var ids: [NSValue] = [NSNumber(value: scene.screenTrackID)]
        if let cam = scene.cameraTrackID { ids.append(NSNumber(value: cam)) }
        self.requiredSourceTrackIDs = ids
    }
}

/// Custom AVFoundation compositor that renders frames with `FrameRenderer`.
/// The same class powers the editor preview (AVPlayer) and the export (AVAssetExportSession).
final class FramecastCompositor: NSObject, AVVideoCompositing, @unchecked Sendable {
    private let renderQueue = DispatchQueue(label: "framecast.compositor", qos: .userInitiated)
    private let renderer = FrameRenderer()
    private var cancelled = false
    private let lock = NSLock()

    var sourcePixelBufferAttributes: PixelBufferAttributes? {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
         kCVPixelBufferMetalCompatibilityKey as String: true]
    }

    var requiredPixelBufferAttributesForRenderContext: PixelBufferAttributes {
        [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
         kCVPixelBufferMetalCompatibilityKey as String: true]
    }

    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        renderQueue.async { [self] in
            lock.lock()
            let wasCancelled = cancelled
            lock.unlock()
            if wasCancelled {
                request.finishCancelledRequest()
                return
            }
            guard let instruction = request.videoCompositionInstruction as? FramecastInstruction,
                  let output = request.renderContext.newPixelBuffer() else {
                request.finish(with: NSError(domain: "Framecast", code: 1,
                                             userInfo: [NSLocalizedDescriptionKey: "Missing instruction or buffer"]))
                return
            }
            let scene = instruction.scene
            let offset = CMTimeSubtract(request.compositionTime, instruction.timeRange.start).seconds
            let sourceTime = instruction.sourceStart + offset
            let screen = request.sourceFrame(byTrackID: scene.screenTrackID)
            let camera = scene.cameraTrackID.flatMap { request.sourceFrame(byTrackID: $0) }
            autoreleasepool {
                renderer.render(scene: scene, sourceTime: sourceTime, screen: screen, camera: camera,
                                into: output, canvas: request.renderContext.size)
            }
            request.finish(withComposedVideoFrame: output)
        }
    }

    func cancelAllPendingVideoCompositionRequests() {
        lock.lock(); cancelled = true; lock.unlock()
        renderQueue.async { [self] in
            lock.lock(); cancelled = false; lock.unlock()
        }
    }
}

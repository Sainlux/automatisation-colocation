import Foundation
import AVFoundation

/// Maps between the source timeline (the raw recording, where all edits live)
/// and the output timeline (the source with cuts removed).
struct TimeMap {
    let kept: [TimeSpan]

    var outputDuration: Double { kept.reduce(0) { $0 + $1.duration } }

    func outputTime(forSource s: Double) -> Double {
        var acc = 0.0
        for span in kept {
            if s < span.start { return acc }
            if s < span.end { return acc + (s - span.start) }
            acc += span.duration
        }
        return acc
    }

    func sourceTime(forOutput o: Double) -> Double {
        var acc = 0.0
        for span in kept {
            if o < acc + span.duration { return span.start + (o - acc) }
            acc += span.duration
        }
        return kept.last?.end ?? 0
    }

    /// True if the source time falls inside a cut.
    func isCut(_ s: Double) -> Bool { !kept.contains { $0.contains(s) } }
}

/// The AVFoundation objects needed to play or export a project.
final class BuiltComposition {
    let composition: AVComposition
    let timeMap: TimeMap
    let screenTrackID: CMPersistentTrackID
    let cameraTrackID: CMPersistentTrackID?
    let micTrackID: CMPersistentTrackID?
    let systemTrackID: CMPersistentTrackID?
    let cameraAspect: Double

    init(composition: AVComposition, timeMap: TimeMap, screenTrackID: CMPersistentTrackID,
         cameraTrackID: CMPersistentTrackID?, micTrackID: CMPersistentTrackID?,
         systemTrackID: CMPersistentTrackID?, cameraAspect: Double) {
        self.composition = composition
        self.timeMap = timeMap
        self.screenTrackID = screenTrackID
        self.cameraTrackID = cameraTrackID
        self.micTrackID = micTrackID
        self.systemTrackID = systemTrackID
        self.cameraAspect = cameraAspect
    }

    /// Builds the video composition for the current edit state. Cheap, so the editor
    /// rebuilds it whenever the user changes something.
    func videoComposition(edit: EditState, info: RecordingInfo, cursor: CursorTrack,
                          renderSize: CGSize, frameRate: Int32) -> AVVideoComposition {
        let scene = SceneDescription(edit: edit, info: info, cursor: cursor,
                                     screenTrackID: screenTrackID, cameraTrackID: cameraTrackID,
                                     cameraAspect: cameraAspect)
        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = FramecastCompositor.self
        vc.renderSize = renderSize
        vc.frameDuration = CMTime(value: 1, timescale: frameRate)
        var instructions: [FramecastInstruction] = []
        var cursorTime = CMTime.zero
        for span in timeMap.kept {
            let duration = CMTime(seconds: span.duration, preferredTimescale: 600)
            instructions.append(FramecastInstruction(
                timeRange: CMTimeRange(start: cursorTime, duration: duration),
                sourceStart: span.start, scene: scene))
            cursorTime = CMTimeAdd(cursorTime, duration)
        }
        // Make sure the last instruction reaches the end of the composition exactly.
        let end = composition.duration
        while let last = instructions.last, last.timeRange.start >= end, instructions.count > 1 {
            instructions.removeLast()
        }
        if let last = instructions.popLast() {
            let range = CMTimeRange(start: last.timeRange.start, end: end > last.timeRange.start ? end : last.timeRange.end)
            instructions.append(FramecastInstruction(timeRange: range, sourceStart: last.sourceStart, scene: scene))
        }
        vc.instructions = instructions
        return vc
    }

    func audioMix(_ audio: AudioSettings) -> AVAudioMix {
        let mix = AVMutableAudioMix()
        var params: [AVMutableAudioMixInputParameters] = []
        if let id = micTrackID, let track = composition.track(withTrackID: id) {
            let p = AVMutableAudioMixInputParameters(track: track)
            p.setVolume(Float(audio.microphoneMuted ? 0 : audio.microphoneVolume), at: .zero)
            params.append(p)
        }
        if let id = systemTrackID, let track = composition.track(withTrackID: id) {
            let p = AVMutableAudioMixInputParameters(track: track)
            p.setVolume(Float(audio.systemMuted ? 0 : audio.systemVolume), at: .zero)
            params.append(p)
        }
        mix.inputParameters = params
        return mix
    }
}

enum CompositionBuilder {
    enum BuildError: LocalizedError {
        case noScreenTrack
        var errorDescription: String? { "The recording has no video." }
    }

    static func build(bundle: ProjectBundle, info: RecordingInfo, edit: EditState) async throws -> BuiltComposition {
        let composition = AVMutableComposition()
        let screenAsset = AVURLAsset(url: bundle.screenMovie)
        guard let screenSource = try await screenAsset.loadTracks(withMediaType: .video).first else {
            throw BuildError.noScreenTrack
        }
        let screenDuration = try await screenAsset.load(.duration).seconds
        let duration = min(info.duration, screenDuration > 0 ? screenDuration : info.duration)
        let kept = edit.keptSpans(duration: duration)
        let timeMap = TimeMap(kept: kept)

        func addTrack(_ source: AVAssetTrack, type: AVMediaType) async throws -> CMPersistentTrackID? {
            guard let track = composition.addMutableTrack(withMediaType: type,
                                                          preferredTrackID: kCMPersistentTrackID_Invalid) else { return nil }
            let available = try await source.load(.timeRange)
            var at = CMTime.zero
            for span in kept {
                let range = CMTimeRange(start: CMTime(seconds: span.start, preferredTimescale: 600),
                                        duration: CMTime(seconds: span.duration, preferredTimescale: 600))
                let clipped = range.intersection(available)
                if clipped.duration > .zero {
                    // Keep the clip where it belongs relative to the span start.
                    let lead = CMTimeSubtract(clipped.start, range.start)
                    try track.insertTimeRange(clipped, of: source, at: CMTimeAdd(at, lead))
                }
                at = CMTimeAdd(at, range.duration)
            }
            return track.trackID
        }

        guard let screenID = try await addTrack(screenSource, type: .video) else { throw BuildError.noScreenTrack }

        var systemID: CMPersistentTrackID?
        if info.hasSystemAudio, let audio = try await screenAsset.loadTracks(withMediaType: .audio).first {
            systemID = try await addTrack(audio, type: .audio)
        }

        var cameraID: CMPersistentTrackID?
        var cameraAspect = 16.0 / 9.0
        if info.hasCamera {
            let cameraAsset = AVURLAsset(url: bundle.cameraMovie)
            if let cam = try? await cameraAsset.loadTracks(withMediaType: .video).first {
                cameraID = try await addTrack(cam, type: .video)
                let size = try await cam.load(.naturalSize)
                if size.height > 0 { cameraAspect = size.width / size.height }
            }
        }

        var micID: CMPersistentTrackID?
        if info.hasMicrophone {
            let micAsset = AVURLAsset(url: bundle.micAudio)
            if let mic = try? await micAsset.loadTracks(withMediaType: .audio).first {
                micID = try await addTrack(mic, type: .audio)
            }
        }

        return BuiltComposition(
            composition: composition.copy() as! AVComposition,
            timeMap: timeMap, screenTrackID: screenID, cameraTrackID: cameraID,
            micTrackID: micID, systemTrackID: systemID, cameraAspect: cameraAspect)
    }
}

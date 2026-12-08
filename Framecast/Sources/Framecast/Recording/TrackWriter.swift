import Foundation
import AVFoundation
import CoreMedia
import CoreVideo

/// Writes one movie/audio file from live capture buffers, retimed by a `RecordingClock`.
final class TrackWriter: @unchecked Sendable {
    struct VideoConfig {
        var width: Int
        var height: Int
        var codec: AVVideoCodecType = .h264
        var frameRate: Int = 60
    }

    struct AudioConfig {
        var channels: Int
        var sampleRate: Double = 48_000
        var bitRate: Int = 160_000
    }

    private let writer: AVAssetWriter
    private let clock: RecordingClock
    private let queue: DispatchQueue
    private var videoInput: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var audioInput: AVAssetWriterInput?

    private var sessionStarted = false
    private var finished = false
    private var lastVideoTime: CMTime = .negativeInfinity
    private var lastPixelBuffer: CVPixelBuffer?
    private var lastAudioEnd: CMTime = .negativeInfinity

    let url: URL

    init(url: URL, fileType: AVFileType, video: VideoConfig?, audio: AudioConfig?, clock: RecordingClock) throws {
        self.url = url
        self.clock = clock
        self.queue = DispatchQueue(label: "framecast.writer.\(url.lastPathComponent)")
        try? FileManager.default.removeItem(at: url)
        writer = try AVAssetWriter(outputURL: url, fileType: fileType)

        if let video {
            let pixels = Double(video.width * video.height)
            let bitRate = Int(min(max(pixels * Double(video.frameRate) * 0.12, 4_000_000), 80_000_000))
            let settings: [String: Any] = [
                AVVideoCodecKey: video.codec,
                AVVideoWidthKey: video.width,
                AVVideoHeightKey: video.height,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: bitRate,
                    AVVideoExpectedSourceFrameRateKey: video.frameRate,
                    AVVideoMaxKeyFrameIntervalKey: video.frameRate * 2,
                    AVVideoAllowFrameReorderingKey: false,
                ],
            ]
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
            input.expectsMediaDataInRealTime = true
            adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
            if writer.canAdd(input) { writer.add(input) }
            videoInput = input
        }

        if let audio {
            var layout = AudioChannelLayout()
            layout.mChannelLayoutTag = audio.channels == 1 ? kAudioChannelLayoutTag_Mono : kAudioChannelLayoutTag_Stereo
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: audio.sampleRate,
                AVNumberOfChannelsKey: audio.channels,
                AVEncoderBitRateKey: audio.bitRate,
                AVChannelLayoutKey: Data(bytes: &layout, count: MemoryLayout<AudioChannelLayout>.size),
            ]
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            input.expectsMediaDataInRealTime = true
            if writer.canAdd(input) { writer.add(input) }
            audioInput = input
        }
    }

    private func startSessionIfNeeded() -> Bool {
        if finished { return false }
        if !sessionStarted {
            guard writer.startWriting() else {
                NSLog("Framecast: writer failed to start: \(String(describing: writer.error))")
                finished = true
                return false
            }
            writer.startSession(atSourceTime: .zero)
            sessionStarted = true
        }
        return writer.status == .writing
    }

    /// Appends a video frame captured at `hostTime`.
    func appendVideo(_ pixelBuffer: CVPixelBuffer, hostTime: CMTime) {
        guard let time = clock.recordingTime(forHost: hostTime) else { return }
        queue.async { [self] in
            guard startSessionIfNeeded(), let input = videoInput, let adaptor else { return }
            guard time > lastVideoTime, input.isReadyForMoreMediaData else { return }
            if adaptor.append(pixelBuffer, withPresentationTime: time) {
                lastVideoTime = time
                lastPixelBuffer = pixelBuffer
            }
        }
    }

    /// Appends an audio sample buffer captured on the host clock.
    func appendAudio(_ sampleBuffer: CMSampleBuffer) {
        let hostTime = sampleBuffer.presentationTimeStamp
        guard let time = clock.recordingTime(forHost: hostTime),
              let retimed = sampleBuffer.retimed(to: time) else { return }
        queue.async { [self] in
            guard startSessionIfNeeded(), let input = audioInput else { return }
            guard time >= lastAudioEnd || lastAudioEnd == .negativeInfinity, input.isReadyForMoreMediaData else { return }
            if input.append(retimed) {
                lastAudioEnd = CMTimeAdd(time, sampleBuffer.duration.isValid ? sampleBuffer.duration : .zero)
            }
        }
    }

    /// Finishes the file. Repeats the last video frame at `endTime` so that a screen that
    /// didn't change at the end of the recording still lasts until the end.
    func finish(endTime: CMTime) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                guard sessionStarted, !finished, writer.status == .writing else {
                    finished = true
                    if writer.status == .writing { writer.cancelWriting() }
                    continuation.resume()
                    return
                }
                finished = true
                if let buffer = lastPixelBuffer, let adaptor, let input = videoInput,
                   endTime > lastVideoTime, input.isReadyForMoreMediaData {
                    adaptor.append(buffer, withPresentationTime: endTime)
                }
                videoInput?.markAsFinished()
                audioInput?.markAsFinished()
                writer.endSession(atSourceTime: endTime)
                writer.finishWriting {
                    if self.writer.status != .completed {
                        NSLog("Framecast: writer for \(self.url.lastPathComponent) ended with \(String(describing: self.writer.error))")
                    }
                    continuation.resume()
                }
            }
        }
    }

    func cancel() {
        queue.async { [self] in
            finished = true
            if writer.status == .writing { writer.cancelWriting() }
        }
    }

    /// True once at least one buffer was written.
    var hasContent: Bool { queue.sync { sessionStarted } }
}

extension CMSampleBuffer {
    func retimed(to time: CMTime) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(
            duration: duration,
            presentationTimeStamp: time,
            decodeTimeStamp: .invalid)
        var copy: CMSampleBuffer?
        let status = CMSampleBufferCreateCopyWithNewTiming(
            allocator: kCFAllocatorDefault,
            sampleBuffer: self,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleBufferOut: &copy)
        return status == noErr ? copy : nil
    }
}

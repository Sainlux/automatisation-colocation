import AVFoundation

/// Captures the default microphone and converts it on the fly to
/// 16 kHz mono Float32 — the format Whisper expects.
final class AudioRecorder {
    static let sampleRate: Double = 16_000

    private let engine = AVAudioEngine()
    private var converter: AVAudioConverter?
    private var samples: [Float] = []
    private let lock = NSLock()
    private let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                             sampleRate: AudioRecorder.sampleRate,
                                             channels: 1, interleaved: false)!

    /// Called (on the audio thread) with a 0…1 input level, for the HUD meter.
    var onLevel: ((Float) -> Void)?
    /// Called on the main thread when the microphone disappears and no other can take over.
    var onInterrupted: (() -> Void)?

    private var recording = false

    init() {
        // Plugging or unplugging a microphone stops the engine: carry on with the new default one.
        NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange,
                                               object: engine, queue: .main) { [weak self] _ in
            guard let self, self.recording, !self.engine.isRunning else { return }
            self.engine.inputNode.removeTap(onBus: 0)
            do { try self.listen() } catch { self.onInterrupted?() }
        }
    }

    func start() throws {
        lock.lock(); samples.removeAll(keepingCapacity: true); lock.unlock()
        try listen()
        recording = true
    }

    private func listen() throws {

        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0 else {
            throw NSError(domain: "Murmur", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "Aucun micro disponible."])
        }
        converter = AVAudioConverter(from: inputFormat, to: targetFormat)

        input.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { [weak self] buffer, _ in
            self?.process(buffer)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            input.removeTap(onBus: 0) // a second tap on the next try would crash
            throw error
        }
    }

    /// Stops recording and returns the captured 16 kHz samples.
    func stop() -> [Float] {
        recording = false
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        lock.lock(); defer { lock.unlock() }
        return samples
    }

    private func process(_ buffer: AVAudioPCMBuffer) {
        guard let converter else { return }
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let out = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }

        var fed = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, let channel = out.floatChannelData?[0] else { return }
        let chunk = Array(UnsafeBufferPointer(start: channel, count: Int(out.frameLength)))

        lock.lock(); samples.append(contentsOf: chunk); lock.unlock()

        if let onLevel, !chunk.isEmpty {
            let rms = sqrt(chunk.reduce(0) { $0 + $1 * $1 } / Float(chunk.count))
            onLevel(min(1, rms * 8))
        }
    }
}

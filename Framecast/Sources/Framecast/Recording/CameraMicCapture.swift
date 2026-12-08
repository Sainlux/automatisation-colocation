import Foundation
import AVFoundation
import Combine

/// Owns the camera + microphone capture session. It runs while the recorder is open
/// (for the live preview and the mic level meter) and feeds the writers while recording.
final class CameraMicCapture: NSObject, ObservableObject, @unchecked Sendable {
    let session = AVCaptureSession()

    @Published var cameras: [AVCaptureDevice] = []
    @Published var microphones: [AVCaptureDevice] = []
    @Published var selectedCameraID: String? { didSet { if oldValue != selectedCameraID { reconfigure() } } }
    @Published var selectedMicID: String? { didSet { if oldValue != selectedMicID { reconfigure() } } }
    @Published var cameraEnabled = true { didSet { if oldValue != cameraEnabled { reconfigure() } } }
    @Published var micEnabled = true { didSet { if oldValue != micEnabled { reconfigure() } } }
    /// Microphone level 0...1 for the meter.
    @Published var micLevel: Double = 0
    @Published var cameraDimensions: CGSize = CGSize(width: 1280, height: 720)

    private let sessionQueue = DispatchQueue(label: "framecast.capture.session")
    private let videoQueue = DispatchQueue(label: "framecast.capture.video", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "framecast.capture.audio", qos: .userInteractive)
    private let videoOutput = AVCaptureVideoDataOutput()
    private let audioOutput = AVCaptureAudioDataOutput()

    private let writerLock = NSLock()
    private var cameraWriter: TrackWriter?
    private var micWriter: TrackWriter?
    private var lastLevelUpdate = Date.distantPast
    private var lastFrameSize = CGSize.zero
    private var active = false

    override init() {
        super.init()
        refreshDevices()
        videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        videoOutput.alwaysDiscardsLateVideoFrames = true
        videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
        audioOutput.setSampleBufferDelegate(self, queue: audioQueue)
    }

    func refreshDevices() {
        let cams = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external, .continuityCamera, .deskViewCamera],
            mediaType: .video, position: .unspecified).devices
            .filter { $0.deviceType != .deskViewCamera }
        let mics = AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio, position: .unspecified).devices
        cameras = cams
        microphones = mics
        if selectedCameraID == nil || !cams.contains(where: { $0.uniqueID == selectedCameraID }) {
            selectedCameraID = (AVCaptureDevice.default(for: .video) ?? cams.first)?.uniqueID
        }
        if selectedMicID == nil || !mics.contains(where: { $0.uniqueID == selectedMicID }) {
            selectedMicID = (AVCaptureDevice.default(for: .audio) ?? mics.first)?.uniqueID
        }
    }

    func startPreview() {
        active = true
        reconfigure()
    }

    func stopPreview() {
        active = false
        sessionQueue.async { [session] in
            if session.isRunning { session.stopRunning() }
        }
    }

    private func reconfigure() {
        guard active else { return }
        let cameraID = cameraEnabled ? selectedCameraID : nil
        let micID = micEnabled ? selectedMicID : nil
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let session = self.session
            session.beginConfiguration()
            for input in session.inputs { session.removeInput(input) }
            for output in session.outputs { session.removeOutput(output) }

            if session.canSetSessionPreset(.hd1280x720) { session.sessionPreset = .hd1280x720 }

            if let cameraID, let device = AVCaptureDevice(uniqueID: cameraID),
               let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                session.addInput(input)
                if session.canAddOutput(self.videoOutput) { session.addOutput(self.videoOutput) }
            }
            if let micID, let device = AVCaptureDevice(uniqueID: micID),
               let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                session.addInput(input)
                if session.canAddOutput(self.audioOutput) { session.addOutput(self.audioOutput) }
            }
            session.commitConfiguration()

            if session.inputs.isEmpty {
                if session.isRunning { session.stopRunning() }
            } else if !session.isRunning {
                session.startRunning()
            }
        }
    }

    var hasCameraInput: Bool { cameraEnabled && selectedCameraID != nil }
    var hasMicInput: Bool { micEnabled && selectedMicID != nil }

    func attachWriters(camera: TrackWriter?, mic: TrackWriter?) {
        writerLock.lock()
        cameraWriter = camera
        micWriter = mic
        writerLock.unlock()
    }

    func detachWriters() { attachWriters(camera: nil, mic: nil) }

    /// Converts a buffer timestamp from the session clock to the host clock.
    fileprivate func hostTime(for time: CMTime) -> CMTime {
        guard let clock = session.synchronizationClock else { return time }
        return CMSyncConvertTime(time, from: clock, to: CMClockGetHostTimeClock())
    }
}

extension CameraMicCapture: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        writerLock.lock()
        let camWriter = cameraWriter
        let micWriter = micWriter
        writerLock.unlock()

        if output === videoOutput {
            guard let pixelBuffer = sampleBuffer.imageBuffer else { return }
            let size = CGSize(width: CVPixelBufferGetWidth(pixelBuffer), height: CVPixelBufferGetHeight(pixelBuffer))
            if size != lastFrameSize {
                lastFrameSize = size
                DispatchQueue.main.async { self.cameraDimensions = size }
            }
            guard let writer = camWriter else { return }
            writer.appendVideo(pixelBuffer, hostTime: hostTime(for: sampleBuffer.presentationTimeStamp))
        } else if output === audioOutput {
            updateLevel(connection)
            guard let writer = micWriter else { return }
            let host = hostTime(for: sampleBuffer.presentationTimeStamp)
            if host == sampleBuffer.presentationTimeStamp {
                writer.appendAudio(sampleBuffer)
            } else if let retimed = sampleBuffer.retimed(to: host) {
                writer.appendAudio(retimed)
            }
        }
    }

    private func updateLevel(_ connection: AVCaptureConnection) {
        let now = Date()
        guard now.timeIntervalSince(lastLevelUpdate) > 0.05 else { return }
        lastLevelUpdate = now
        let power = connection.audioChannels.map(\.averagePowerLevel).max() ?? -160
        // Map -50 dB...0 dB to 0...1.
        let level = Double(max(0, min(1, (power + 50) / 50)))
        DispatchQueue.main.async { self.micLevel = level }
    }
}

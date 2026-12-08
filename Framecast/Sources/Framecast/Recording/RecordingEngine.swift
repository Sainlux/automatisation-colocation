import Foundation
import AVFoundation
import ScreenCaptureKit
import AppKit
import Combine

struct RecordingOptions {
    var source: CaptureSource
    var content: SCShareableContent
    var recordCamera: Bool
    var recordMicrophone: Bool
    var recordSystemAudio: Bool
    var showCursor: Bool
    var countdown: Int
}

/// Runs a recording: screen + system audio, camera, microphone and cursor, each to its own file
/// inside a `.framecast` project folder, all on one shared clock.
@MainActor
final class RecordingEngine: ObservableObject {
    enum Phase: Equatable {
        case idle
        case countdown(Int)
        case starting
        case recording
        case paused
        case finishing
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var elapsed: Double = 0
    @Published var errorMessage: String?
    /// Set when a recording finishes; the UI opens it in the editor.
    @Published var finishedBundle: ProjectBundle?

    let devices: CameraMicCapture
    private let store: ProjectStore

    private var clock = RecordingClock()
    private var bundle: ProjectBundle?
    private var screen: ScreenCapture?
    private var screenWriter: TrackWriter?
    private var cameraWriter: TrackWriter?
    private var micWriter: TrackWriter?
    private var cursor: CursorTracker?
    private var tickTimer: Timer?
    private var countdownTask: Task<Void, Never>?
    private var options: RecordingOptions?
    private var screenPixelSize: CGSize = .zero
    private var startedAt = Date()

    var isActive: Bool { phase != .idle }

    init(devices: CameraMicCapture, store: ProjectStore) {
        self.devices = devices
        self.store = store
    }

    // MARK: Control

    func start(_ options: RecordingOptions) {
        guard phase == .idle else { return }
        guard Permissions.hasScreenRecording else {
            Permissions.requestScreenRecording()
            errorMessage = "Framecast needs Screen Recording permission. Enable it in System Settings › Privacy & Security › Screen & System Audio Recording, then relaunch Framecast."
            return
        }
        self.options = options
        // Leave .idle immediately so a second Start can't launch another capture.
        phase = .countdown(max(options.countdown, 0))
        countdownTask = Task { [weak self] in
            guard let self else { return }
            var n = options.countdown
            while n > 0 {
                self.phase = .countdown(n)
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { self.phase = .idle; return }
                n -= 1
            }
            self.phase = .starting
            await self.beginCapture(options)
        }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        if case .countdown = phase { phase = .idle }
    }

    func togglePause() {
        switch phase {
        case .recording:
            clock.pause()
            phase = .paused
        case .paused:
            clock.resume()
            phase = .recording
        default: break
        }
    }

    func stop() {
        guard phase == .recording || phase == .paused else { return }
        if phase == .paused { clock.resume() }
        phase = .finishing
        Task { await finish(keep: true) }
    }

    /// Stops and throws the recording away.
    func discard() {
        if case .countdown = phase { cancelCountdown(); return }
        guard phase == .recording || phase == .paused else { return }
        phase = .finishing
        Task { await finish(keep: false) }
    }

    /// Throws the current take away and starts again with the same settings.
    func restart() {
        guard let options, phase == .recording || phase == .paused else { return }
        phase = .finishing
        Task {
            await finish(keep: false)
            var again = options
            again.countdown = min(options.countdown, 3)
            start(again)
        }
    }

    // MARK: Internals

    private func beginCapture(_ options: RecordingOptions) async {
        do {
            let bundle = try store.makeNewBundle()
            self.bundle = bundle
            clock = RecordingClock()

            let (filter, config, pixelSize) = ScreenCapture.make(
                source: options.source, content: options.content,
                systemAudio: options.recordSystemAudio, showCursor: options.showCursor)
            screenPixelSize = pixelSize

            let screenWriter = try TrackWriter(
                url: bundle.screenMovie, fileType: .mov,
                video: .init(width: Int(pixelSize.width), height: Int(pixelSize.height), codec: .hevc, frameRate: 60),
                audio: options.recordSystemAudio ? .init(channels: 2) : nil,
                clock: clock)
            self.screenWriter = screenWriter

            if options.recordCamera, devices.hasCameraInput {
                let dims = devices.cameraDimensions
                cameraWriter = try TrackWriter(
                    url: bundle.cameraMovie, fileType: .mov,
                    video: .init(width: Int(dims.width), height: Int(dims.height), codec: .h264, frameRate: 30),
                    audio: nil, clock: clock)
            }
            if options.recordMicrophone, devices.hasMicInput {
                micWriter = try TrackWriter(
                    url: bundle.micAudio, fileType: .m4a,
                    video: nil, audio: .init(channels: 1), clock: clock)
            }

            let screen = ScreenCapture(filter: filter, configuration: config, pixelSize: pixelSize, writer: screenWriter)
            screen.onError = { [weak self] error in
                Task { @MainActor in
                    guard let self, self.phase == .recording || self.phase == .paused else { return }
                    self.errorMessage = "Screen capture stopped: \(error.localizedDescription)"
                    self.stop()
                }
            }
            try await screen.start()
            self.screen = screen

            devices.attachWriters(camera: cameraWriter, mic: micWriter)

            let tracker = CursorTracker(clock: clock, area: options.source.globalFrame)
            cursor = tracker

            // Everything is running: start the clock. Buffers before this instant are dropped.
            clock.begin()
            tracker.start()
            startedAt = Date()
            phase = .recording
            startTicking()
        } catch {
            errorMessage = "Couldn't start recording: \(error.localizedDescription)"
            await teardown()
            if let bundle { try? FileManager.default.removeItem(at: bundle.url) }
            bundle = nil
            phase = .idle
        }
    }

    private func startTicking() {
        tickTimer?.invalidate()
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.elapsed = self.clock.elapsed
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        tickTimer = timer
    }

    private func teardown() async {
        tickTimer?.invalidate()
        tickTimer = nil
        cursor?.stop()
        devices.detachWriters()
        await screen?.stop()
        screen = nil
    }

    private func finish(keep: Bool) async {
        let endTime = CMTime(seconds: clock.elapsed, preferredTimescale: 600)
        await teardown()

        let writers = [screenWriter, cameraWriter, micWriter].compactMap { $0 }
        if keep {
            for writer in writers { await writer.finish(endTime: endTime) }
        } else {
            writers.forEach { $0.cancel() }
        }

        defer {
            screenWriter = nil; cameraWriter = nil; micWriter = nil
            cursor = nil; elapsed = 0
            phase = .idle
        }

        guard let bundle, let options else { return }
        self.bundle = nil

        guard keep, FileManager.default.fileExists(atPath: bundle.screenMovie.path) else {
            try? FileManager.default.removeItem(at: bundle.url)
            return
        }

        let hasCamera = cameraWriter != nil && FileManager.default.fileExists(atPath: bundle.cameraMovie.path)
        let hasMic = micWriter != nil && FileManager.default.fileExists(atPath: bundle.micAudio.path)
        let info = RecordingInfo(
            createdAt: startedAt,
            duration: endTime.seconds,
            screenWidth: screenPixelSize.width,
            screenHeight: screenPixelSize.height,
            hasCamera: hasCamera,
            hasMicrophone: hasMic,
            hasSystemAudio: options.recordSystemAudio)
        var project = ProjectFile(name: bundle.url.deletingPathExtension().lastPathComponent, info: info)
        if !hasCamera { project.edit.cameraLayout.kind = .screenOnly }

        do {
            try bundle.save(project)
            if let cursor { try bundle.saveCursor(cursor.track) }
        } catch {
            errorMessage = "Couldn't save the recording: \(error.localizedDescription)"
        }
        await ProjectStore.writeThumbnail(for: bundle)
        store.reload()
        finishedBundle = bundle
    }
}

import AppKit
import SwiftUI

/// Orchestrates: hotkey → record → transcribe → (cleanup) → paste.
@MainActor
final class AppState: ObservableObject {
    enum Phase: Equatable {
        case loadingModel
        case idle
        case recording
        case transcribing
        case cleaning
        case error(String)
    }

    @Published var phase: Phase = .loadingModel
    @Published var level: Float = 0
    @Published var history: [HistoryItem] = HistoryStore.load()
    @Published var micAllowed = true
    @Published var statusMessage = "Loading speech model…"

    private let recorder = AudioRecorder()
    private let transcriber = Transcriber()
    private var hud: HUDController!
    private var recordingStartedAt = Date()
    private var workTask: Task<Void, Never>?

    init() {
        Pref.registerDefaults()
        hud = HUDController(state: self)

        recorder.onLevel = { [weak self] value in
            Task { @MainActor in self?.level = value }
        }
        // Hotkey callbacks are always delivered on the main thread.
        HotkeyManager.shared.onPress = { [weak self] in
            MainActor.assumeIsolated { self?.hotkeyPressed() }
        }
        HotkeyManager.shared.onRelease = { [weak self] in
            MainActor.assumeIsolated { self?.hotkeyReleased() }
        }
        reloadHotkey()

        Task {
            micAllowed = await AudioRecorder.requestPermission()
            if !TextInserter.hasAccessibility { TextInserter.requestAccessibility() }
            await loadModel()
        }
    }

    // MARK: Settings hooks

    func reloadHotkey() {
        let preset = HotkeyPreset(rawValue: Pref.d.string(forKey: Pref.hotkey) ?? "") ?? .optionSpace
        HotkeyManager.shared.register(preset)
    }

    func loadModel() async {
        let model = Pref.d.string(forKey: Pref.whisperModel) ?? WhisperModel.turbo.rawValue
        phase = .loadingModel
        statusMessage = "Loading speech model (first run downloads it)…"
        do {
            try await transcriber.load(model: model)
            phase = .idle
            statusMessage = "Ready"
        } catch {
            phase = .error("Model failed to load: \(error.localizedDescription)")
            statusMessage = "Model failed to load"
        }
    }

    // MARK: Hotkey handling

    private var mode: RecordMode {
        RecordMode(rawValue: Pref.d.string(forKey: Pref.recordMode) ?? "") ?? .hold
    }

    private func hotkeyPressed() {
        switch phase {
        case .idle, .error:
            startRecording()
        case .recording:
            if mode == .toggle { stopRecording() }
        case .loadingModel:
            hud.flash("Speech model still loading…")
        case .transcribing, .cleaning:
            break
        }
    }

    private func hotkeyReleased() {
        guard mode == .hold, phase == .recording else { return }
        stopRecording()
    }

    func toggleFromMenu() {
        if phase == .recording { stopRecording() } else { hotkeyPressed() }
    }

    func cancel() {
        if phase == .recording { _ = recorder.stop() }
        workTask?.cancel()
        phase = .idle
        hud.hide()
    }

    // MARK: Pipeline

    private func startRecording() {
        guard micAllowed else {
            phase = .error("Microphone access denied. Enable it in System Settings › Privacy & Security › Microphone.")
            hud.flash("Microphone access denied")
            return
        }
        do {
            try recorder.start()
            recordingStartedAt = Date()
            phase = .recording
            playSound("Tink")
            hud.show()
        } catch {
            phase = .error(error.localizedDescription)
            hud.flash("Could not start microphone")
        }
    }

    private func stopRecording() {
        let samples = recorder.stop()
        level = 0
        playSound("Pop")

        let seconds = Double(samples.count) / AudioRecorder.sampleRate
        guard seconds >= 0.4 else {
            phase = .idle
            hud.hide()
            return
        }

        phase = .transcribing
        workTask = Task { await process(samples) }
    }

    private func process(_ samples: [Float]) async {
        let d = Pref.d
        let lang = d.string(forKey: Pref.language) ?? "auto"
        do {
            let raw = try await transcriber.transcribe(samples, language: lang == "auto" ? nil : lang)
            guard !Task.isCancelled else { return }
            guard !raw.isEmpty else {
                phase = .idle
                hud.flash("No speech detected")
                return
            }

            var cleaned: String?
            let provider = CleanupProvider(rawValue: d.string(forKey: Pref.cleanupProvider) ?? "") ?? .off
            if provider != .off {
                phase = .cleaning
                do {
                    cleaned = try await Cleaner.clean(
                        raw, provider: provider,
                        style: CleanupStyle(rawValue: d.string(forKey: Pref.cleanupStyle) ?? "") ?? .clean,
                        customPrompt: d.string(forKey: Pref.customPrompt) ?? "",
                        vocabulary: d.string(forKey: Pref.vocabulary) ?? "",
                        serverURL: d.string(forKey: Pref.serverURL) ?? "",
                        serverModel: d.string(forKey: Pref.serverModel) ?? "")
                } catch {
                    // Never lose the dictation: fall back to the raw transcript.
                    hud.flash("Cleanup failed — pasted raw text")
                    NSLog("Murmur cleanup error: \(error.localizedDescription)")
                }
            }
            guard !Task.isCancelled else { return }

            let item = HistoryItem(raw: raw, cleaned: cleaned)
            history.insert(item, at: 0)
            if history.count > HistoryStore.limit { history.removeLast(history.count - HistoryStore.limit) }
            HistoryStore.save(history)

            let pasted = TextInserter.insert(item.text,
                                             autoPaste: d.bool(forKey: Pref.autoPaste),
                                             restoreClipboard: d.bool(forKey: Pref.restoreClipboard))
            phase = .idle
            if pasted { hud.hide() } else { hud.flash("Copied to clipboard — press ⌘V") }
        } catch {
            phase = .error(error.localizedDescription)
            hud.flash("Transcription failed")
        }
    }

    func clearHistory() {
        history.removeAll()
        HistoryStore.save(history)
    }

    private func playSound(_ name: String) {
        guard Pref.d.bool(forKey: Pref.playSounds) else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }

    var menuBarIcon: String {
        switch phase {
        case .recording: "record.circle.fill"
        case .transcribing, .cleaning: "ellipsis.circle"
        case .loadingModel: "arrow.down.circle"
        case .error: "exclamationmark.circle"
        case .idle: "waveform"
        }
    }
}

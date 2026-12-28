import AppKit
import AVFoundation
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

    enum MicAccess { case notAsked, granted, denied }

    static let silence = [Float](repeating: 0, count: 26)

    @Published var phase: Phase = .loadingModel
    @Published var levels = AppState.silence
    @Published var recordingStartedAt = Date()
    @Published var history: [HistoryItem] = []
    @Published var micAccess: MicAccess = .notAsked
    @Published var canPaste = false
    @Published var modelReady = false
    /// 0…1 while the speech model downloads, nil when it is only being opened.
    @Published var downloadProgress: Double?
    @Published var hotkeyTaken = false
    /// What was dictated while the welcome window was in front (shown there instead of pasted).
    @Published var trialText = ""

    private let recorder = AudioRecorder()
    private let transcriber = Transcriber()
    private var hud: HUDController!
    private var welcome: WelcomeController!
    private var workTask: Task<Void, Never>?
    private var loadTask: Task<Void, Never>?

    /// The one running engine. SwiftUI can build the App value more than once, and two engines would
    /// download the same model files on top of each other.
    static let shared = AppState()

    /// - Parameter live: false builds an inert state for previews and tests.
    init(live: Bool = true) {
        Pref.registerDefaults()
        guard live else { return }
        NSLog("Murmur engine started")

        history = HistoryStore.load()
        hud = HUDController(state: self)
        welcome = WelcomeController(state: self)

        recorder.onLevel = { [weak self] value in
            Task { @MainActor in self?.push(level: value) }
        }
        // Hotkey callbacks are always delivered on the main thread.
        HotkeyManager.shared.onPress = { [weak self] in
            MainActor.assumeIsolated { self?.hotkeyPressed() }
        }
        HotkeyManager.shared.onRelease = { [weak self] in
            MainActor.assumeIsolated { self?.hotkeyReleased() }
        }
        recorder.onInterrupted = { [weak self] in
            MainActor.assumeIsolated {
                // The microphone is gone: keep what was already said.
                if self?.phase == .recording { self?.stopRecording() }
            }
        }
        reloadHotkey()
        refreshPermissions()

        Task {
            // First launch: explain each permission before macOS asks for it.
            if !Pref.d.bool(forKey: Pref.welcomed) { welcome.show() }
            loadModel()
        }
    }

    // MARK: Setup

    func reloadHotkey() {
        // The old shortcut's key-up will never arrive.
        if phase == .recording, mode == .hold { stopRecording() }
        hotkeyTaken = !HotkeyManager.shared.register(Pref.currentHotkey)
    }

    func showWelcome() { welcome.show() }

    func finishWelcome() {
        Pref.d.set(true, forKey: Pref.welcomed)
        welcome.close()
    }

    func refreshPermissions() {
        let mic: MicAccess = switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
        if mic != micAccess { micAccess = mic }
        if TextInserter.hasAccessibility != canPaste { canPaste = TextInserter.hasAccessibility }
    }

    /// Shows the macOS prompt the first time; after a refusal only System Settings can change it.
    func requestMicrophone() {
        if micAccess == .denied {
            SystemSettings.open(.microphone)
        } else {
            Task {
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                refreshPermissions()
            }
        }
    }

    func requestPasting() {
        TextInserter.requestAccessibility()
        SystemSettings.open(.accessibility)
    }

    /// Loads the chosen model; choosing another one replaces a load still in progress.
    func loadModel() {
        loadTask?.cancel()
        loadTask = Task { await openModel() }
    }

    private func openModel() async {
        let model = Pref.d.string(forKey: Pref.whisperModel) ?? WhisperModel.turbo.rawValue
        phase = .loadingModel
        modelReady = false
        downloadProgress = nil
        do {
            try await transcriber.load(model: model) { [weak self] value in
                Task { @MainActor in
                    guard let self, self.phase == .loadingModel,
                          Pref.d.string(forKey: Pref.whisperModel) == model else { return }
                    self.downloadProgress = value < 1 ? value : nil
                }
            }
            guard !Task.isCancelled else { return }
            modelReady = true
            phase = .idle
            NSLog("Murmur model ready: \(model)")
        } catch {
            guard !Task.isCancelled else { return }
            NSLog("Murmur model error: \(error)")
            phase = .error((error as NSError).domain == NSURLErrorDomain
                ? "Le téléchargement a échoué. Vérifiez la connexion internet, puis réessayez."
                : "Le modèle vocal n'a pas pu être chargé. Réessayez, ou choisissez une autre qualité dans Réglages › Général.")
        }
        downloadProgress = nil
    }

    // MARK: Hotkey handling

    private var mode: RecordMode {
        RecordMode(rawValue: Pref.d.string(forKey: Pref.recordMode) ?? "") ?? .hold
    }

    private func hotkeyPressed() {
        switch phase {
        case .idle:
            startRecording()
        case .error where modelReady:
            startRecording()
        case .error:
            hud.flash("Modèle vocal absent : nouvel essai en cours")
            loadModel()
        case .recording:
            if mode == .toggle { stopRecording() }
        case .loadingModel:
            hud.flash("Le modèle vocal n'est pas encore prêt")
        case .transcribing, .cleaning:
            hud.flash("Un instant, la dictée précédente se termine", .info)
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

    private func push(level: Float) {
        guard phase == .recording else { return }
        levels = levels.dropFirst() + [level]
    }

    private func startRecording() {
        refreshPermissions()
        switch micAccess {
        case .granted: break
        case .notAsked: requestMicrophone(); return
        case .denied: hud.flash("Micro bloqué : autorisez Murmur dans Réglages Système"); return
        }
        do {
            try recorder.start()
            levels = Self.silence
            recordingStartedAt = Date()
            phase = .recording
            playSound("Tink")
            hud.show()
        } catch {
            NSLog("Murmur microphone error: \(error)")
            hud.flash("Aucun micro disponible")
        }
    }

    private func stopRecording() {
        let samples = recorder.stop()
        playSound("Pop")

        let seconds = Double(samples.count) / AudioRecorder.sampleRate
        guard seconds >= 0.4 else {
            phase = .idle
            if mode == .hold {
                hud.flash("Gardez le raccourci enfoncé pendant que vous parlez", .info)
            } else {
                hud.hide()
            }
            return
        }

        phase = .transcribing
        workTask = Task { await process(samples) }
    }

    private func process(_ samples: [Float]) async {
        let d = Pref.d
        let lang = d.string(forKey: Pref.language) ?? "auto"
        let raw: String
        do {
            raw = try await transcriber.transcribe(samples, language: lang == "auto" ? nil : lang)
        } catch {
            guard !Task.isCancelled else { return }
            NSLog("Murmur transcription error: \(error)")
            phase = .idle
            hud.flash("La transcription a échoué, réessayez")
            return
        }
        guard !Task.isCancelled else { return }
        guard !raw.isEmpty else {
            phase = .idle
            hud.flash("Je n'ai rien entendu")
            return
        }

        // Saved before cleanup, so cancelling a slow cleanup does not lose the words.
        var item = HistoryItem(raw: raw)
        history = Array(([item] + history).prefix(HistoryStore.limit))
        HistoryStore.save(history)

        var cleanupFailed = false
        let provider = CleanupProvider(rawValue: d.string(forKey: Pref.cleanupProvider) ?? "") ?? .off
        if provider != .off {
            phase = .cleaning
            do {
                item.cleaned = try await Cleaner.clean(
                    raw, provider: provider,
                    style: CleanupStyle(rawValue: d.string(forKey: Pref.cleanupStyle) ?? "") ?? .clean,
                    customPrompt: d.string(forKey: Pref.customPrompt) ?? "",
                    vocabulary: d.string(forKey: Pref.vocabulary) ?? "",
                    serverURL: d.string(forKey: Pref.serverURL) ?? "",
                    serverModel: d.string(forKey: Pref.serverModel) ?? "")
            } catch {
                // Never lose the dictation: fall back to the raw transcript.
                cleanupFailed = true
                NSLog("Murmur cleanup error: \(error)")
            }
        }
        guard !Task.isCancelled else { return }

        if item.cleaned != nil, let i = history.firstIndex(where: { $0.id == item.id }) {
            history[i] = item
            HistoryStore.save(history)
        }
        phase = .idle

        if welcome.isInFront {
            trialText = item.text
            if cleanupFailed { hud.flash("Nettoyage impossible : texte brut affiché") } else { hud.hide() }
            return
        }

        let pasted = TextInserter.insert(item.text,
                                         autoPaste: d.bool(forKey: Pref.autoPaste),
                                         restoreClipboard: d.bool(forKey: Pref.restoreClipboard))
        // The pasted text is its own confirmation; only the unexpected gets a message.
        switch (pasted, cleanupFailed) {
        case (true, false): hud.hide()
        case (true, true): hud.flash("Nettoyage impossible : texte brut collé")
        case (false, false): hud.flash("Texte copié : collez-le avec ⌘V", .copied)
        case (false, true): hud.flash("Nettoyage impossible : texte brut copié, collez avec ⌘V")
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

    // MARK: Wording shared by the menu, the settings and the welcome window

    var modelStatus: String {
        if modelReady { return "Installé sur ce Mac" }
        if case .error(let message) = phase { return message }
        if let p = downloadProgress { return "Téléchargement : \(Int(p * 100)) %" }
        return "Préparation…"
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

enum SystemSettings: String {
    case microphone = "Privacy_Microphone"
    case accessibility = "Privacy_Accessibility"

    static func open(_ pane: SystemSettings) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane.rawValue)") {
            NSWorkspace.shared.open(url)
        }
    }
}

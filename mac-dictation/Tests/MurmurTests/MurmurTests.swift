import AppKit
import AVFoundation
import SwiftUI
import Testing
@testable import Murmur

private let env = ProcessInfo.processInfo.environment

@Test(arguments: [
    ("[BLANK_AUDIO]", ""),
    (" Bonjour   à tous.\n(musique) ", "Bonjour à tous."),
    ("Le loyer (décembre) est payé.", "Le loyer (décembre) est payé."),
])
func tidyRemovesOnlyWhisperNoise(input: String, expected: String) {
    #expect(Transcriber.tidy(input) == expected)
}

/// Real speech through the model installed by default. MURMUR_SPEECH is a 16 kHz mono file saying the sentence below.
@Test(.enabled(if: env["MURMUR_SPEECH"] != nil))
func transcribesFrenchSpeech() async throws {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: try #require(env["MURMUR_SPEECH"])))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                               frameCapacity: AVAudioFrameCount(file.length)))
    try file.read(into: buffer)
    let samples = Array(UnsafeBufferPointer(start: try #require(buffer.floatChannelData)[0],
                                            count: Int(buffer.frameLength)))
    let transcriber = Transcriber()
    try await transcriber.load(model: WhisperModel.turbo.rawValue) { _ in }
    let text = try await transcriber.transcribe(samples, language: "fr")
    print("TRANSCRIPTION: \(text)")
    #expect(text.lowercased().contains("réunion"))
    #expect(text.lowercased().contains("mercredi"))
}

/// Draws every screen to PNG so the interface can be reviewed without a Mac at hand.
@MainActor
@Test(.enabled(if: env["MURMUR_SNAPSHOTS"] != nil))
func drawScreens() async throws {
    let dir = URL(fileURLWithPath: try #require(env["MURMUR_SNAPSHOTS"]))
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

    func state(_ phase: AppState.Phase, _ configure: (AppState) -> Void = { _ in }) -> AppState {
        let s = AppState(live: false)
        s.phase = phase
        configure(s)
        return s
    }
    func draw(_ name: String, _ size: NSSize?, _ view: some View, dark: Bool = false) async throws {
        let host = NSHostingView(rootView: view
            .background(Color(nsColor: .windowBackgroundColor))
            .environment(\.locale, Locale(identifier: "fr_FR")))
        host.frame.size = size ?? host.fittingSize
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        window.orderFrontRegardless()
        try await Task.sleep(for: .seconds(1))
        let rep = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try #require(rep.representation(using: .png, properties: [:]))
            .write(to: dir.appendingPathComponent("\(name).png"))
        window.close()
    }

    let wave = (0..<26).map { abs(sin(Float($0) * 0.7)) * 0.9 }
    let listening = state(.recording) { $0.levels = wave }
    try await draw("hud-ecoute", HUDView.panelSize, HUDView(model: HUDModel()).environmentObject(listening))
    try await draw("hud-transcription", HUDView.panelSize,
                   HUDView(model: HUDModel()).environmentObject(state(.transcribing)))
    let warning = HUDModel()
    warning.notice = HUDNotice(text: "Nettoyage impossible : texte brut copié, collez avec ⌘V", kind: .warning)
    try await draw("hud-alerte", HUDView.panelSize, HUDView(model: warning).environmentObject(state(.idle)))

    let fresh = state(.loadingModel) { $0.downloadProgress = 0.42 }
    let ready = state(.idle) {
        $0.micAccess = .granted; $0.canPaste = true; $0.modelReady = true
        $0.trialText = "La réunion de mercredi à 15 h est confirmée avec les locataires."
        $0.history = [
            HistoryItem(raw: "le plombier passe jeudi euh matin", cleaned: "Le plombier passe jeudi matin."),
            HistoryItem(raw: String(repeating: "Il faut relancer M. Martin pour le loyer de décembre et vérifier la caution. ", count: 4)),
            HistoryItem(raw: "Oui."),
        ]
    }
    let failed = state(.error("Le modèle vocal n'a pas pu être chargé. Vérifiez la connexion internet, puis réessayez."))
    try await draw("accueil-debut", nil, WelcomeView().environmentObject(fresh))
    try await draw("accueil-pret-sombre", nil, WelcomeView().environmentObject(ready), dark: true)
    try await draw("accueil-erreur", nil, WelcomeView().environmentObject(failed))

    let page = NSSize(width: 560, height: 700)
    UserDefaults.standard.set(CleanupProvider.apple.rawValue, forKey: Pref.cleanupProvider)
    try await draw("reglages-general", page, GeneralSettings().environmentObject(ready))
    try await draw("reglages-nettoyage", page, CleanupSettings())
    try await draw("reglages-historique", page, HistoryView().environmentObject(ready))
    try await draw("reglages-historique-vide", page, HistoryView().environmentObject(fresh))
    UserDefaults.standard.removeObject(forKey: Pref.cleanupProvider)
}

import SwiftUI

@main
struct MurmurApp: App {
    @StateObject private var state = AppState.shared

    var body: some Scene {
        MenuBarExtra {
            MenuContent().environmentObject(state)
        } label: {
            Image(systemName: state.menuBarIcon).accessibilityLabel("Murmur")
        }

        Settings {
            SettingsView().environmentObject(state)
        }
    }
}

struct MenuContent: View {
    @EnvironmentObject var state: AppState
    @AppStorage(Pref.cleanupProvider) private var provider = CleanupProvider.off.rawValue
    @AppStorage(Pref.hotkey) private var hotkey = HotkeyPreset.optionSpace.rawValue
    @AppStorage(Pref.recordMode) private var mode = RecordMode.hold.rawValue

    var body: some View {
        Text(statusLine)

        switch state.phase {
        case .recording:
            Button("Terminer la dictée") { state.toggleFromMenu() }
            Button("Annuler la dictée") { state.cancel() }
        case .transcribing, .cleaning:
            Button("Annuler la dictée") { state.cancel() }
        case .error where !state.modelReady:
            Button("Réessayer") { state.loadModel() }
        default:
            Button("Commencer une dictée") { state.toggleFromMenu() }
                .disabled(state.phase == .loadingModel)
        }

        Divider()

        Picker("Nettoyage", selection: $provider) {
            ForEach(CleanupProvider.allCases) { Text($0.label).tag($0.rawValue) }
        }

        if let last = state.history.first {
            Button("Copier la dernière dictée") { TextInserter.copy(last.text) }
            Menu("Dictées récentes") {
                ForEach(state.history.prefix(15)) { item in
                    Button(preview(item.text)) { TextInserter.copy(item.text) }
                }
            }
        }

        Divider()
        SettingsLink { Text("Réglages…") }
            .keyboardShortcut(",")
        Button("Guide de démarrage…") { state.showWelcome() }
        Button("Quitter Murmur") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var statusLine: String {
        let key = HotkeyPreset(rawValue: hotkey)?.label ?? ""
        return switch state.phase {
        case .error where !state.modelReady: "Modèle vocal non chargé"
        case .error, .loadingModel: state.modelReady ? "Prêt" : "Modèle vocal : \(state.modelStatus)"
        case .idle where state.hotkeyTaken: "Raccourci \(key) déjà pris par une autre app"
        case .idle: "\(mode == RecordMode.hold.rawValue ? "Maintenez" : "Appuyez sur") \(key) pour dicter"
        case .recording: "Murmur vous écoute"
        case .transcribing: "Transcription…"
        case .cleaning: "Nettoyage…"
        }
    }

    private func preview(_ text: String) -> String {
        let line = text.replacingOccurrences(of: "\n", with: " ")
        return line.count > 60 ? String(line.prefix(60)) + "…" : line
    }
}

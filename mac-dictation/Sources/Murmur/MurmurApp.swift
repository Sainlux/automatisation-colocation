import SwiftUI

@main
struct MurmurApp: App {
    @StateObject private var state = AppState()

    var body: some Scene {
        MenuBarExtra {
            MenuContent().environmentObject(state)
        } label: {
            Image(systemName: state.menuBarIcon)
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

        Button(state.phase == .recording ? "Stop Recording" : "Start Recording  (\(hotkeyLabel))") {
            state.toggleFromMenu()
        }
        .disabled(state.phase == .loadingModel || state.phase == .transcribing || state.phase == .cleaning)

        if state.phase == .recording || state.phase == .transcribing || state.phase == .cleaning {
            Button("Cancel") { state.cancel() }
        }

        Divider()

        Picker("Cleanup", selection: $provider) {
            ForEach(CleanupProvider.allCases) { Text($0.label).tag($0.rawValue) }
        }

        if let last = state.history.first {
            Button("Copy Last Dictation") { TextInserter.copy(last.text) }
            Menu("History") {
                ForEach(state.history.prefix(15)) { item in
                    Button(preview(item.text)) { TextInserter.copy(item.text) }
                }
                Divider()
                Button("Clear History") { state.clearHistory() }
            }
        }

        Divider()
        SettingsLink { Text("Settings…") }
            .keyboardShortcut(",")
        Button("Quit Murmur") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }

    private var hotkeyLabel: String { HotkeyPreset(rawValue: hotkey)?.label ?? "" }

    private var statusLine: String {
        switch state.phase {
        case .error(let message): "⚠️ \(message)"
        case .loadingModel: state.statusMessage
        case .idle: "Ready — \(mode == RecordMode.hold.rawValue ? "hold" : "press") \(hotkeyLabel) to dictate"
        case .recording: "Listening…"
        case .transcribing: "Transcribing…"
        case .cleaning: "Cleaning up…"
        }
    }

    private func preview(_ text: String) -> String {
        text.count > 60 ? String(text.prefix(60)) + "…" : text
    }
}

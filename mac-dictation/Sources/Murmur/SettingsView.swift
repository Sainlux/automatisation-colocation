import AVFoundation
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }
            CleanupSettings().tabItem { Label("Cleanup", systemImage: "wand.and.stars") }
            HistoryView().tabItem { Label("History", systemImage: "clock") }
        }
        .frame(width: 560, height: 470)
        .onAppear { NSApp.activate(ignoringOtherApps: true) }
    }
}

// MARK: - General

struct GeneralSettings: View {
    @EnvironmentObject var state: AppState
    @AppStorage(Pref.whisperModel) private var model = WhisperModel.turbo.rawValue
    @AppStorage(Pref.language) private var language = "auto"
    @AppStorage(Pref.hotkey) private var hotkey = HotkeyPreset.optionSpace.rawValue
    @AppStorage(Pref.recordMode) private var mode = RecordMode.hold.rawValue
    @AppStorage(Pref.autoPaste) private var autoPaste = true
    @AppStorage(Pref.restoreClipboard) private var restoreClipboard = true
    @AppStorage(Pref.playSounds) private var playSounds = true
    @State private var axTrusted = TextInserter.hasAccessibility

    var body: some View {
        Form {
            Section("Speech recognition (runs on this Mac)") {
                Picker("Model", selection: $model) {
                    ForEach(WhisperModel.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .onChange(of: model) { Task { await state.loadModel() } }
                Picker("Language", selection: $language) {
                    ForEach(languages, id: \.code) { Text($0.name).tag($0.code) }
                }
                if state.phase == .loadingModel {
                    HStack { ProgressView().controlSize(.small); Text(state.statusMessage).foregroundStyle(.secondary) }
                }
            }

            Section("Shortcut") {
                Picker("Hotkey", selection: $hotkey) {
                    ForEach(HotkeyPreset.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .onChange(of: hotkey) { state.reloadHotkey() }
                Picker("Mode", selection: $mode) {
                    ForEach(RecordMode.allCases) { Text($0.label).tag($0.rawValue) }
                }
            }

            Section("Output") {
                Toggle("Paste into the active app automatically", isOn: $autoPaste)
                Toggle("Restore my clipboard after pasting", isOn: $restoreClipboard)
                Toggle("Play start/stop sounds", isOn: $playSounds)
            }

            Section("Permissions") {
                PermissionRow(title: "Microphone", granted: state.micAllowed,
                              url: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
                PermissionRow(title: "Accessibility (needed for auto-paste)", granted: axTrusted,
                              url: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")
                Button("Re-check permissions") {
                    axTrusted = TextInserter.hasAccessibility
                    if !axTrusted { TextInserter.requestAccessibility() }
                    Task { state.micAllowed = await AudioRecorder.requestPermission() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

struct PermissionRow: View {
    let title: String
    let granted: Bool
    let url: String

    var body: some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(granted ? .green : .red)
            Text(title)
            Spacer()
            if !granted {
                Button("Open Settings") {
                    if let u = URL(string: url) { NSWorkspace.shared.open(u) }
                }
            }
        }
    }
}

// MARK: - Cleanup

struct CleanupSettings: View {
    @AppStorage(Pref.cleanupProvider) private var provider = CleanupProvider.off.rawValue
    @AppStorage(Pref.cleanupStyle) private var style = CleanupStyle.clean.rawValue
    @AppStorage(Pref.customPrompt) private var customPrompt = CleanupStyle.clean.prompt
    @AppStorage(Pref.vocabulary) private var vocabulary = ""
    @AppStorage(Pref.serverURL) private var serverURL = "http://localhost:11434/v1"
    @AppStorage(Pref.serverModel) private var serverModel = "llama3.2"

    @State private var testInput = "um so I think we should uh meet on tuesday no wait wednesday at like 3pm"
    @State private var testOutput = ""
    @State private var testing = false

    var body: some View {
        Form {
            Section("Cleanup engine") {
                Picker("Engine", selection: $provider) {
                    ForEach(CleanupProvider.allCases) { Text($0.label).tag($0.rawValue) }
                }
                if provider == CleanupProvider.apple.rawValue, let problem = Cleaner.appleAvailability {
                    Text(problem).font(.callout).foregroundStyle(.orange)
                }
                if provider == CleanupProvider.localLLM.rawValue {
                    TextField("Server URL", text: $serverURL)
                    TextField("Model name", text: $serverModel)
                    Text("Ollama: http://localhost:11434/v1 (run `ollama pull llama3.2`). LM Studio: http://localhost:1234/v1.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            if provider != CleanupProvider.off.rawValue {
                Section("Style") {
                    Picker("Style", selection: $style) {
                        ForEach(CleanupStyle.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    if style == CleanupStyle.custom.rawValue {
                        TextEditor(text: $customPrompt)
                            .font(.body.monospaced())
                            .frame(height: 90)
                    }
                    TextField("Vocabulary (names, jargon — comma separated)", text: $vocabulary)
                }

                Section("Try it") {
                    TextField("Sample transcript", text: $testInput, axis: .vertical)
                    HStack {
                        Button(testing ? "Running…" : "Run cleanup") { runTest() }
                            .disabled(testing)
                        if testing { ProgressView().controlSize(.small) }
                    }
                    if !testOutput.isEmpty {
                        Text(testOutput).textSelection(.enabled)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func runTest() {
        testing = true
        testOutput = ""
        Task {
            do {
                testOutput = try await Cleaner.clean(
                    testInput,
                    provider: CleanupProvider(rawValue: provider) ?? .off,
                    style: CleanupStyle(rawValue: style) ?? .clean,
                    customPrompt: customPrompt, vocabulary: vocabulary,
                    serverURL: serverURL, serverModel: serverModel)
            } catch {
                testOutput = "Error: \(error.localizedDescription)"
            }
            testing = false
        }
    }
}

// MARK: - History

struct HistoryView: View {
    @EnvironmentObject var state: AppState

    var body: some View {
        VStack(alignment: .leading) {
            if state.history.isEmpty {
                ContentUnavailableView("No dictations yet", systemImage: "waveform",
                                       description: Text("Hold your hotkey and start speaking."))
            } else {
                List(state.history) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text(item.date, style: .date) + Text(" ") + Text(item.date, style: .time)
                            Spacer()
                            Button("Copy") { TextInserter.copy(item.text) }
                            if item.cleaned != nil {
                                Button("Copy raw") { TextInserter.copy(item.raw) }
                            }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        Text(item.text).textSelection(.enabled)
                    }
                    .padding(.vertical, 4)
                }
                HStack {
                    Spacer()
                    Button("Clear History", role: .destructive) { state.clearHistory() }
                }
                .padding([.horizontal, .bottom])
            }
        }
    }
}

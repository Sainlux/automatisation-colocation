import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            GeneralSettings().tabItem { Label("Général", systemImage: "gearshape") }
            CleanupSettings().tabItem { Label("Nettoyage", systemImage: "wand.and.stars") }
            HistoryView().tabItem { Label("Historique", systemImage: "clock") }
        }
        .frame(width: 560, height: 540)
        .environment(\.locale, Locale(identifier: "fr_FR"))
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

    var body: some View {
        Form {
            Section("Dictée") {
                Picker("Raccourci", selection: $hotkey) {
                    ForEach(HotkeyPreset.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .onChange(of: hotkey) { state.reloadHotkey() }
                if state.hotkeyTaken {
                    Label("Ce raccourci est déjà pris par une autre app. Choisissez-en un autre.",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                }
                Picker("Utilisation", selection: $mode) {
                    ForEach(RecordMode.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Picker("Langue parlée", selection: $language) {
                    ForEach(languages, id: \.code) { Text($0.name).tag($0.code) }
                }
                Toggle("Sons au début et à la fin", isOn: $playSounds)
            }

            Section("Texte") {
                Toggle("Coller automatiquement là où se trouve le curseur", isOn: $autoPaste)
                Toggle("Remettre ensuite mon presse-papiers comme avant", isOn: $restoreClipboard)
                    .disabled(!autoPaste)
            }

            Section("Modèle vocal") {
                Picker("Qualité", selection: $model) {
                    ForEach(WhisperModel.allCases) { Text($0.label).tag($0.rawValue) }
                }
                .disabled(!canChangeModel)
                .onChange(of: model) { Task { await state.loadModel() } }
                HStack {
                    Text(state.modelStatus).foregroundStyle(.secondary)
                    Spacer()
                    if state.phase == .loadingModel {
                        ProgressView(value: state.downloadProgress).frame(width: 140)
                    } else if !state.modelReady {
                        Button("Réessayer") { Task { await state.loadModel() } }
                    }
                }
            }

            Section("Autorisations") {
                PermissionRow(title: "Micro", granted: state.micAccess == .granted,
                              allow: state.requestMicrophone)
                PermissionRow(title: "Accessibilité (pour coller le texte)", granted: state.canPaste,
                              allow: state.requestPasting)
            }
        }
        .formStyle(.grouped)
        .task {
            while !Task.isCancelled {
                state.refreshPermissions()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Swapping the model mid-dictation would lose what is being said.
    private var canChangeModel: Bool {
        switch state.phase {
        case .idle, .error: true
        default: false
        }
    }
}

struct PermissionRow: View {
    let title: String
    let granted: Bool
    let allow: () -> Void

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            if granted { DoneMark() } else { Button("Autoriser", action: allow) }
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

    @State private var testInput = "euh donc la réunion de mardi, non attends, mercredi à quinze heures est euh confirmée"
    @State private var testOutput = ""
    @State private var testFailed = false
    @State private var testing = false

    var body: some View {
        Form {
            Section {
                Picker("Nettoyer avec", selection: $provider) {
                    ForEach(CleanupProvider.allCases) { Text($0.label).tag($0.rawValue) }
                }
                if provider == CleanupProvider.apple.rawValue, let problem = Cleaner.appleAvailability {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").font(.callout)
                }
                if provider == CleanupProvider.localLLM.rawValue {
                    TextField("Adresse du serveur", text: $serverURL)
                    TextField("Nom du modèle", text: $serverModel)
                }
            } footer: {
                if provider == CleanupProvider.off.rawValue {
                    Text("Le texte est collé tel que vous l'avez dit, avec les hésitations.")
                } else if provider == CleanupProvider.localLLM.rawValue {
                    Text("Ollama : http://localhost:11434/v1, après « ollama pull llama3.2 ». LM Studio : http://localhost:1234/v1.")
                }
            }

            if provider != CleanupProvider.off.rawValue {
                Section {
                    Picker("Style", selection: $style) {
                        ForEach(CleanupStyle.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    if style == CleanupStyle.custom.rawValue {
                        TextEditor(text: $customPrompt)
                            .font(.body.monospaced())
                            .frame(height: 90)
                            .accessibilityLabel("Consigne personnalisée")
                    }
                    TextField("Vocabulaire", text: $vocabulary, prompt: Text("Annecy, Gospel Center…"))
                } footer: {
                    Text("Vocabulaire : les noms à bien orthographier, séparés par des virgules.")
                }

                Section("Essayer") {
                    TextField("Texte dicté", text: $testInput, axis: .vertical)
                    HStack {
                        Button("Nettoyer") { runTest() }
                            .disabled(testing || testInput.isEmpty)
                        if testing { ProgressView().controlSize(.small) }
                    }
                    if !testOutput.isEmpty {
                        if testFailed {
                            Label(testOutput, systemImage: "exclamationmark.triangle.fill")
                        } else {
                            Text(testOutput).textSelection(.enabled)
                        }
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
                testFailed = false
            } catch {
                testOutput = error.localizedDescription
                testFailed = true
            }
            testing = false
        }
    }
}

// MARK: - History

struct HistoryView: View {
    @EnvironmentObject var state: AppState
    @State private var confirmClear = false

    var body: some View {
        if state.history.isEmpty {
            ContentUnavailableView("Aucune dictée pour l'instant", systemImage: "waveform",
                                   description: Text("Vos 100 dernières dictées apparaîtront ici. Elles restent sur ce Mac."))
        } else {
            VStack(spacing: 0) {
                List(state.history) { HistoryRow(item: $0) }
                HStack {
                    Text("Gardées sur ce Mac, 100 au maximum.").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Tout effacer…", role: .destructive) { confirmClear = true }
                }
                .padding(12)
            }
            .confirmationDialog("Effacer toutes les dictées ?", isPresented: $confirmClear) {
                Button("Tout effacer", role: .destructive) { state.clearHistory() }
                Button("Annuler", role: .cancel) {}
            } message: {
                Text("Cette action est définitive.")
            }
        }
    }
}

struct HistoryRow: View {
    let item: HistoryItem
    @State private var copied = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(item.date, format: .dateTime.day().month().hour().minute())
                    .font(.callout).foregroundStyle(.secondary).monospacedDigit()
                Text(item.text).textSelection(.enabled)
            }
            Spacer(minLength: 0)
            Button(copied ? "Copié" : "Copier") {
                TextInserter.copy(item.text)
                copied = true
                Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
            }
            .fixedSize()
        }
        .padding(.vertical, 6)
        .contextMenu {
            Button("Copier") { TextInserter.copy(item.text) }
            if item.cleaned != nil {
                Button("Copier le texte brut") { TextInserter.copy(item.raw) }
            }
        }
    }
}

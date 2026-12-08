import SwiftUI
import AVFoundation
import ScreenCaptureKit

struct HomeView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var store: ProjectStore
    @EnvironmentObject var devices: CameraMicCapture
    @EnvironmentObject var engine: RecordingEngine
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 0) {
            RecorderPanel()
                .frame(width: 360)
                .background(.background.secondary)
            Divider()
            LibraryView()
        }
        .onChange(of: engine.finishedBundle) { _, bundle in
            guard let bundle else { return }
            openWindow(id: "editor", value: bundle.url)
            engine.finishedBundle = nil
        }
        .alert("Framecast", isPresented: Binding(
            get: { engine.errorMessage != nil },
            set: { if !$0 { engine.errorMessage = nil } })) {
            Button("Open System Settings") { Permissions.openPrivacySettings("Privacy_ScreenCapture") }
            Button("OK", role: .cancel) {}
        } message: {
            Text(engine.errorMessage ?? "")
        }
    }
}

// MARK: - Recorder

struct RecorderPanel: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var devices: CameraMicCapture
    @EnvironmentObject var engine: RecordingEngine

    enum SourceKind: String, CaseIterable, Identifiable {
        case display = "Display", window = "Window"
        var id: String { rawValue }
    }

    @State private var sourceKind: SourceKind = .display
    @State private var sources: [CaptureSource] = []
    @State private var content: SCShareableContent?
    @State private var selectedSourceID: String?
    @State private var systemAudio = true
    @State private var showCursor = true
    @AppStorage("countdown") private var countdown = 3
    @State private var screenPermission = Permissions.hasScreenRecording
    @State private var loadError: String?

    private var visibleSources: [CaptureSource] {
        sources.filter {
            switch ($0, sourceKind) {
            case (.display, .display), (.window, .window): true
            default: false
            }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("New recording").font(.title2.bold())

                if !screenPermission {
                    PermissionBanner(
                        title: "Screen recording is off",
                        message: "Allow Framecast in System Settings › Privacy & Security › Screen & System Audio Recording, then relaunch.",
                        action: "Grant access") {
                            Permissions.requestScreenRecording()
                            Permissions.openPrivacySettings("Privacy_ScreenCapture")
                        }
                }

                section("Capture") {
                    Picker("", selection: $sourceKind) {
                        ForEach(SourceKind.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    Picker("Source", selection: $selectedSourceID) {
                        ForEach(visibleSources) { Text($0.title).tag(Optional($0.id)) }
                    }
                    .labelsHidden()

                    HStack {
                        Button("Refresh") { Task { await loadSources() } }
                            .controlSize(.small)
                        if let loadError { Text(loadError).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
                    }
                }

                section("Camera") {
                    Toggle("Record camera", isOn: $devices.cameraEnabled)
                    if devices.cameraEnabled {
                        Picker("Camera", selection: $devices.selectedCameraID) {
                            ForEach(devices.cameras, id: \.uniqueID) { Text($0.localizedName).tag(Optional($0.uniqueID)) }
                        }
                        .labelsHidden()
                        CameraPreview(session: devices.session, mirrored: true)
                            .aspectRatio(16 / 9, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }
                }

                section("Audio") {
                    Toggle("Record microphone", isOn: $devices.micEnabled)
                    if devices.micEnabled {
                        Picker("Microphone", selection: $devices.selectedMicID) {
                            ForEach(devices.microphones, id: \.uniqueID) { Text($0.localizedName).tag(Optional($0.uniqueID)) }
                        }
                        .labelsHidden()
                        LevelMeter(level: devices.micLevel)
                    }
                    Toggle("Record system audio", isOn: $systemAudio)
                }

                section("Options") {
                    Toggle("Show cursor", isOn: $showCursor)
                    Picker("Countdown", selection: $countdown) {
                        Text("Off").tag(0)
                        Text("3 seconds").tag(3)
                        Text("5 seconds").tag(5)
                    }
                }

                Button(action: startRecording) {
                    HStack {
                        Image(systemName: "record.circle.fill")
                        Text("Start recording")
                    }
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
                .controlSize(.large)
                .disabled(selectedSource == nil || engine.isActive)
                .keyboardShortcut(.return, modifiers: [.command])

                Text("Tip: stop from the floating control bar or the menu bar icon.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .task {
            await requestDevicePermissions()
            devices.startPreview()
            await loadSources()
        }
        .onDisappear { if !engine.isActive { devices.stopPreview() } }
        .onChange(of: sourceKind) { _, _ in
            if !visibleSources.contains(where: { $0.id == selectedSourceID }) {
                selectedSourceID = visibleSources.first?.id
            }
        }
        .onChange(of: model.recordRequest) { _, _ in startRecording() }
    }

    private var selectedSource: CaptureSource? {
        sources.first { $0.id == selectedSourceID }
    }

    private func requestDevicePermissions() async {
        _ = await Permissions.request(.video)
        _ = await Permissions.request(.audio)
        devices.refreshDevices()
    }

    private func loadSources() async {
        screenPermission = Permissions.hasScreenRecording
        do {
            let result = try await ShareableContent.load()
            sources = result.sources
            content = result.content
            loadError = nil
            if !visibleSources.contains(where: { $0.id == selectedSourceID }) {
                selectedSourceID = visibleSources.first?.id
            }
        } catch {
            loadError = "Couldn't list screens. Check the Screen Recording permission."
        }
    }

    private func startRecording() {
        guard let source = selectedSource, let content, !engine.isActive else { return }
        engine.start(RecordingOptions(
            source: source,
            content: content,
            recordCamera: devices.cameraEnabled,
            recordMicrophone: devices.micEnabled,
            recordSystemAudio: systemAudio,
            showCursor: showCursor,
            countdown: countdown))
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased()).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content()
        }
    }
}

struct LevelMeter: View {
    var level: Double
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule()
                    .fill(LinearGradient(colors: [.green, .yellow, .red], startPoint: .leading, endPoint: .trailing))
                    .frame(width: geo.size.width * level)
                    .animation(.linear(duration: 0.08), value: level)
            }
        }
        .frame(height: 6)
    }
}

struct PermissionBanner: View {
    var title: String
    var message: String
    var action: String
    var perform: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(.orange)
            Text(message).font(.callout).foregroundStyle(.secondary)
            Button(action, action: perform).controlSize(.small)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).fill(.orange.opacity(0.1)))
    }
}

// MARK: - Library

struct LibraryView: View {
    @EnvironmentObject var store: ProjectStore
    @Environment(\.openWindow) private var openWindow
    @State private var renaming: ProjectStore.Entry?
    @State private var newName = ""

    private let columns = [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 16)]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Recordings").font(.title2.bold())
                Spacer()
                Button {
                    NSWorkspace.shared.open(store.root)
                } label: { Label("Show in Finder", systemImage: "folder") }
            }
            .padding(20)

            if store.entries.isEmpty {
                ContentUnavailableView("No recordings yet",
                                       systemImage: "video.badge.plus",
                                       description: Text("Pick a screen, turn on your camera and mic, and hit Start recording."))
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(store.entries) { entry in
                            RecordingCard(entry: entry)
                                .onTapGesture(count: 2) { openWindow(id: "editor", value: entry.bundle.url) }
                                .contextMenu {
                                    Button("Open in Editor") { openWindow(id: "editor", value: entry.bundle.url) }
                                    Button("Rename…") { newName = entry.name; renaming = entry }
                                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([entry.bundle.url]) }
                                    Divider()
                                    Button("Move to Trash", role: .destructive) { store.delete(entry) }
                                }
                        }
                    }
                    .padding([.horizontal, .bottom], 20)
                }
            }
        }
        .onAppear { store.reload() }
        .sheet(item: $renaming) { entry in
            VStack(alignment: .leading, spacing: 12) {
                Text("Rename recording").font(.headline)
                TextField("Name", text: $newName).frame(width: 320)
                HStack {
                    Spacer()
                    Button("Cancel") { renaming = nil }
                    Button("Rename") { store.rename(entry, to: newName); renaming = nil }
                        .keyboardShortcut(.defaultAction)
                }
            }
            .padding(20)
        }
    }
}

struct RecordingCard: View {
    let entry: ProjectStore.Entry
    @State private var thumbnail: NSImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                Rectangle().fill(.quaternary)
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .overlay {
                        if let thumbnail {
                            Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Image(systemName: "film").font(.largeTitle).foregroundStyle(.tertiary)
                        }
                    }
                    .clipped()
                Text(formatTime(entry.duration))
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Capsule().fill(.black.opacity(0.6)))
                    .foregroundStyle(.white)
                    .padding(6)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            Text(entry.name).font(.callout.weight(.medium)).lineLimit(1)
            Text(entry.createdAt, style: .date).font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .task(id: entry.id) {
            thumbnail = NSImage(contentsOf: entry.bundle.thumbnail)
        }
    }
}

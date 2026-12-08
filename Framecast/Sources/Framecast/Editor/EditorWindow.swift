import SwiftUI
import AVKit

struct EditorWindow: View {
    let bundle: ProjectBundle
    @StateObject private var model: EditorModel
    @State private var showExport = false
    @FocusState private var focused: Bool

    init(bundle: ProjectBundle) {
        self.bundle = bundle
        _model = StateObject(wrappedValue: EditorModel(bundle: bundle))
    }

    var body: some View {
        Group {
            if let error = model.loadError, model.project == nil {
                ContentUnavailableView("Can't open recording", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
            } else {
                editor
            }
        }
        .navigationTitle(model.project?.name ?? "Editor")
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                Button { model.undo() } label: { Image(systemName: "arrow.uturn.backward") }
                    .help("Undo (⌘Z)")
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!model.canUndo)
                Button { model.redo() } label: { Image(systemName: "arrow.uturn.forward") }
                    .help("Redo (⇧⌘Z)")
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!model.canRedo)
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.player.pause()
                    model.saveNow()
                    showExport = true
                } label: {
                    Label("Export", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut("e", modifiers: .command)
            }
        }
        .sheet(isPresented: $showExport) {
            ExportSheet(model: model)
        }
        .onDisappear { model.tearDown() }
    }

    private var editor: some View {
        HSplitView {
            VSplitView {
                PreviewArea(model: model)
                    .frame(minHeight: 320)
                    .contentShape(Rectangle())
                    .onTapGesture { focused = true; model.togglePlay() }
                TimelineView(model: model)
                    .frame(minHeight: 200, idealHeight: 240)
            }
            .focusable()
            .focusEffectDisabled()
            .focused($focused)
            .onKeyPress(.space) { model.togglePlay(); return .handled }
            .onKeyPress(.leftArrow) { model.step(-1.0 / 30); return .handled }
            .onKeyPress(.rightArrow) { model.step(1.0 / 30); return .handled }
            .onKeyPress(.delete) { model.deleteSelection(); return .handled }
            .onKeyPress(.deleteForward) { model.deleteSelection(); return .handled }
            .onAppear { focused = true }

            InspectorView(model: model)
                .frame(minWidth: 300, idealWidth: 330, maxWidth: 420)
        }
    }
}

struct PreviewArea: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        ZStack {
            Color(white: 0.08)
            if let info = model.info {
                let base = model.edit.aspect.baseSize(screenAspect: info.screenAspect)
                PlayerLayerView(player: model.player)
                    .aspectRatio(base.width / base.height, contentMode: .fit)
                    .shadow(color: .black.opacity(0.4), radius: 12)
                    .padding(24)
            }
        }
    }
}

/// Minimal AVPlayerLayer host (no transport controls; the timeline drives playback).
struct PlayerLayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> PlayerNSView {
        let view = PlayerNSView()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ view: PlayerNSView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }

    final class PlayerNSView: NSView {
        let playerLayer = AVPlayerLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer = CALayer()
            playerLayer.videoGravity = .resizeAspect
            layer?.addSublayer(playerLayer)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            playerLayer.frame = bounds
            CATransaction.commit()
        }
    }
}

// MARK: - Export

struct ExportSheet: View {
    @ObservedObject var model: EditorModel
    @Environment(\.dismiss) private var dismiss

    @State private var settings = ExportSettings()
    @State private var progress: Double = 0
    @State private var exporting = false
    @State private var exportTask: Task<Void, Never>?
    @State private var result: URL?
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Export video").font(.title2.bold())

            if let result {
                Label("Exported \(result.lastPathComponent)", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                HStack {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([result]) }
                    Button("Copy file") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.writeObjects([result as NSURL])
                    }
                    .help("Paste it straight into Slack, Mail, Messages…")
                    ShareLink(item: result) { Label("Share…", systemImage: "square.and.arrow.up") }
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
            } else {
                Form {
                    Picker("Resolution", selection: $settings.resolution) {
                        ForEach(ExportResolution.allCases) { Text($0.label).tag($0) }
                    }
                    Picker("Codec", selection: $settings.codec) {
                        ForEach(ExportCodec.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Picker("Frame rate", selection: $settings.frameRate) {
                        Text("30 fps").tag(Int32(30))
                        Text("60 fps").tag(Int32(60))
                    }
                    if let info = model.info {
                        let size = Exporter.renderSize(edit: model.edit, info: info, resolution: settings.resolution)
                        LabeledContent("Output", value: "\(Int(size.width)) × \(Int(size.height)) · \(model.edit.aspect.rawValue)")
                    }
                }
                .formStyle(.grouped)
                .disabled(exporting)

                if exporting {
                    ProgressView(value: progress) {
                        Text("Exporting… \(Int(progress * 100))%")
                    }
                }
                if let error {
                    Text(error).foregroundStyle(.red).font(.callout)
                }

                HStack {
                    Spacer()
                    Button("Cancel") {
                        if exporting { exportTask?.cancel() } else { dismiss() }
                    }
                    .keyboardShortcut(.cancelAction)
                    Button("Export…") { chooseDestinationAndExport() }
                        .keyboardShortcut(.defaultAction)
                        .disabled(exporting)
                }
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    @MainActor
    private func chooseDestinationAndExport() {
        guard let project = model.project, let built = model.built else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = project.name + ".mp4"
        panel.directoryURL = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }

        exporting = true
        error = nil
        progress = 0
        let edit = model.edit
        let cursor = model.cursor
        let settings = settings
        exportTask = Task { @MainActor in
            do {
                try await Exporter.export(built: built, edit: edit, info: project.info, cursor: cursor,
                                          settings: settings, to: url) { value in
                    progress = value
                }
                result = url
            } catch is CancellationError {
                error = "Export cancelled."
            } catch {
                self.error = error.localizedDescription
            }
            exporting = false
        }
    }
}

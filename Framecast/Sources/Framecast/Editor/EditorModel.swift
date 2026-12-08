import SwiftUI
import AVFoundation
import Combine

enum SegmentKind: String, CaseIterable {
    case cut, zoom, layout, text
}

struct SegmentSelection: Equatable {
    var kind: SegmentKind
    var id: UUID
}

enum InspectorTab: String, CaseIterable, Identifiable {
    case background = "Background", camera = "Camera", zoom = "Zoom", text = "Text", audio = "Audio"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .background: "photo"
        case .camera: "person.crop.circle"
        case .zoom: "plus.magnifyingglass"
        case .text: "textformat"
        case .audio: "waveform"
        }
    }
}

@MainActor
final class EditorModel: ObservableObject {
    let bundle: ProjectBundle
    @Published private(set) var project: ProjectFile?
    @Published var loadError: String?
    let cursor: CursorTrack

    @Published var edit = EditState() {
        didSet { if edit != oldValue { editDidChange(from: oldValue) } }
    }
    @Published var selection: SegmentSelection?
    @Published var tab: InspectorTab = .background
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var isPlaying = false
    @Published var pixelsPerSecond: Double = 60
    @Published private(set) var thumbnail: NSImage?

    let player = AVPlayer()
    private(set) var built: BuiltComposition?
    private var timeObserver: Any?
    private var saveTask: Task<Void, Never>?
    private var rebuildTask: Task<Void, Never>?
    private var undoStack: [EditState] = []
    private var redoStack: [EditState] = []
    private var lastUndoPush = Date.distantPast
    private var applyingHistory = false
    private var statusObserver: AnyCancellable?

    var duration: Double { project?.info.duration ?? 0 }
    var info: RecordingInfo? { project?.info }
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    init(bundle: ProjectBundle) {
        self.bundle = bundle
        self.cursor = bundle.loadCursor()
        do {
            let project = try bundle.load()
            self.project = project
            self.edit = project.edit
        } catch {
            loadError = "Couldn't open this recording: \(error.localizedDescription)"
        }
        thumbnail = NSImage(contentsOf: bundle.thumbnail)
        player.actionAtItemEnd = .pause
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
                MainActor.assumeIsolated { self?.playerTimeChanged(time) }
            }
        statusObserver = player.publisher(for: \.timeControlStatus)
            .receive(on: RunLoop.main)
            .sink { [weak self] status in self?.isPlaying = status == .playing }
        Task { await rebuild(keepTime: 0) }
    }

    func tearDown() {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player.pause()
        saveNow()
    }

    // MARK: Composition

    private var previewSize: CGSize {
        guard let info else { return CGSize(width: 1280, height: 720) }
        let base = edit.aspect.baseSize(screenAspect: info.screenAspect)
        let f = 0.75
        return CGSize(width: (base.width * f).evenRounded, height: (base.height * f).evenRounded)
    }

    private func rebuild(keepTime: Double) async {
        guard let project else { return }
        do {
            let built = try await CompositionBuilder.build(bundle: bundle, info: project.info, edit: edit)
            self.built = built
            let item = AVPlayerItem(asset: built.composition)
            item.videoComposition = built.videoComposition(edit: edit, info: project.info, cursor: cursor,
                                                           renderSize: previewSize, frameRate: 30)
            item.audioMix = built.audioMix(edit.audio)
            player.replaceCurrentItem(with: item)
            seek(toSource: keepTime)
        } catch {
            loadError = error.localizedDescription
        }
    }

    /// Re-applies the visual edits to the current player item (cheap).
    private func refreshComposition() {
        guard let built, let info, let item = player.currentItem else { return }
        item.videoComposition = built.videoComposition(edit: edit, info: info, cursor: cursor,
                                                       renderSize: previewSize, frameRate: 30)
        item.audioMix = built.audioMix(edit.audio)
        if !isPlaying {
            // Force a redraw of the paused frame.
            player.seek(to: item.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero)
        }
    }

    private func editDidChange(from old: EditState) {
        // Undo history (coalesce rapid changes such as slider drags).
        if !applyingHistory {
            let now = Date()
            if now.timeIntervalSince(lastUndoPush) > 0.6 {
                undoStack.append(old)
                if undoStack.count > 200 { undoStack.removeFirst() }
                lastUndoPush = now
            }
            redoStack.removeAll()
        }

        if edit.cuts != old.cuts {
            rebuildTask?.cancel()
            let time = currentTime
            rebuildTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                await self?.rebuild(keepTime: time)
            }
        } else {
            refreshComposition()
        }
        scheduleSave()
    }

    // MARK: Undo

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        redoStack.append(edit)
        applyingHistory = true
        edit = previous
        applyingHistory = false
        lastUndoPush = .distantPast
    }

    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(edit)
        applyingHistory = true
        edit = next
        applyingHistory = false
        lastUndoPush = .distantPast
    }

    // MARK: Saving

    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        guard var project else { return }
        project.edit = edit
        self.project = project
        try? bundle.save(project)
    }

    // MARK: Playback

    private func playerTimeChanged(_ time: CMTime) {
        guard let built else { return }
        currentTime = built.timeMap.sourceTime(forOutput: time.seconds)
    }

    func togglePlay() {
        if isPlaying {
            player.pause()
        } else {
            if let built, built.timeMap.outputTime(forSource: currentTime) >= built.timeMap.outputDuration - 0.05 {
                seek(toSource: 0)
            }
            player.play()
        }
    }

    func seek(toSource t: Double) {
        let clamped = min(max(0, t), duration)
        currentTime = clamped
        guard let built else { return }
        let output = built.timeMap.outputTime(forSource: clamped)
        player.seek(to: CMTime(seconds: output, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func step(_ delta: Double) { seek(toSource: currentTime + delta) }

    // MARK: Segments

    func span(of selection: SegmentSelection) -> TimeSpan? {
        switch selection.kind {
        case .cut: return nil
        case .zoom: return edit.zooms.first { $0.id == selection.id }?.span
        case .layout: return edit.layoutSegments.first { $0.id == selection.id }?.span
        case .text: return edit.texts.first { $0.id == selection.id }?.span
        }
    }

    func setSpan(_ span: TimeSpan, kind: SegmentKind, id: UUID, cutIndex: Int? = nil) {
        let s = TimeSpan(start: max(0, span.start), end: min(duration, max(span.end, span.start + 0.1)))
        switch kind {
        case .cut:
            if let i = cutIndex, edit.cuts.indices.contains(i) { edit.cuts[i] = s }
        case .zoom:
            if let i = edit.zooms.firstIndex(where: { $0.id == id }) { edit.zooms[i].span = s }
        case .layout:
            if let i = edit.layoutSegments.firstIndex(where: { $0.id == id }) { edit.layoutSegments[i].span = s }
        case .text:
            if let i = edit.texts.firstIndex(where: { $0.id == id }) { edit.texts[i].span = s }
        }
    }

    private func spanAtPlayhead(length: Double) -> TimeSpan {
        let start = min(currentTime, max(0, duration - 0.5))
        return TimeSpan(start: start, end: min(duration, start + length))
    }

    func addZoom() {
        let zoom = ZoomSegment(span: spanAtPlayhead(length: 3))
        edit.zooms.append(zoom)
        selection = SegmentSelection(kind: .zoom, id: zoom.id)
        tab = .zoom
    }

    func autoZoom() {
        let zooms = SceneGeometry.autoZooms(from: cursor.clicks, duration: duration)
        edit.zooms = zooms
        selection = zooms.first.map { SegmentSelection(kind: .zoom, id: $0.id) }
        tab = .zoom
    }

    func addText() {
        let text = TextOverlay(span: spanAtPlayhead(length: 3))
        edit.texts.append(text)
        selection = SegmentSelection(kind: .text, id: text.id)
        tab = .text
    }

    func addLayoutChange() {
        var layout = edit.cameraLayout
        layout.kind = layout.kind == .sideBySide ? .cameraOnly : .sideBySide
        let segment = LayoutSegment(span: spanAtPlayhead(length: 4), layout: layout)
        edit.layoutSegments.append(segment)
        selection = SegmentSelection(kind: .layout, id: segment.id)
        tab = .camera
    }

    func addCut() {
        edit.cuts.append(spanAtPlayhead(length: 2))
        selection = nil
    }

    func trimStartToPlayhead() {
        guard currentTime > 0.05 else { return }
        edit.cuts.removeAll { $0.start <= 0.001 }
        edit.cuts.append(TimeSpan(start: 0, end: currentTime))
    }

    func trimEndAtPlayhead() {
        guard currentTime < duration - 0.05 else { return }
        edit.cuts.removeAll { $0.end >= duration - 0.001 }
        edit.cuts.append(TimeSpan(start: currentTime, end: duration))
    }

    func removeCut(at index: Int) {
        guard edit.cuts.indices.contains(index) else { return }
        edit.cuts.remove(at: index)
    }

    func deleteSelection() {
        guard let selection else { return }
        switch selection.kind {
        case .cut: break
        case .zoom: edit.zooms.removeAll { $0.id == selection.id }
        case .layout: edit.layoutSegments.removeAll { $0.id == selection.id }
        case .text: edit.texts.removeAll { $0.id == selection.id }
        }
        self.selection = nil
    }

    func select(_ selection: SegmentSelection?) {
        self.selection = selection
        guard let selection else { return }
        switch selection.kind {
        case .zoom: tab = .zoom
        case .layout: tab = .camera
        case .text: tab = .text
        case .cut: break
        }
    }

    // MARK: Bindings for the inspector

    func zoomBinding(_ id: UUID) -> Binding<ZoomSegment>? {
        guard edit.zooms.contains(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { self.edit.zooms.first { $0.id == id } ?? ZoomSegment(span: TimeSpan(start: 0, end: 1)) },
            set: { newValue in
                if let i = self.edit.zooms.firstIndex(where: { $0.id == id }) { self.edit.zooms[i] = newValue }
            })
    }

    func textBinding(_ id: UUID) -> Binding<TextOverlay>? {
        guard edit.texts.contains(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { self.edit.texts.first { $0.id == id } ?? TextOverlay(span: TimeSpan(start: 0, end: 1)) },
            set: { newValue in
                if let i = self.edit.texts.firstIndex(where: { $0.id == id }) { self.edit.texts[i] = newValue }
            })
    }

    func layoutBinding(_ id: UUID) -> Binding<CameraLayout>? {
        guard edit.layoutSegments.contains(where: { $0.id == id }) else { return nil }
        return Binding(
            get: { self.edit.layoutSegments.first { $0.id == id }?.layout ?? self.edit.cameraLayout },
            set: { newValue in
                if let i = self.edit.layoutSegments.firstIndex(where: { $0.id == id }) {
                    self.edit.layoutSegments[i].layout = newValue
                }
            })
    }
}

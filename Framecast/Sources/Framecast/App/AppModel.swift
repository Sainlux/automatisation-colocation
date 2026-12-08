import SwiftUI
import Combine
import AppKit

@MainActor
final class AppModel: ObservableObject {
    let store: ProjectStore
    let devices: CameraMicCapture
    let engine: RecordingEngine
    private let panels: RecordingPanels

    /// Bumped by the "New Recording" menu command; HomeView starts a recording when it changes.
    @Published var recordRequest = 0

    init() {
        let store = ProjectStore()
        let devices = CameraMicCapture()
        let engine = RecordingEngine(devices: devices, store: store)
        self.store = store
        self.devices = devices
        self.engine = engine
        self.panels = RecordingPanels(engine: engine, devices: devices)
    }

    func requestRecord() { recordRequest += 1 }
}

/// Floating windows shown while recording: countdown, control bar, camera bubble.
/// Framecast's own windows are excluded from the capture, so none of these end up in the video.
@MainActor
final class RecordingPanels {
    private let engine: RecordingEngine
    private let devices: CameraMicCapture
    private var cancellables: Set<AnyCancellable> = []
    private var countdownPanel: NSPanel?
    private var controlPanel: NSPanel?
    private var cameraPanel: NSPanel?
    private var hiddenWindows: [NSWindow] = []

    init(engine: RecordingEngine, devices: CameraMicCapture) {
        self.engine = engine
        self.devices = devices
        engine.$phase
            .removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] phase in self?.update(for: phase) }
            .store(in: &cancellables)
    }

    private func update(for phase: RecordingEngine.Phase) {
        switch phase {
        case .countdown(let n):
            hideMainWindows()
            if n > 0 { showCountdown(n) } else { closeCountdown() }
        case .starting:
            hideMainWindows()
            closeCountdown()
        case .recording, .paused:
            closeCountdown()
            showControlBar()
            if devices.hasCameraInput && devices.cameraEnabled { showCameraBubble() }
        case .finishing:
            closeCountdown()
        case .idle:
            closeCountdown()
            controlPanel?.close(); controlPanel = nil
            cameraPanel?.close(); cameraPanel = nil
            restoreMainWindows()
        }
    }

    private func hideMainWindows() {
        guard hiddenWindows.isEmpty else { return }
        hiddenWindows = NSApp.windows.filter { $0.isVisible && !($0 is NSPanel) && $0.className != "NSStatusBarWindow" && $0.level == .normal }
        hiddenWindows.forEach { $0.orderOut(nil) }
    }

    private func restoreMainWindows() {
        hiddenWindows.forEach { $0.makeKeyAndOrderFront(nil) }
        hiddenWindows = []
    }

    private func makePanel<V: View>(_ view: V, size: CGSize, movable: Bool) -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isMovableByWindowBackground = movable
        panel.hidesOnDeactivate = false
        let host = NSHostingView(rootView: view)
        host.frame = CGRect(origin: .zero, size: size)
        panel.contentView = host
        return panel
    }

    private func showCountdown(_ n: Int) {
        if countdownPanel == nil {
            let panel = makePanel(CountdownView(engine: engine), size: CGSize(width: 220, height: 220), movable: false)
            if let screen = NSScreen.main {
                panel.setFrameOrigin(CGPoint(x: screen.frame.midX - 110, y: screen.frame.midY - 110))
            }
            panel.orderFrontRegardless()
            countdownPanel = panel
        }
    }

    private func closeCountdown() {
        countdownPanel?.close()
        countdownPanel = nil
    }

    private func showControlBar() {
        guard controlPanel == nil else { return }
        let size = CGSize(width: 340, height: 56)
        let panel = makePanel(ControlBarView(engine: engine), size: size, movable: true)
        if let screen = NSScreen.main {
            panel.setFrameOrigin(CGPoint(x: screen.visibleFrame.midX - size.width / 2, y: screen.visibleFrame.minY + 24))
        }
        panel.orderFrontRegardless()
        controlPanel = panel
    }

    private func showCameraBubble() {
        guard cameraPanel == nil else { return }
        let size = CGSize(width: 180, height: 180)
        let panel = makePanel(CameraBubbleView(session: devices.session), size: size, movable: true)
        panel.hasShadow = false
        if let screen = NSScreen.main {
            panel.setFrameOrigin(CGPoint(x: screen.visibleFrame.minX + 32, y: screen.visibleFrame.minY + 32))
        }
        panel.orderFrontRegardless()
        cameraPanel = panel
    }
}

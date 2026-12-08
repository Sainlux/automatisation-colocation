import AppKit
import SwiftUI

/// A small floating pill at the bottom of the screen that shows recording / processing state.
/// It is a non-activating panel so it never steals focus from the app you are dictating into.
@MainActor
final class HUDController {
    private let panel: NSPanel
    private let flashText = FlashText()
    private var hideTask: Task<Void, Never>?

    init(state: AppState) {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 260, height: 52),
                        styleMask: [.nonactivatingPanel, .borderless],
                        backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: HUDView(flash: flashText).environmentObject(state))
    }

    func show() {
        hideTask?.cancel()
        flashText.text = nil
        position()
        panel.orderFrontRegardless()
    }

    func hide() {
        hideTask?.cancel()
        panel.orderOut(nil)
    }

    func flash(_ message: String, seconds: Double = 2.0) {
        flashText.text = message
        position()
        panel.orderFrontRegardless()
        hideTask?.cancel()
        hideTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.flashText.text = nil
            self.panel.orderOut(nil)
        }
    }

    private func position() {
        guard let screen = NSScreen.main else { return }
        let f = screen.visibleFrame
        let size = panel.frame.size
        panel.setFrameOrigin(NSPoint(x: f.midX - size.width / 2, y: f.minY + 40))
    }
}

final class FlashText: ObservableObject {
    @Published var text: String?
}

struct HUDView: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var flash: FlashText

    var body: some View {
        HStack(spacing: 10) {
            if let message = flash.text {
                Image(systemName: "info.circle")
                Text(message).lineLimit(1)
            } else {
                switch state.phase {
                case .recording:
                    Circle().fill(.red).frame(width: 10, height: 10)
                    LevelBars(level: state.level)
                    Text("Listening…")
                case .transcribing:
                    ProgressView().controlSize(.small)
                    Text("Transcribing…")
                case .cleaning:
                    ProgressView().controlSize(.small)
                    Text("Cleaning up…")
                default:
                    EmptyView()
                }
            }
        }
        .font(.system(size: 13, weight: .medium))
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .frame(width: 260, height: 44)
        .background(Capsule().fill(Color.black.opacity(0.82)))
        .frame(width: 260, height: 52)
    }
}

struct LevelBars: View {
    var level: Float
    private let weights: [Float] = [0.5, 0.8, 1.0, 0.8, 0.5]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(weights.indices, id: \.self) { i in
                Capsule()
                    .fill(.white)
                    .frame(width: 3, height: CGFloat(4 + 18 * min(1, level * weights[i])))
            }
        }
        .frame(height: 22)
        .animation(.easeOut(duration: 0.08), value: level)
    }
}

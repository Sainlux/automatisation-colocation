import AppKit
import SwiftUI

/// A short message shown in the pill once a dictation is over (or could not start).
struct HUDNotice: Equatable {
    enum Kind { case info, copied, warning }
    var text: String
    var kind: Kind

    var symbol: String {
        switch kind {
        case .info: "info.circle"
        case .copied: "doc.on.clipboard"
        case .warning: "exclamationmark.triangle.fill"
        }
    }
}

/// A small floating pill at the bottom of the screen that shows recording / processing state.
/// It is a non-activating panel so it never steals focus from the app you are dictating into.
/// It appears and disappears instantly on purpose: it answers a key press made many times a day.
@MainActor
final class HUDController {
    private let panel: NSPanel
    private let model = HUDModel()
    private weak var state: AppState?
    private var hideTask: Task<Void, Never>?

    init(state: AppState) {
        self.state = state
        panel = NSPanel(contentRect: NSRect(origin: .zero, size: HUDView.panelSize),
                        styleMask: [.nonactivatingPanel, .borderless],
                        backing: .buffered, defer: true)
        panel.isFloatingPanel = true
        panel.level = .statusBar
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false // drawn in SwiftUI: the pill changes width
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: HUDView(model: model).environmentObject(state))
    }

    func show() {
        hideTask?.cancel()
        model.notice = nil
        present()
    }

    func hide() {
        hideTask?.cancel()
        panel.orderOut(nil)
    }

    func flash(_ text: String, _ kind: HUDNotice.Kind = .warning) {
        model.notice = HUDNotice(text: text, kind: kind)
        present()
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            // Warnings are longer to read than confirmations.
            try? await Task.sleep(for: .seconds(kind == .warning ? 3.5 : 2))
            guard !Task.isCancelled, let self else { return }
            switch self.state?.phase {
            case .transcribing, .cleaning: self.model.notice = nil // back to the work in progress
            default: self.panel.orderOut(nil)
            }
        }
        NSAccessibility.post(element: panel, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    private func present() {
        if let frame = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: frame.midX - panel.frame.width / 2, y: frame.minY + 20))
        }
        panel.orderFrontRegardless()
    }
}

@MainActor
final class HUDModel: ObservableObject {
    @Published var notice: HUDNotice?
}

struct HUDView: View {
    static let panelSize = NSSize(width: 480, height: 88)

    @EnvironmentObject var state: AppState
    @ObservedObject var model: HUDModel

    var body: some View {
        content
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .lineLimit(1)
            .padding(.horizontal, 18)
            .frame(height: 44)
            .background(Capsule().fill(Color(white: 0.09).opacity(0.94)))
            .overlay(Capsule().strokeBorder(.white.opacity(0.16)))
            .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
            .frame(width: Self.panelSize.width, height: Self.panelSize.height)
    }

    @ViewBuilder private var content: some View {
        if let notice = model.notice {
            HStack(spacing: 9) {
                Image(systemName: notice.symbol)
                    .foregroundStyle(notice.kind == .warning ? Color.yellow : .white)
                Text(notice.text)
            }
        } else {
            switch state.phase {
            case .recording:
                HStack(spacing: 12) {
                    Circle().fill(.red).frame(width: 9, height: 9)
                    Waveform(levels: state.levels)
                    Text(state.recordingStartedAt, style: .timer)
                        .monospacedDigit()
                        .frame(minWidth: 34, alignment: .trailing)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Murmur vous écoute")
            case .transcribing:
                working("Transcription…")
            case .cleaning:
                working("Nettoyage…")
            default:
                EmptyView()
            }
        }
    }

    private func working(_ label: String) -> some View {
        HStack(spacing: 10) {
            ProgressView().controlSize(.small).environment(\.colorScheme, .dark)
            Text(label)
        }
    }
}

/// The last couple of seconds of microphone level, newest on the right.
/// A flat line tells you at a glance that the microphone hears nothing.
struct Waveform: View {
    var levels: [Float]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(levels.indices, id: \.self) { i in
                Capsule()
                    .fill(.white)
                    .frame(width: 3, height: 3 + 21 * CGFloat(min(1, levels[i])))
            }
        }
        .frame(height: 24)
    }
}

import SwiftUI
import AVFoundation

struct CountdownView: View {
    @ObservedObject var engine: RecordingEngine

    var body: some View {
        ZStack {
            Circle().fill(.black.opacity(0.65))
            if case .countdown(let n) = engine.phase {
                Text("\(n)")
                    .font(.system(size: 110, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .contentTransition(.numericText())
                    .animation(.snappy, value: n)
            }
        }
        .frame(width: 200, height: 200)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onTapGesture { engine.cancelCountdown() }
        .help("Click to cancel")
    }
}

struct ControlBarView: View {
    @ObservedObject var engine: RecordingEngine

    var body: some View {
        HStack(spacing: 14) {
            Button { engine.stop() } label: {
                RoundedRectangle(cornerRadius: 4).fill(.red).frame(width: 16, height: 16)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(.white.opacity(0.12)))
            }
            .buttonStyle(.plain)
            .help("Stop and open in editor")

            HStack(spacing: 6) {
                Circle()
                    .fill(engine.phase == .paused ? Color.orange : Color.red)
                    .frame(width: 8, height: 8)
                    .opacity(engine.phase == .paused ? 1 : (Int(engine.elapsed * 2) % 2 == 0 ? 1 : 0.35))
                Text(formatTime(engine.elapsed))
                    .font(.system(size: 15, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
            }
            .frame(width: 80, alignment: .leading)

            Divider().frame(height: 24).overlay(.white.opacity(0.2))

            barButton(engine.phase == .paused ? "play.fill" : "pause.fill",
                      help: engine.phase == .paused ? "Resume" : "Pause") { engine.togglePause() }
            barButton("arrow.counterclockwise", help: "Restart") { engine.restart() }
            barButton("trash", help: "Discard") { engine.discard() }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Capsule().fill(Color(white: 0.1).opacity(0.92)))
        .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
    }

    private func barButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

struct CameraBubbleView: View {
    let session: AVCaptureSession
    var body: some View {
        CameraPreview(session: session, mirrored: true)
            .clipShape(Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 3))
            .padding(4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Live camera preview backed by AVCaptureVideoPreviewLayer.
struct CameraPreview: NSViewRepresentable {
    let session: AVCaptureSession
    var mirrored: Bool = true

    func makeNSView(context: Context) -> PreviewNSView {
        let view = PreviewNSView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }

    func updateNSView(_ view: PreviewNSView, context: Context) {
        if let connection = view.previewLayer.connection, connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = mirrored
        }
    }

    final class PreviewNSView: NSView {
        let previewLayer = AVCaptureVideoPreviewLayer()
        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            layer = CALayer()
            layer?.addSublayer(previewLayer)
            layer?.backgroundColor = NSColor.black.cgColor
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            previewLayer.frame = bounds
            CATransaction.commit()
        }
    }
}

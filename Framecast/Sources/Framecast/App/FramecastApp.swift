import SwiftUI
import AppKit

@main
struct FramecastApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    var body: some Scene {
        Window("Framecast", id: "home") {
            HomeView()
                .environmentObject(model)
                .environmentObject(model.store)
                .environmentObject(model.devices)
                .environmentObject(model.engine)
                .frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1080, height: 700)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Recording") { model.requestRecord() }
                    .keyboardShortcut("r", modifiers: [.command])
            }
        }

        WindowGroup("Editor", id: "editor", for: URL.self) { $url in
            if let url {
                EditorWindow(bundle: ProjectBundle(url: url))
                    .environmentObject(model.store)
                    .frame(minWidth: 1100, minHeight: 700)
            }
        }
        .defaultSize(width: 1440, height: 900)

        MenuBarExtra {
            MenuBarContent()
                .environmentObject(model)
                .environmentObject(model.engine)
        } label: {
            MenuBarLabel(engine: model.engine)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

struct MenuBarLabel: View {
    @ObservedObject var engine: RecordingEngine
    var body: some View {
        switch engine.phase {
        case .recording: Image(systemName: "record.circle.fill")
        case .paused: Image(systemName: "pause.circle.fill")
        default: Image(systemName: "record.circle")
        }
    }
}

struct MenuBarContent: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var engine: RecordingEngine
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        switch engine.phase {
        case .recording, .paused:
            Text("Recording — \(formatTime(engine.elapsed))")
            Button(engine.phase == .paused ? "Resume" : "Pause") { engine.togglePause() }
            Button("Stop Recording") { engine.stop() }
            Button("Restart") { engine.restart() }
            Button("Discard") { engine.discard() }
        case .countdown:
            Button("Cancel Countdown") { engine.cancelCountdown() }
        case .starting:
            Text("Starting…")
        case .finishing:
            Text("Saving…")
        case .idle:
            Button("New Recording…") {
                openWindow(id: "home")
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        Divider()
        Button("Show Framecast") {
            openWindow(id: "home")
            NSApp.activate(ignoringOtherApps: true)
        }
        Button("Quit Framecast") { NSApp.terminate(nil) }
            .keyboardShortcut("q")
    }
}

func formatTime(_ seconds: Double, fraction: Bool = false) -> String {
    let s = max(0, seconds)
    let m = Int(s) / 60
    let sec = Int(s) % 60
    if fraction {
        let tenths = Int((s - floor(s)) * 10)
        return String(format: "%d:%02d.%d", m, sec, tenths)
    }
    return String(format: "%d:%02d", m, sec)
}

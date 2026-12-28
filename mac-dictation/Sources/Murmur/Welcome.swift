import AppKit
import SwiftUI

/// First-launch window: one line per thing Murmur needs, then a place to try it.
@MainActor
final class WelcomeController {
    private weak var state: AppState?
    private var window: NSWindow?

    init(state: AppState) { self.state = state }

    var isInFront: Bool { window?.isKeyWindow == true }

    func show() {
        guard let state else { return }
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(
                rootView: WelcomeView().environmentObject(state).environment(\.locale, Locale(identifier: "fr_FR"))))
            w.styleMask = [.titled, .closable, .fullSizeContentView]
            w.title = "Bienvenue dans Murmur"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            w.isReleasedWhenClosed = false
            // Sized first: centring an empty window leaves it hanging off the screen.
            if let view = w.contentView { w.setContentSize(view.fittingSize) }
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }
}

struct WelcomeView: View {
    @EnvironmentObject var state: AppState
    @AppStorage(Pref.hotkey) private var hotkey = HotkeyPreset.optionSpace.rawValue
    @AppStorage(Pref.recordMode) private var mode = RecordMode.hold.rawValue
    @AppStorage(Pref.cleanupProvider) private var provider = CleanupProvider.off.rawValue

    @State private var askedToPaste = false

    private var canDictate: Bool { state.micAccess == .granted && state.modelReady }
    private var allSet: Bool { canDictate && state.canPaste }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Parlez, Murmur écrit.")
                    .font(.system(size: 28, weight: .bold))
                    .tracking(-0.4)
                Text("Dans toutes vos apps, là où se trouve le curseur. Votre voix est transcrite sur ce Mac.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 18) {
                SetupRow(symbol: "mic.fill", title: "Micro",
                         detail: "Pour vous entendre, seulement pendant la dictée.",
                         done: state.micAccess == .granted,
                         action: state.micAccess == .denied ? "Ouvrir les réglages" : "Autoriser",
                         perform: state.requestMicrophone)
                SetupRow(symbol: "text.cursor", title: "Accessibilité",
                         detail: askedToPaste
                             ? "Activez Murmur dans la liste. S'il y est déjà, retirez-le avec « − », puis rajoutez-le."
                             : "Pour coller le texte à votre place. Activez Murmur dans la liste.",
                         done: state.canPaste, action: "Autoriser") {
                    askedToPaste = true
                    state.requestPasting()
                }
                modelRow
                if Cleaner.appleAvailability == nil {
                    Toggle(isOn: cleanupOn) {
                        RowLabel(symbol: "wand.and.stars", title: "Nettoyer le texte",
                                 detail: "Enlève les « euh » et les répétitions, avec Apple Intelligence.")
                    }
                    .toggleStyle(.switch)
                }
            }

            trial

            HStack {
                Spacer()
                if allSet {
                    Button("Terminer") { state.finishWelcome() }
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Plus tard") { state.finishWelcome() }
                }
            }
            .controlSize(.large)
        }
        .padding(EdgeInsets(top: 44, leading: 32, bottom: 26, trailing: 32))
        .frame(width: 520)
        .task {
            // macOS does not notify apps when these permissions change.
            while !Task.isCancelled {
                state.refreshPermissions()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var cleanupOn: Binding<Bool> {
        Binding(get: { provider != CleanupProvider.off.rawValue },
                set: { provider = ($0 ? CleanupProvider.apple : .off).rawValue })
    }

    @ViewBuilder private var modelRow: some View {
        if case .error = state.phase, !state.modelReady {
            SetupRow(symbol: "waveform", title: "Modèle vocal", detail: state.modelStatus,
                     done: false, action: "Réessayer") { state.loadModel() }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    RowLabel(symbol: "waveform", title: "Modèle vocal", detail: state.modelStatus)
                    Spacer()
                    if state.modelReady { DoneMark() }
                }
                if !state.modelReady {
                    ProgressView(value: state.downloadProgress).padding(.leading, 38)
                }
            }
        }
    }

    private var trial: some View {
        let key = HotkeyPreset(rawValue: hotkey)?.label ?? ""
        let hint = !canDictate ? "Vous pourrez essayer ici dès que le micro et le modèle seront prêts."
            : state.hotkeyTaken ? "Le raccourci \(key) est déjà pris par une autre app. Choisissez-en un autre dans Réglages › Général."
            : mode == RecordMode.hold.rawValue ? "Maintenez \(key), dites une phrase, puis relâchez."
            : "Appuyez sur \(key), dites une phrase, puis appuyez à nouveau."
        return Text(state.trialText.isEmpty ? hint : state.trialText)
            .foregroundStyle(state.trialText.isEmpty ? .secondary : .primary)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
            .lineLimit(6)
            .padding(14)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct SetupRow: View {
    let symbol: String
    let title: String
    let detail: String
    let done: Bool
    let action: String
    let perform: () -> Void

    var body: some View {
        HStack {
            RowLabel(symbol: symbol, title: title, detail: detail)
            Spacer()
            if done { DoneMark() } else { Button(action, action: perform) }
        }
    }
}

private struct RowLabel: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16))
                .foregroundStyle(.tint)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct DoneMark: View {
    var body: some View {
        Image(systemName: "checkmark.circle.fill")
            .font(.system(size: 18))
            .foregroundStyle(Color(red: 0.12, green: 0.54, blue: 0.23))
            .accessibilityLabel("Prêt")
    }
}

import Foundation
import Carbon.HIToolbox

/// UserDefaults keys shared by the settings UI (@AppStorage) and the engine.
enum Pref {
    static let whisperModel = "whisperModel"
    static let language = "language"
    static let hotkey = "hotkey"
    static let recordMode = "recordMode"
    static let cleanupProvider = "cleanupProvider"
    static let cleanupStyle = "cleanupStyle"
    static let customPrompt = "customPrompt"
    static let vocabulary = "vocabulary"
    static let serverURL = "serverURL"
    static let serverModel = "serverModel"
    static let autoPaste = "autoPaste"
    static let restoreClipboard = "restoreClipboard"
    static let playSounds = "playSounds"
    static let welcomed = "welcomed"

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            whisperModel: WhisperModel.turbo.rawValue,
            language: "auto",
            hotkey: HotkeyPreset.optionSpace.rawValue,
            recordMode: RecordMode.hold.rawValue,
            // On from the start when the Mac can do it by itself.
            cleanupProvider: (Cleaner.appleAvailability == nil ? CleanupProvider.apple : .off).rawValue,
            cleanupStyle: CleanupStyle.clean.rawValue,
            customPrompt: CleanupStyle.clean.prompt,
            vocabulary: "",
            serverURL: "http://localhost:11434/v1",
            serverModel: "llama3.2",
            autoPaste: true,
            restoreClipboard: true,
            playSounds: true,
        ])
    }

    static var d: UserDefaults { .standard }

    static var currentHotkey: HotkeyPreset {
        HotkeyPreset(rawValue: d.string(forKey: hotkey) ?? "") ?? .optionSpace
    }
}

enum WhisperModel: String, CaseIterable, Identifiable {
    case base = "openai_whisper-base"
    case small = "openai_whisper-small"
    case turbo = "openai_whisper-large-v3-v20240930_turbo"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .base: "Rapide (150 Mo environ)"
        case .small: "Équilibrée (500 Mo environ)"
        case .turbo: "La meilleure (1,6 Go environ)"
        }
    }
}

let languages: [(code: String, name: String)] = [
    ("auto", "Détection automatique"), ("fr", "Français"), ("en", "Anglais"), ("es", "Espagnol"),
    ("de", "Allemand"), ("it", "Italien"), ("pt", "Portugais"), ("nl", "Néerlandais"),
    ("ar", "Arabe"), ("ja", "Japonais"), ("zh", "Chinois"),
]

enum RecordMode: String, CaseIterable, Identifiable {
    case hold, toggle
    var id: String { rawValue }
    var label: String { self == .hold ? "Maintenir pour parler" : "Appuyer pour démarrer et arrêter" }
}

enum HotkeyPreset: String, CaseIterable, Identifiable {
    case optionSpace, controlOptionSpace, commandShiftSpace, controlSpace, f5

    var id: String { rawValue }
    var label: String {
        switch self {
        case .optionSpace: "⌥ Espace"
        case .controlOptionSpace: "⌃⌥ Espace"
        case .commandShiftSpace: "⇧⌘ Espace"
        case .controlSpace: "⌃ Espace"
        case .f5: "F5"
        }
    }
    var keyCode: UInt32 { self == .f5 ? UInt32(kVK_F5) : UInt32(kVK_Space) }
    var modifiers: UInt32 {
        switch self {
        case .optionSpace: UInt32(optionKey)
        case .controlOptionSpace: UInt32(controlKey | optionKey)
        case .commandShiftSpace: UInt32(cmdKey | shiftKey)
        case .controlSpace: UInt32(controlKey)
        case .f5: 0
        }
    }
}

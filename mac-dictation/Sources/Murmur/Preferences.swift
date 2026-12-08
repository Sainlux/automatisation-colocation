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

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            whisperModel: WhisperModel.turbo.rawValue,
            language: "auto",
            hotkey: HotkeyPreset.optionSpace.rawValue,
            recordMode: RecordMode.hold.rawValue,
            cleanupProvider: CleanupProvider.off.rawValue,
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
}

enum WhisperModel: String, CaseIterable, Identifiable {
    case base = "openai_whisper-base"
    case small = "openai_whisper-small"
    case turbo = "openai_whisper-large-v3-v20240930_turbo"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .base: "Base — fastest (~150 MB)"
        case .small: "Small — balanced (~500 MB)"
        case .turbo: "Large v3 Turbo — best quality (~1.6 GB)"
        }
    }
}

let languages: [(code: String, name: String)] = [
    ("auto", "Auto-detect"), ("en", "English"), ("fr", "French"), ("es", "Spanish"),
    ("de", "German"), ("it", "Italian"), ("pt", "Portuguese"), ("nl", "Dutch"),
    ("ar", "Arabic"), ("ja", "Japanese"), ("zh", "Chinese"),
]

enum RecordMode: String, CaseIterable, Identifiable {
    case hold, toggle
    var id: String { rawValue }
    var label: String { self == .hold ? "Hold to talk" : "Press to start / press to stop" }
}

enum HotkeyPreset: String, CaseIterable, Identifiable {
    case optionSpace, controlOptionSpace, commandShiftSpace, controlSpace, f5

    var id: String { rawValue }
    var label: String {
        switch self {
        case .optionSpace: "⌥ Space"
        case .controlOptionSpace: "⌃⌥ Space"
        case .commandShiftSpace: "⇧⌘ Space"
        case .controlSpace: "⌃ Space"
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

import Carbon.HIToolbox
import Foundation

/// Global hotkey via Carbon (works without Accessibility permission and reports key-up,
/// which is what makes "hold to talk" possible).
final class HotkeyManager {
    static let shared = HotkeyManager()

    var onPress: (() -> Void)?
    var onRelease: (() -> Void)?

    private var hotKeyRef: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?

    /// Returns false when another app already owns the shortcut.
    func register(_ preset: HotkeyPreset) -> Bool {
        unregister()
        installHandlerIfNeeded()
        let id = EventHotKeyID(signature: OSType(0x4D52_4D52), id: 1) // "MRMR"
        let status = RegisterEventHotKey(preset.keyCode, preset.modifiers, id,
                                         GetApplicationEventTarget(), 0, &hotKeyRef)
        if status != noErr {
            NSLog("Murmur: could not register hotkey \(preset.label) (status \(status)) — it may be used by another app.")
        }
        return status == noErr
    }

    func unregister() {
        if let ref = hotKeyRef {
            UnregisterEventHotKey(ref)
            hotKeyRef = nil
        }
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var types = [
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased)),
        ]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            guard let event else { return noErr }
            let kind = GetEventKind(event)
            DispatchQueue.main.async {
                if kind == UInt32(kEventHotKeyPressed) {
                    HotkeyManager.shared.onPress?()
                } else if kind == UInt32(kEventHotKeyReleased) {
                    HotkeyManager.shared.onRelease?()
                }
            }
            return noErr
        }, types.count, &types, nil, &handlerRef)
    }
}

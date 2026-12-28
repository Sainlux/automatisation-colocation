import AppKit
import ApplicationServices

/// Puts text into the frontmost app by placing it on the clipboard and sending ⌘V.
enum TextInserter {
    static var hasAccessibility: Bool { AXIsProcessTrusted() }

    static func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    static func copy(_ text: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
    }

    /// Returns true if the text was pasted, false if it was only copied to the clipboard.
    @discardableResult
    static func insert(_ text: String, autoPaste: Bool, restoreClipboard: Bool) -> Bool {
        let pb = NSPasteboard.general
        guard autoPaste, hasAccessibility else {
            copy(text)
            return false
        }

        // Everything on the clipboard (images, files, styled text), not only its plain text.
        let previous: [NSPasteboardItem] = !restoreClipboard ? [] : (pb.pasteboardItems ?? []).map { old in
            let item = NSPasteboardItem()
            for type in old.types {
                if let data = old.data(forType: type) { item.setData(data, forType: type) }
            }
            return item
        }
        copy(text)
        let ours = pb.changeCount

        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey: CGKeyCode = 9 // kVK_ANSI_V
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)

        if !previous.isEmpty {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                // Only restore if nothing else touched the clipboard meanwhile.
                guard pb.changeCount == ours else { return }
                pb.clearContents()
                pb.writeObjects(previous)
            }
        }
        return true
    }
}

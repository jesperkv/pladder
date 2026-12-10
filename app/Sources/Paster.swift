import AppKit
import ApplicationServices

/// Types text where your cursor is, as Unicode keystrokes: the clipboard is never touched.
/// Needs Accessibility access (System Settings → Privacy & Security → Accessibility).
enum Paster {
    static var trusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that sends you to Privacy & Security → Accessibility.
    static func askForAccess() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    /// Returns false without Accessibility access (nothing is typed, nothing is copied).
    /// Line breaks are typed as Shift+Return: a new line in chat apps instead of "send".
    @discardableResult
    static func insert(_ text: String) -> Bool {
        guard trusted, !text.isEmpty else { return false }
        let lines = text.components(separatedBy: "\n")
        for (i, line) in lines.enumerated() {
            if i > 0 { key(36, flags: .maskShift) }
            typeLine(line)
        }
        return true
    }

    /// One Backspace: deletes the current selection.
    static func deleteBackward() { key(51, flags: []) }

    private static func key(_ code: CGKeyCode, flags: CGEventFlags) {
        let src = CGEventSource(stateID: .privateState)
        for down in [true, false] {
            guard let e = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: down) else { continue }
            e.flags = flags
            e.post(tap: .cghidEventTap)
        }
        usleep(4_000)
    }

    private static func typeLine(_ text: String) {
        guard !text.isEmpty else { return }
        let src = CGEventSource(stateID: .privateState)  // our own state: a held key elsewhere can't leak in
        let units = Array(text.utf16)
        var i = 0
        // Apps drop characters from very long single events; 16 UTF-16 units per event is safe.
        while i < units.count {
            var end = min(i + 16, units.count)
            // Never split a surrogate pair (emoji etc.) across two events.
            if end < units.count, UTF16.isLeadSurrogate(units[end - 1]) { end -= 1 }
            var chunk = Array(units[i..<end])
            for down in [true, false] {
                guard let e = CGEvent(keyboardEventSource: src, virtualKey: 0, keyDown: down) else { continue }
                e.flags = []  // no ⌥/⌘ from the push-to-talk key
                e.keyboardSetUnicodeString(stringLength: chunk.count, unicodeString: &chunk)
                e.post(tap: .cghidEventTap)
            }
            i = end
            usleep(2_000)  // let slower apps (Electron, terminals) keep up
        }
    }
}

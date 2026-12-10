import AppKit

/// Push-to-talk on a single modifier key (right ⌥ or Fn).
/// - hold: talk while held, release to type it out
/// - double-tap: hands-free; tap once more to finish
/// - pressing any other key while holding cancels (so ⌥2 for "@" still works)
/// - holding ⇧ as well (before or during) means "write it in English"
/// Global key monitoring needs Accessibility access, the same permission pasting needs.
final class Hotkey {
    var onPress: (() -> Void)?
    var onRelease: ((_ heldFor: TimeInterval) -> Void)?
    var onChord: (() -> Void)?
    var onShift: (() -> Void)?
    var onEscape: (() -> Void)?

    private var monitors: [Any] = []
    private var down = false
    private var downAt = Date()

    private var keyCode: UInt16 { Store.shared.hotkey == .fn ? 63 : 61 }  // kVK_Function / kVK_RightOption
    private var flag: NSEvent.ModifierFlags { Store.shared.hotkey == .fn ? .function : .option }

    func install() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        let flags: (NSEvent) -> Void = { [weak self] e in self?.flagsChanged(e) }
        let keys: (NSEvent) -> Void = { [weak self] e in self?.keyDown(e) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged, handler: flags) { monitors.append(m) }
        if let m = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: keys) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged, handler: { flags($0); return $0 }) { monitors.append(m) }
        if let m = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { keys($0); return $0 }) { monitors.append(m) }
    }

    private func flagsChanged(_ e: NSEvent) {
        let others: NSEvent.ModifierFlags = [.command, .control, .shift, .option, .function]
        if e.keyCode == keyCode {
            let isDown = e.modifierFlags.contains(flag)
            if isDown && !down {
                // Ignore if another modifier is already held (a shortcut, not dictation).
                let rest = e.modifierFlags.intersection(others).subtracting(flag)
                guard rest.isSubset(of: .shift) else { return }
                down = true
                downAt = Date()
                onPress?()
                if rest.contains(.shift) { onShift?() }
            } else if !isDown && down {
                down = false
                onRelease?(Date().timeIntervalSince(downAt))
            }
        } else if down {
            let rest = e.modifierFlags.intersection(others).subtracting(flag)
            if rest == .shift { onShift?() }  // ⇧ while talking: English
            else if !rest.isEmpty && !rest.isSubset(of: .shift) {
                down = false
                onChord?()  // e.g. ⌘ pressed while holding: it's a shortcut
            }
        }
    }

    private func keyDown(_ e: NSEvent) {
        if e.keyCode == 53 { onEscape?(); return }  // Esc
        if down {
            down = false
            onChord?()  // ⌥ + a letter = special character, not dictation
        }
    }
}

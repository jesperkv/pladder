import AppKit
import ApplicationServices

/// The text field you're typing in, read through Accessibility. Everything stays on this Mac:
/// the text before the cursor goes to the local engine as context, nowhere else.
/// Offsets are UTF-16 (NSString), which is what Accessibility uses.
struct FocusField {
    let element: AXUIElement
    let pid: pid_t
    let value: String
    let caret: Int
    let selectionLength: Int

    var length: Int { (value as NSString).length }
    var before: String { (value as NSString).substring(to: max(0, min(caret, length))) }

    func substring(_ location: Int, _ len: Int) -> String? {
        guard location >= 0, len >= 0, location + len <= length else { return nil }
        return (value as NSString).substring(with: NSRange(location: location, length: len))
    }

    /// The focused text field of the frontmost app, or nil (no field, a password field,
    /// or an app that doesn't expose its text).
    static func current() -> FocusField? {
        let sys = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(sys, 0.25)  // a hung app must not hang dictation
        if let f = read(focusedIn: sys) { return f }
        // Electron/Chromium apps only build their accessibility tree when asked to.
        if let app = NSWorkspace.shared.frontmostApplication {
            let el = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetAttributeValue(el, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        return read(focusedIn: sys)
    }

    /// The same field, read again (after typing into it, or later to see your edits).
    func reread() -> FocusField? { FocusField.read(element: element) }

    private static func read(focusedIn sys: AXUIElement) -> FocusField? {
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(sys, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let f = focused, CFGetTypeID(f) == AXUIElementGetTypeID() else { return nil }
        return read(element: f as! AXUIElement)
    }

    private static func read(element: AXUIElement) -> FocusField? {
        AXUIElementSetMessagingTimeout(element, 0.25)
        if string(element, kAXRoleAttribute) == "AXSecureTextField" || string(element, kAXSubroleAttribute) == "AXSecureTextField" {
            return nil  // never read password fields
        }
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &v) == .success,
              let value = v as? String, (value as NSString).length < 400_000 else { return nil }
        var r: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &r) == .success,
              let rv = r, CFGetTypeID(rv) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(rv as! AXValue, .cfRange, &range) else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(element, &pid)
        return FocusField(element: element, pid: pid, value: value, caret: range.location, selectionLength: range.length)
    }

    private static func string(_ el: AXUIElement, _ attr: String) -> String? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, attr as CFString, &v) == .success else { return nil }
        return v as? String
    }

    /// Selects a range in the field. Returns false if the app refuses.
    func select(_ location: Int, _ len: Int) -> Bool {
        var range = CFRange(location: location, length: len)
        guard let v = AXValueCreate(.cfRange, &range) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, v) == .success
    }

    func isSameField(as other: FocusField) -> Bool { pid == other.pid && CFEqual(element, other.element) }
}

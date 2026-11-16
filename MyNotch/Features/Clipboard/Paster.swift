import AppKit
import ApplicationServices

/// Pastes into another app the way Raycast does: bring that app forward, then press ⌘V for the user.
enum Paster {
    /// False without the Accessibility permission (the clip is still on the clipboard; the user pastes).
    static func paste(into app: NSRunningApplication?) -> Bool {
        guard AXIsProcessTrusted() else {
            let key = "AXTrustedCheckOptionPrompt" as CFString
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            return false
        }
        app?.activate()
        // Give the app a moment to take keyboard focus before the keystroke arrives.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            let source = CGEventSource(stateID: .combinedSessionState)
            for isDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 9, keyDown: isDown) // kVK_ANSI_V
                event?.flags = .maskCommand
                event?.post(tap: .cgAnnotatedSessionEventTap)
            }
        }
        return true
    }
}

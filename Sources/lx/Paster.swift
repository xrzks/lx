import AppKit
import ApplicationServices

/// Sends ⌘V to the frontmost app. lx's panel never activates, so after it closes the app
/// that was in front still has focus. Posting keys needs Accessibility permission.
enum Paster {
  /// Asks for Accessibility the first time; until it is granted, the clip only lands on
  /// the clipboard.
  static func paste() {
    let options =
      [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
    guard AXIsProcessTrustedWithOptions(options) else {
      log.info("paste: no Accessibility permission, left the clip on the clipboard")
      return
    }
    // Give the panel a moment to go so the keys reach the app's own window.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
      let source = CGEventSource(stateID: .combinedSessionState)
      let v: CGKeyCode = 0x09
      for down in [true, false] {
        let event = CGEvent(keyboardEventSource: source, virtualKey: v, keyDown: down)
        event?.flags = .maskCommand
        event?.post(tap: .cghidEventTap)
      }
    }
  }
}

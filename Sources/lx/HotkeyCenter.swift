import Carbon
import LxCore

/// Global hotkeys through Carbon's RegisterEventHotKey, which needs no permissions.
final class HotkeyCenter {
  private var refs: [EventHotKeyRef] = []
  private var actions: [UInt32: () -> Void] = [:]
  private var handler: EventHandlerRef?

  init() {
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, event, userData in
        guard let event, let userData else { return OSStatus(eventNotHandledErr) }
        var id = EventHotKeyID()
        GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
          MemoryLayout<EventHotKeyID>.size, nil, &id)
        let center = Unmanaged<HotkeyCenter>.fromOpaque(userData).takeUnretainedValue()
        center.actions[id.id]?()
        return noErr
      }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
  }

  /// Registers `hotkey`; returns false when the system refuses it (already taken).
  func register(_ hotkey: Hotkey, action: @escaping () -> Void) -> Bool {
    let id = UInt32(actions.count + 1)
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(
      hotkey.keyCode, hotkey.modifiers, EventHotKeyID(signature: OSType(0x6C78_6B79), id: id),
      GetApplicationEventTarget(), 0, &ref)
    guard status == noErr, let ref else { return false }
    refs.append(ref)
    actions[id] = action
    return true
  }

  func unregisterAll() {
    for ref in refs { UnregisterEventHotKey(ref) }
    refs.removeAll()
    actions.removeAll()
  }
}

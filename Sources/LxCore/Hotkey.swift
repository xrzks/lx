import Foundation

/// A global shortcut as Carbon wants it: a virtual key code plus modifier flags.
public struct Hotkey: Hashable, Sendable {
  // Carbon modifier flags (cmdKey, shiftKey, optionKey, controlKey).
  public static let command: UInt32 = 1 << 8
  public static let shift: UInt32 = 1 << 9
  public static let option: UInt32 = 1 << 11
  public static let control: UInt32 = 1 << 12

  public let keyCode: UInt32
  public let modifiers: UInt32

  public init(keyCode: UInt32, modifiers: UInt32) {
    self.keyCode = keyCode
    self.modifiers = modifiers
  }

  /// Parses strings like `cmd+space` or `shift+cmd+v`. Needs at least one modifier.
  public static func parse(_ text: String) throws -> Hotkey {
    let parts = text.lowercased().split(separator: "+").map {
      $0.trimmingCharacters(in: .whitespaces)
    }
    guard let keyName = parts.last, let code = keyCodes[keyName] else {
      throw HotkeyError.invalid(text)
    }
    var mods: UInt32 = 0
    for name in parts.dropLast() {
      switch name {
      case "cmd", "command": mods |= command
      case "shift": mods |= shift
      case "opt", "option", "alt": mods |= option
      case "ctrl", "control": mods |= control
      default: throw HotkeyError.invalid(text)
      }
    }
    guard mods != 0 else { throw HotkeyError.invalid(text) }
    return Hotkey(keyCode: code, modifiers: mods)
  }

  /// The canonical config text, modifiers in macOS order: `ctrl+opt+shift+cmd+k`.
  public var text: String {
    (Self.modifierNames.filter { modifiers & $0.flag != 0 }.map(\.name)
      + [Self.name(of: keyCode) ?? "?"]).joined(separator: "+")
  }

  /// How macOS menus show it, like `⇧⌘V` or `⌥Space`.
  public var symbols: String {
    let mods = Self.modifierNames.filter { modifiers & $0.flag != 0 }.map(\.symbol).joined()
    let key = Self.name(of: keyCode) ?? "?"
    let shown = ["space": "Space", "return": "↩", "tab": "⇥", "escape": "⎋", "delete": "⌫"][key]
    return mods + (shown ?? key.uppercased())
  }

  /// The canonical name of a key code, e.g. "space" for 0x31; nil for keys lx cannot bind.
  public static func name(of keyCode: UInt32) -> String? {
    if let name = ["space", "return", "tab", "escape", "delete"].first(where: {
      keyCodes[$0] == keyCode
    }) {
      return name
    }
    return keyCodes.filter { $0.value == keyCode }.map(\.key).min()
  }

  private static let modifierNames: [(flag: UInt32, name: String, symbol: String)] = [
    (control, "ctrl", "⌃"), (option, "opt", "⌥"), (shift, "shift", "⇧"), (command, "cmd", "⌘"),
  ]

  // ANSI key codes (kVK_*), keyed by name.
  static let keyCodes: [String: UInt32] = {
    var map: [String: UInt32] = [
      "space": 0x31, "return": 0x24, "enter": 0x24, "tab": 0x30, "escape": 0x35, "esc": 0x35,
      "delete": 0x33, "backspace": 0x33, "`": 0x32, "-": 0x1B, "=": 0x18, "[": 0x21, "]": 0x1E,
      "\\": 0x2A, ";": 0x29, "'": 0x27, ",": 0x2B, ".": 0x2F, "/": 0x2C,
    ]
    let letters: [(Character, UInt32)] = [
      ("a", 0x00), ("s", 0x01), ("d", 0x02), ("f", 0x03), ("h", 0x04), ("g", 0x05), ("z", 0x06),
      ("x", 0x07), ("c", 0x08), ("v", 0x09), ("b", 0x0B), ("q", 0x0C), ("w", 0x0D), ("e", 0x0E),
      ("r", 0x0F), ("y", 0x10), ("t", 0x11), ("o", 0x1F), ("u", 0x20), ("i", 0x22), ("p", 0x23),
      ("l", 0x25), ("j", 0x26), ("k", 0x28), ("n", 0x2D), ("m", 0x2E),
      ("1", 0x12), ("2", 0x13), ("3", 0x14), ("4", 0x15), ("6", 0x16), ("5", 0x17), ("9", 0x19),
      ("7", 0x1A), ("8", 0x1C), ("0", 0x1D),
    ]
    for (ch, code) in letters { map[String(ch)] = code }
    let fkeys: [UInt32] = [0x7A, 0x78, 0x63, 0x76, 0x60, 0x61, 0x62, 0x64, 0x65, 0x6D, 0x67, 0x6F]
    for (i, code) in fkeys.enumerated() { map["f\(i + 1)"] = code }
    return map
  }()
}

public enum HotkeyError: Error, Equatable, CustomStringConvertible {
  case invalid(String)

  public var description: String {
    switch self {
    case .invalid(let text): "invalid hotkey \"\(text)\""
    }
  }
}

/// A `[hotkeys]` entry: `keys` runs `target`, an app or command name as typed in the
/// launcher, optionally followed by an argument, like `define` or `gh swift`.
public struct HotkeyBinding: Equatable, Sendable {
  public var keys: String
  public var target: String

  public init(keys: String, target: String) {
    self.keys = keys
    self.target = target
  }
}

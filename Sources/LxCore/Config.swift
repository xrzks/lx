import Foundation

/// User settings read from `config.toml`.
public struct Config: Equatable, Sendable {
  public var launcherHotkey = "cmd+space"
  public var clipboardHotkey = "shift+cmd+v"
  public var historySize = 200
  public var launchAtLogin = true
  public var icons = true
  /// Where "search the web" goes, with `{query}`; empty turns the row off.
  public var searchURL = "https://duckduckgo.com/?q={query}"
  /// The `[quicklinks]` table, in file order.
  public var quicklinks: [Quicklink] = []
  /// The `[hotkeys]` table, in file order.
  public var hotkeys: [HotkeyBinding] = []

  public init() {}

  /// The config file: `$XDG_CONFIG_HOME/lx/config.toml`, else `~/.config/lx/config.toml`.
  public static func defaultURL(environment: [String: String] = ProcessInfo.processInfo.environment)
    -> URL
  {
    let base =
      environment["XDG_CONFIG_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
      ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config")
    return base.appendingPathComponent("lx/config.toml")
  }

  /// Loads the file at `url`. A missing file yields the defaults.
  public static func load(from url: URL) throws -> Config {
    guard let text = try? String(contentsOf: url, encoding: .utf8) else { return Config() }
    return try parse(text)
  }

  /// Parses the TOML subset lx uses: `key = "string" | integer | bool`, `#` comments, a
  /// `[quicklinks]` table of `keyword = "url"` and a `[hotkeys]` table of `"keys" = "target"`.
  public static func parse(_ text: String) throws -> Config {
    var config = Config()
    var table: String?
    var seenTables: Set<String> = []
    var bound: [Hotkey: String] = [:]
    for (index, raw) in text.components(separatedBy: .newlines).enumerated() {
      let line = stripComment(raw).trimmingCharacters(in: .whitespaces)
      if line.isEmpty { continue }
      let lineNo = index + 1
      if line.hasPrefix("[") {
        let name = line.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
        guard line.hasSuffix("]"), ["quicklinks", "hotkeys"].contains(name) else {
          throw ConfigError.syntax(line: lineNo, "unknown table \(line)")
        }
        guard seenTables.insert(name).inserted else {
          throw ConfigError.syntax(line: lineNo, "duplicate table \(line)")
        }
        table = name
        continue
      }
      guard let eq = line.firstIndex(of: "=") else {
        throw ConfigError.syntax(line: lineNo, "expected key = value")
      }
      let key = line[..<eq].trimmingCharacters(in: .whitespaces)
      let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
      if table == "hotkeys" {
        let keys = unquote(key)
        let hotkey: Hotkey
        do { hotkey = try Hotkey.parse(keys) } catch {
          throw ConfigError.syntax(line: lineNo, String(describing: error))
        }
        if let other = bound[hotkey] {
          throw ConfigError.syntax(line: lineNo, "\(keys) is already bound as \(other)")
        }
        bound[hotkey] = keys
        let target = try string(value, keys, lineNo).trimmingCharacters(in: .whitespaces)
        guard !target.isEmpty else {
          throw ConfigError.syntax(line: lineNo, "hotkey \(keys) needs an app or command")
        }
        config.hotkeys.append(HotkeyBinding(keys: keys, target: target))
        continue
      }
      if table == "quicklinks" {
        let keyword = unquote(key)
        guard !keyword.isEmpty, !keyword.contains(" ") else {
          throw ConfigError.syntax(line: lineNo, "quicklink keyword must be one word")
        }
        guard !config.quicklinks.contains(where: { $0.keyword == keyword }) else {
          throw ConfigError.syntax(line: lineNo, "duplicate quicklink \(keyword)")
        }
        let link = Quicklink(keyword: keyword, url: try string(value, keyword, lineNo))
        guard link.url(for: "") != nil else {
          throw ConfigError.syntax(line: lineNo, "quicklink \(keyword) is not a url")
        }
        config.quicklinks.append(link)
        continue
      }
      switch key {
      case "launcher_hotkey": config.launcherHotkey = try string(value, key, lineNo)
      case "clipboard_hotkey": config.clipboardHotkey = try string(value, key, lineNo)
      case "history_size":
        guard let n = Int(value), n > 0 else {
          throw ConfigError.syntax(line: lineNo, "history_size must be a positive integer")
        }
        config.historySize = n
      case "launch_at_login": config.launchAtLogin = try bool(value, key, lineNo)
      case "icons": config.icons = try bool(value, key, lineNo)
      case "search_url":
        let url = try string(value, key, lineNo)
        guard url.isEmpty || Quicklink.expand(url, query: "") != nil else {
          throw ConfigError.syntax(line: lineNo, "search_url is not a url")
        }
        config.searchURL = url
      default:
        throw ConfigError.syntax(line: lineNo, "unknown key \(key)")
      }
    }
    return config
  }

  private static func string(_ value: String, _ key: String, _ line: Int) throws -> String {
    guard value.count >= 2, value.hasPrefix("\""), value.hasSuffix("\"") else {
      throw ConfigError.syntax(line: line, "\(key) must be a quoted string")
    }
    return String(value.dropFirst().dropLast())
  }

  /// A bare key, or a quoted one without its quotes.
  private static func unquote(_ key: String) -> String {
    key.count >= 2 && key.hasPrefix("\"") && key.hasSuffix("\"")
      ? String(key.dropFirst().dropLast()) : key
  }

  private static func bool(_ value: String, _ key: String, _ line: Int) throws -> Bool {
    guard let b = Bool(value) else {
      throw ConfigError.syntax(line: line, "\(key) must be true or false")
    }
    return b
  }

  /// Drops a `#` comment that is not inside a quoted string.
  private static func stripComment(_ line: String) -> String {
    var quoted = false
    for (i, ch) in zip(line.indices, line) {
      if ch == "\"" { quoted.toggle() }
      if ch == "#" && !quoted { return String(line[..<i]) }
    }
    return line
  }
}

public enum ConfigError: Error, Equatable, CustomStringConvertible {
  case syntax(line: Int, String)

  public var description: String {
    switch self {
    case .syntax(let line, let message): "config line \(line): \(message)"
    }
  }
}

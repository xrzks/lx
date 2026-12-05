import Foundation

/// An executable in the scripts folder, offered as a launcher command.
public struct Script: Equatable, Sendable {
  public enum Mode: Equatable, Sendable {
    /// ↵ runs it once with the typed text as $1.
    case run
    /// It re-runs as you type, and each line of output is a row.
    case list
  }

  public let path: String
  public let name: String
  public let mode: Mode

  public init(path: String, name: String, mode: Mode = .run) {
    self.path = path
    self.name = name
    self.mode = mode
  }

  /// The file name, which stays the same when the display name changes.
  public var file: String { (path as NSString).lastPathComponent }
}

/// Finds scripts in `<config dir>/scripts` and reads their `# lx.name:` and `# lx.mode:` headers.
public enum ScriptIndex {
  /// The scripts folder beside `config`.
  public static func directory(config: URL = Config.defaultURL()) -> URL {
    config.deletingLastPathComponent().appendingPathComponent("scripts")
  }

  /// Every executable file directly in `dir`, sorted by name. Hidden files are skipped.
  public static func scan(_ dir: URL = directory()) -> [Script] {
    let fm = FileManager.default
    guard let children = try? fm.contentsOfDirectory(atPath: dir.path) else { return [] }
    return children.sorted().compactMap { file -> Script? in
      guard !file.hasPrefix(".") else { return nil }
      let path = dir.appendingPathComponent(file).path
      var isDir: ObjCBool = false
      guard fm.fileExists(atPath: path, isDirectory: &isDir), !isDir.boolValue,
        fm.isExecutableFile(atPath: path)
      else { return nil }
      let header = parseHeader(head(path))
      let base = (file as NSString).deletingPathExtension
      return Script(path: path, name: header.name ?? base, mode: header.mode)
    }
  }

  /// Reads `lx.name` and `lx.mode` from comments (`#`, `//` or `--`) in the first 10 lines.
  public static func parseHeader(_ text: String) -> (name: String?, mode: Script.Mode) {
    var name: String?
    var mode = Script.Mode.run
    for raw in text.split(separator: "\n", omittingEmptySubsequences: false).prefix(10) {
      var line = Substring(raw.trimmingCharacters(in: .whitespaces))
      guard let leader = ["#", "//", "--"].first(where: { line.hasPrefix($0) }) else { continue }
      line = line.dropFirst(leader.count).drop { $0 == " " || $0 == "\t" }
      guard line.hasPrefix("lx."), let colon = line.firstIndex(of: ":") else { continue }
      let key = line[line.index(line.startIndex, offsetBy: 3)..<colon]
      let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
      switch key {
      case "name" where !value.isEmpty: name = value
      case "mode": mode = value.lowercased() == "list" ? .list : .run
      default: break
      }
    }
    return (name, mode)
  }

  /// The first 4 KB of the file, enough for the header without reading a large binary.
  private static func head(_ path: String) -> String {
    guard let handle = FileHandle(forReadingAtPath: path) else { return "" }
    defer { try? handle.close() }
    let data = (try? handle.read(upToCount: 4096)) ?? Data()
    return String(decoding: data, as: UTF8.self)
  }
}

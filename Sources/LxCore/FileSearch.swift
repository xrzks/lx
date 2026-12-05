import Foundation

/// The pure half of `find`: the Spotlight query and the order of its results.
public enum FileSearch {
  /// A Spotlight query for files and folders whose name contains every word of `text`,
  /// ignoring case and diacritics; nil when `text` is blank.
  public static func predicate(_ text: String) -> String? {
    let words = text.split(whereSeparator: \.isWhitespace)
    guard !words.isEmpty else { return nil }
    return words.map { word in
      let escaped = word.map { ch in "\\\"*".contains(ch) ? "\\\(ch)" : String(ch) }.joined()
      return "kMDItemFSName == \"*\(escaped)*\"cd"
    }.joined(separator: " && ")
  }

  /// Drops duplicates and `/System/Volumes` mirrors, then orders paths under `home` first, then names equal to or starting
  /// with `query`, then shorter paths; keeps the first `limit`.
  public static func rank(_ paths: [String], query: String, home: String, limit: Int = 50)
    -> [String]
  {
    let q = query.trimmingCharacters(in: .whitespaces).lowercased()
    var seen = Set<String>()
    let unique = paths.filter { !$0.hasPrefix("/System/Volumes/") && seen.insert($0).inserted }
    func key(_ path: String) -> (Int, Int, Int) {
      let name = (path as NSString).lastPathComponent.lowercased()
      let inHome = path.hasPrefix(home.hasSuffix("/") ? home : home + "/")
      let match = name == q ? 0 : name.hasPrefix(q) ? 1 : 2
      return (inHome ? 0 : 1, match, path.count)
    }
    let sorted = unique.map { ($0, key($0)) }.sorted {
      $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 < $1.0
    }
    return sorted.prefix(limit).map(\.0)
  }

  /// The parent folder of `path`, with the home folder as `~`.
  public static func folder(_ path: String, home: String) -> String {
    let parent = (path as NSString).deletingLastPathComponent
    if parent == home { return "~" }
    let prefix = home.hasSuffix("/") ? home : home + "/"
    return parent.hasPrefix(prefix) ? "~/" + parent.dropFirst(prefix.count) : parent
  }
}

import Foundation

public struct AppItem: Equatable, Sendable {
  public let name: String
  public let path: String

  public init(name: String, path: String) {
    self.name = name
    self.path = path
  }
}

/// Finds `.app` bundles in the standard application folders.
public enum AppIndex {
  public static let defaultDirs = [
    "/Applications", "/System/Applications",
    FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path,
  ]

  /// Scans `dirs` and their subfolders (not inside bundles) up to `depth` levels.
  public static func scan(_ dirs: [String] = defaultDirs, depth: Int = 3) -> [AppItem] {
    var seen = Set<String>()
    var apps: [AppItem] = []
    func walk(_ dir: URL, _ level: Int) {
      let fm = FileManager.default
      guard
        let children = try? fm.contentsOfDirectory(
          at: dir, includingPropertiesForKeys: [.isDirectoryKey])
      else { return }
      // Not .skipsHiddenFiles: /Applications/Safari.app is a symlink flagged hidden.
      for url in children where !url.lastPathComponent.hasPrefix(".") {
        if url.pathExtension == "app" {
          let path = url.resolvingSymlinksInPath().path
          if seen.insert(path).inserted {
            let name = fm.displayName(atPath: url.path)
            apps.append(
              AppItem(name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name, path: path))
          }
        } else if level < depth,
          (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        {
          walk(url, level + 1)
        }
      }
    }
    for dir in dirs { walk(URL(fileURLWithPath: dir), 1) }
    return apps
  }
}

/// Launch counts weighted by recency, stored in SQLite.
public final class Frecency {
  private let db: Database

  public init(db: Database) throws {
    self.db = db
    try db.exec(
      "CREATE TABLE IF NOT EXISTS launches (key TEXT PRIMARY KEY, count INTEGER NOT NULL, ts REAL NOT NULL)"
    )
  }

  public func record(_ key: String, at date: Date = Date()) throws {
    try db.run(
      """
      INSERT INTO launches (key, count, ts) VALUES (?, 1, ?)
      ON CONFLICT(key) DO UPDATE SET count = count + 1, ts = excluded.ts
      """, [.text(key), .double(date.timeIntervalSince1970)])
  }

  /// Scores for every launched key, as of `now`.
  public func scores(now: Date = Date()) throws -> [String: Double] {
    var out: [String: Double] = [:]
    try db.run("SELECT key, count, ts FROM launches") { row in
      guard let key = row.text(0) else { return }
      let age = now.timeIntervalSince1970 - row.double(2)
      out[key] = Self.score(count: Int(row.int(1)), age: age)
    }
    return out
  }

  /// Count times a weight that falls off by hour, day and week, as zoxide does.
  public static func score(count: Int, age: TimeInterval) -> Double {
    let weight: Double =
      switch age {
      case ..<3600: 4
      case ..<86400: 2
      case ..<604_800: 0.5
      default: 0.25
      }
    return Double(count) * weight
  }
}

/// Orders items for a query: fuzzy match first, nudged by frecency.
public enum Ranker {
  public static func rank<T>(
    _ items: [T], query: String, name: (T) -> String, frecency: (T) -> Double
  ) -> [T] {
    let scored = items.compactMap { item -> (T, Double, String)? in
      let n = name(item)
      guard let s = Fuzzy.score(query, n) else { return nil }
      let bonus = 10 * log2(1 + frecency(item))
      return (item, Double(s) + bonus, n)
    }
    return scored.sorted {
      $0.1 != $1.1 ? $0.1 > $1.1 : $0.2.localizedStandardCompare($1.2) == .orderedAscending
    }.map(\.0)
  }
}

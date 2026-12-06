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

  /// Single bundles outside those folders, like Finder among CoreServices' helper apps.
  public static let defaultBundles = ["/System/Library/CoreServices/Finder.app"]

  /// Scans `dirs` and their subfolders (not inside bundles) up to `depth` levels, plus
  /// each of `bundles` that exists.
  public static func scan(
    _ dirs: [String] = defaultDirs, bundles: [String] = defaultBundles, depth: Int = 3
  ) -> [AppItem] {
    let fm = FileManager.default
    var seen = Set<String>()
    var apps: [AppItem] = []
    func add(_ url: URL) {
      let path = url.resolvingSymlinksInPath().path
      guard seen.insert(path).inserted else { return }
      let name = fm.displayName(atPath: url.path)
      apps.append(
        AppItem(name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name, path: path))
    }
    func walk(_ dir: URL, _ level: Int) {
      guard
        let children = try? fm.contentsOfDirectory(
          at: dir, includingPropertiesForKeys: [.isDirectoryKey])
      else { return }
      // Not .skipsHiddenFiles: /Applications/Safari.app is a symlink flagged hidden.
      for url in children where !url.lastPathComponent.hasPrefix(".") {
        if url.pathExtension == "app" {
          add(url)
        } else if level < depth,
          (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        {
          walk(url, level + 1)
        }
      }
    }
    for dir in dirs { walk(URL(fileURLWithPath: dir), 1) }
    for bundle in bundles where fm.fileExists(atPath: bundle) { add(URL(fileURLWithPath: bundle)) }
    return apps
  }
}

/// Launch counts weighted by recency, stored in SQLite. Counts age as zoxide's do: once
/// they add up to more than `maxAge`, all are scaled down and those below 1 are dropped.
public final class Frecency {
  private let db: Database
  private let maxAge: Double

  public init(db: Database, maxAge: Double = 1000) throws {
    self.db = db
    self.maxAge = maxAge
    try db.exec(
      "CREATE TABLE IF NOT EXISTS launches (key TEXT PRIMARY KEY, count REAL NOT NULL, ts REAL NOT NULL)"
    )
  }

  public func record(_ key: String, at date: Date = Date()) throws {
    try db.run(
      """
      INSERT INTO launches (key, count, ts) VALUES (?, 1, ?)
      ON CONFLICT(key) DO UPDATE SET count = count + 1, ts = excluded.ts
      """, [.text(key), .double(date.timeIntervalSince1970)])
    try age()
  }

  /// Scales all counts so they total 90% of `maxAge` once they exceed it, then drops
  /// those below 1, so old favourites fade instead of staying on top forever.
  private func age() throws {
    var total = 0.0
    try db.run("SELECT COALESCE(SUM(count), 0) FROM launches") { total = $0.double(0) }
    guard total > maxAge else { return }
    try db.run("UPDATE launches SET count = count * ?", [.double(0.9 * maxAge / total)])
    try db.exec("DELETE FROM launches WHERE count < 1")
  }

  /// Forgets every key `keep` rejects, e.g. apps that were uninstalled.
  public func prune(keep: (String) -> Bool) throws {
    var keys: [String] = []
    try db.run("SELECT key FROM launches") { row in row.text(0).map { keys.append($0) } }
    for key in keys where !keep(key) {
      try db.run("DELETE FROM launches WHERE key = ?", [.text(key)])
    }
  }

  /// Scores for every launched key, as of `now`.
  public func scores(now: Date = Date()) throws -> [String: Double] {
    var out: [String: Double] = [:]
    try db.run("SELECT key, count, ts FROM launches") { row in
      guard let key = row.text(0) else { return }
      let age = now.timeIntervalSince1970 - row.double(2)
      out[key] = Self.score(count: row.double(1), age: age)
    }
    return out
  }

  /// Count times a weight that falls off by hour, day and week, as zoxide does.
  public static func score(count: Double, age: TimeInterval) -> Double {
    let weight: Double =
      switch age {
      case ..<3600: 4
      case ..<86400: 2
      case ..<604_800: 0.5
      default: 0.25
      }
    return count * weight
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

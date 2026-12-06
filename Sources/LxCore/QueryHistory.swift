import Foundation

/// Launcher queries the user acted on, newest first, stored in SQLite. Another `table`
/// keeps another history the same way, like the emoji picked.
public final class QueryHistory {
  private let db: Database
  private let limit: Int
  private let table: String

  public init(db: Database, table: String = "queries", limit: Int = 100) throws {
    self.db = db
    self.limit = limit
    self.table = table
    try db.exec("CREATE TABLE IF NOT EXISTS \(table) (query TEXT PRIMARY KEY, ts REAL NOT NULL)")
  }

  /// Adds `query`, or moves it to the top when it is already there. Blank queries are skipped.
  public func record(_ query: String, at date: Date = Date()) throws {
    let query = query.trimmingCharacters(in: .whitespaces)
    guard !query.isEmpty else { return }
    try db.run(
      "INSERT INTO \(table) (query, ts) VALUES (?, ?) ON CONFLICT(query) DO UPDATE SET ts = excluded.ts",
      [.text(query), .double(date.timeIntervalSince1970)])
    try db.run(
      "DELETE FROM \(table) WHERE query NOT IN (SELECT query FROM \(table) ORDER BY ts DESC LIMIT ?)",
      [.int(Int64(limit))])
  }

  public func recent() throws -> [String] {
    var out: [String] = []
    try db.run("SELECT query FROM \(table) ORDER BY ts DESC") { row in
      if let query = row.text(0) { out.append(query) }
    }
    return out
  }

  /// The entries that are calculations, each with a leading `=`, deduped, order kept.
  public static func calculations(_ entries: [String]) -> [String] {
    var seen = Set<String>()
    return entries.compactMap { entry in
      guard Calculator.evaluate(entry) != nil else { return nil }
      let forced = entry.hasPrefix("=") ? entry : "=" + entry
      return seen.insert(forced).inserted ? forced : nil
    }
  }
}

/// Walks a history with ↑ and ↓, as a shell does.
public struct HistoryCursor {
  /// Newest first.
  public let entries: [String]
  /// What ↓ past the newest entry returns to.
  public let home: String
  private var index: Int?

  public init(_ entries: [String] = [], home: String = "") {
    self.entries = entries
    self.home = home
  }

  /// True between the first ↑ and the next edit.
  public var isBrowsing: Bool { index != nil }

  /// ↑: the next older entry, or nil when there is none.
  public mutating func older() -> String? {
    let next = (index ?? -1) + 1
    guard entries.indices.contains(next) else { return nil }
    index = next
    return entries[next]
  }

  /// ↓: the next newer entry, `home` past the newest, nil when not browsing.
  public mutating func newer() -> String? {
    guard let index else { return nil }
    if index == 0 {
      self.index = nil
      return home
    }
    self.index = index - 1
    return entries[index - 1]
  }

  /// Stops browsing, e.g. after the query was edited.
  public mutating func reset() { index = nil }
}

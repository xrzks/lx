import Foundation
import SQLite3

/// A minimal SQLite wrapper. Not thread-safe: use it from one thread.
public final class Database {
  private var handle: OpaquePointer?

  public init(path: String) throws {
    if sqlite3_open(path, &handle) != SQLITE_OK {
      let message = handle.map { String(cString: sqlite3_errmsg($0)) } ?? "open failed"
      sqlite3_close(handle)
      throw DatabaseError.sqlite(message)
    }
    try exec("PRAGMA journal_mode = WAL")
  }

  deinit { sqlite3_close(handle) }

  public func exec(_ sql: String) throws {
    if sqlite3_exec(handle, sql, nil, nil, nil) != SQLITE_OK { throw error() }
  }

  /// Runs a statement with bound values, then calls `row` for every result row.
  public func run(_ sql: String, _ values: [Value] = [], row: ((Row) -> Void)? = nil) throws {
    var stmt: OpaquePointer?
    guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { throw error() }
    defer { sqlite3_finalize(stmt) }
    for (i, value) in values.enumerated() {
      let idx = Int32(i + 1)
      switch value {
      case .null: sqlite3_bind_null(stmt, idx)
      case .int(let v): sqlite3_bind_int64(stmt, idx, v)
      case .double(let v): sqlite3_bind_double(stmt, idx, v)
      case .text(let v): sqlite3_bind_text(stmt, idx, v, -1, transient)
      case .blob(let v):
        _ = v.withUnsafeBytes {
          sqlite3_bind_blob(stmt, idx, $0.baseAddress, Int32(v.count), transient)
        }
      }
    }
    while true {
      switch sqlite3_step(stmt) {
      case SQLITE_ROW: row?(Row(stmt: stmt))
      case SQLITE_DONE: return
      default: throw error()
      }
    }
  }

  public var lastInsertID: Int64 { sqlite3_last_insert_rowid(handle) }

  private func error() -> DatabaseError {
    .sqlite(String(cString: sqlite3_errmsg(handle)))
  }

  public enum Value {
    case null
    case int(Int64)
    case double(Double)
    case text(String)
    case blob(Data)

    public static func optional(_ s: String?) -> Value { s.map { .text($0) } ?? .null }
    public static func optional(_ d: Data?) -> Value { d.map { .blob($0) } ?? .null }
  }

  public struct Row {
    let stmt: OpaquePointer?

    public func int(_ col: Int32) -> Int64 { sqlite3_column_int64(stmt, col) }
    public func double(_ col: Int32) -> Double { sqlite3_column_double(stmt, col) }

    public func text(_ col: Int32) -> String? {
      sqlite3_column_text(stmt, col).map { String(cString: $0) }
    }

    public func blob(_ col: Int32) -> Data? {
      guard let ptr = sqlite3_column_blob(stmt, col) else { return nil }
      return Data(bytes: ptr, count: Int(sqlite3_column_bytes(stmt, col)))
    }
  }
}

public enum DatabaseError: Error, CustomStringConvertible {
  case sqlite(String)

  public var description: String {
    switch self {
    case .sqlite(let message): "sqlite: \(message)"
    }
  }
}

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

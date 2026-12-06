import AppKit
import CoreServices
import LxCore

/// `find [name]`: files and folders whose name contains the query, from Spotlight, home folder
/// first. ↵ opens one, ⌘R shows it in Finder, ⌘L copies its path.
final class FindCommand: ModeCommand {
  let id = "find"
  let name = "find"
  let prompt = "find ›"
  let placeholder = "file or folder name"
  let fallback = true
  private(set) lazy var icon: NSImage? = Icon.symbol("doc.text.magnifyingglass")
  private let home = FileManager.default.homeDirectoryForCurrentUser.path
  private var paths: [String] = []
  private var icons: [String: NSImage] = [:]

  func output(for query: String) async -> Output {
    guard let predicate = FileSearch.predicate(query) else {
      paths = []
      return .none
    }
    // Home first, so its matches are not crowded out by the rest of the disk.
    async let inHome = Self.search(predicate, scope: kMDQueryScopeHome)
    async let everywhere = Self.search(predicate, scope: kMDQueryScopeComputer)
    let found = FileSearch.rank(await inHome + everywhere, query: query, home: home)
    guard !Task.isCancelled else { return .none }
    paths = found
    if found.isEmpty { return .text("no match") }
    let rows = found.map { path in
      PanelRow(
        title: (path as NSString).lastPathComponent,
        hint: FileSearch.folder(path, home: home), icon: icon(path), id: path)
    }
    icons = icons.filter { found.contains($0.key) }
    return .rows(rows)
  }

  func submit(_ query: String, row: Int) -> Action {
    url(row).map(Action.open) ?? .stay
  }

  func actions(_ query: String, row: Int) -> [CommandAction] {
    guard let url = url(row) else { return [] }
    return [
      CommandAction(title: "open", key: .enter) { .open(url) },
      CommandAction(title: "show in finder", key: .command("r")) { .reveal(url) },
      CommandAction(title: "copy path", key: .command("l")) { .copy(url.path) },
    ]
  }

  private func url(_ row: Int) -> URL? {
    paths.indices.contains(row) ? URL(fileURLWithPath: paths[row]) : nil
  }

  private func icon(_ path: String) -> NSImage {
    if let cached = icons[path] { return cached }
    let image = Icon.app(path)
    icons[path] = image
    return image
  }

  /// Paths of up to `limit` items matching `predicate` in `scope`, queried off the main thread.
  private nonisolated static func search(_ predicate: String, scope: CFString, limit: Int = 200)
    async -> [String]
  {
    let scope = scope as String
    return await withCheckedContinuation { continuation in
      DispatchQueue.global(qos: .userInitiated).async {
        continuation.resume(returning: spotlight(predicate, scope: scope, limit: limit))
      }
    }
  }

  private nonisolated static func spotlight(_ predicate: String, scope: String, limit: Int)
    -> [String]
  {
    guard let query = MDQueryCreate(kCFAllocatorDefault, predicate as CFString, nil, nil) else {
      return []
    }
    MDQuerySetSearchScope(query, [scope] as CFArray, 0)
    MDQuerySetMaxCount(query, limit)
    guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else { return [] }
    return (0..<MDQueryGetResultCount(query)).compactMap { i in
      guard let raw = MDQueryGetResultAtIndex(query, i) else { return nil }
      let item = Unmanaged<MDItem>.fromOpaque(raw).takeUnretainedValue()
      return MDItemCopyAttribute(item, kMDItemPath) as? String
    }
  }
}

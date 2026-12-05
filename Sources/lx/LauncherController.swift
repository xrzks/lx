import AppKit
import CoreServices
import LxCore

/// The ⌘Space panel: open apps, or switch into `define` to look up a word.
final class LauncherController {
  private enum Item {
    case app(AppItem)
    case define(String)
    case quit

    var name: String {
      switch self {
      case .app(let app): app.name
      case .define(let word): word.isEmpty ? "define" : "define \(word)"
      case .quit: "quit lx"
      }
    }

    var key: String {
      switch self {
      case .app(let app): app.path
      case .define: "cmd:define"
      case .quit: "cmd:quit"
      }
    }
  }

  private enum Mode { case search, define }

  private let panel = Panel(size: NSSize(width: 680, height: 380))
  private let frecency: Frecency
  private var apps: [AppItem] = []
  private var scores: [String: Double] = [:]
  private var items: [Item] = []
  private var mode = Mode.search
  private var lookup: DispatchWorkItem?

  private var iconCache: [String: NSImage] = [:]

  /// A problem to show above the results, e.g. a broken config.
  var notice: String?

  var icons: Bool {
    get { panel.showIcons }
    set { panel.showIcons = newValue }
  }

  init(frecency: Frecency) {
    self.frecency = frecency
    panel.onQuery = { [weak self] in self?.queryChanged($0) }
    panel.onSubmit = { [weak self] in self?.submit($0) }
    panel.onTab = { [weak self] in self?.tab($0) ?? false }
    panel.onCancel = { [weak self] in self?.cancel() }
    apps = AppIndex.scan()
  }

  func toggle() {
    if panel.isVisible {
      panel.dismiss()
      return
    }
    scores = (try? frecency.scores()) ?? [:]
    enterSearch()
    panel.present()
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let fresh = AppIndex.scan()
      DispatchQueue.main.async {
        guard let self, fresh != self.apps else { return }
        self.apps = fresh
        if self.mode == .search { self.queryChanged(self.panel.query) }
      }
    }
  }

  // MARK: - Search mode

  private func enterSearch() {
    mode = .search
    panel.setPrompt("", placeholder: "search apps")
    panel.setLayout(.list)
    panel.query = ""
    queryChanged("")
  }

  private func queryChanged(_ query: String) {
    if mode == .define {
      scheduleLookup(query)
      return
    }
    let lower = query.lowercased()
    if lower.hasPrefix("define ") {
      items = [.define(String(query.dropFirst(7)).trimmingCharacters(in: .whitespaces))]
    } else {
      let all = apps.map(Item.app) + [.define(""), .quit]
      items = Ranker.rank(all, query: query, name: \.name) { [scores] in scores[$0.key] ?? 0 }
    }
    var rows = items.map { item -> PanelRow in
      switch item {
      case .app(let app): PanelRow(title: item.name, hint: "app", icon: icon(app.path))
      case .define:
        PanelRow(
          title: item.name, hint: "command", icon: icon("/System/Applications/Dictionary.app"))
      case .quit: PanelRow(title: item.name, hint: "command")
      }
    }
    if let notice { rows.insert(PanelRow(title: "! \(notice)", dim: true), at: 0) }
    panel.setRows(rows, select: notice == nil ? 0 : 1)
  }

  private func icon(_ path: String) -> NSImage? {
    guard icons else { return nil }
    if let cached = iconCache[path] { return cached }
    let image = NSWorkspace.shared.icon(forFile: path)
    image.size = NSSize(width: 32, height: 32)
    iconCache[path] = image
    return image
  }

  private func item(at row: Int) -> Item? {
    let index = row - (notice == nil ? 0 : 1)
    return items.indices.contains(index) ? items[index] : nil
  }

  private func submit(_ row: Int) {
    if mode == .define { return }
    guard let item = item(at: row) else { return }
    try? frecency.record(item.key)
    switch item {
    case .app(let app):
      NSWorkspace.shared.openApplication(
        at: URL(fileURLWithPath: app.path), configuration: NSWorkspace.OpenConfiguration())
      panel.dismiss()
    case .define(let word):
      enterDefine(word)
    case .quit:
      NSApp.terminate(nil)
    }
  }

  private func tab(_ row: Int) -> Bool {
    guard mode == .search, case .define(let word) = item(at: row) else { return false }
    try? frecency.record(Item.define(word).key)
    enterDefine(word)
    return true
  }

  private func cancel() {
    if mode == .define {
      enterSearch()
    } else {
      panel.dismiss()
    }
  }

  // MARK: - Define mode

  private func enterDefine(_ word: String) {
    mode = .define
    panel.setPrompt("define ›", placeholder: "word")
    panel.setLayout(.detail)
    panel.detailMeta.stringValue = ""
    panel.query = word
    panel.showDetail(text: "")
    scheduleLookup(word)
  }

  private func scheduleLookup(_ word: String) {
    lookup?.cancel()
    let work = DispatchWorkItem { [weak self] in self?.define(word) }
    lookup = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
  }

  private func define(_ word: String) {
    let word = word.trimmingCharacters(in: .whitespaces)
    guard !word.isEmpty else {
      panel.showDetail(text: "")
      return
    }
    let cf = word as NSString as CFString
    let raw = DCSCopyTextDefinition(nil, cf, CFRange(location: 0, length: CFStringGetLength(cf)))?
      .takeRetainedValue()
    panel.showDetail(
      text: raw.map { Definition.format($0 as String) } ?? "no definition for “\(word)”")
  }
}

import AppKit
import LxCore

/// The ⌘Space panel: search apps and commands, or hand the panel to a `ModeCommand`.
/// Commands only return values; this is the one place that renders them and acts.
@MainActor
final class LauncherController {
  @MainActor private enum Item {
    case app(AppItem)
    case command(Command, argument: String)
    case inline(InlineResult)

    var name: String {
      switch self {
      case .app(let app): app.name
      case .command(let command, let argument):
        argument.isEmpty ? command.name : "\(command.name) \(argument)"
      case .inline(let result): result.row.title
      }
    }

    var key: String {
      switch self {
      case .app(let app): app.path
      case .command(let command, _): "cmd:\(command.id)"
      case .inline: ""
      }
    }
  }

  let panel = Panel(size: NSSize(width: 680, height: 380))
  private let frecency: Frecency
  private let queryHistory: QueryHistory
  private var historyCursor = HistoryCursor()
  private let commands: [Command]
  private let inlines: [Inline]
  private var apps: [AppItem] = []
  private var scores: [String: Double] = [:]
  private var items: [Item] = []
  /// The command that owns the panel, or nil while searching.
  private var mode: ModeCommand?
  /// The mode's pending `output`, cancelled by the next edit.
  private var pending: Task<Void, Never>?

  private var iconCache: [String: NSImage] = [:]

  /// A problem to show above the results, e.g. a broken config.
  var notice: String?

  var icons: Bool {
    get { panel.showIcons }
    set { panel.showIcons = newValue }
  }

  init(frecency: Frecency, history: QueryHistory) {
    self.frecency = frecency
    queryHistory = history
    commands = builtInCommands
    inlines = builtInInlines
    panel.onQuery = { [weak self] in
      self?.historyCursor.reset()
      self?.queryChanged($0)
    }
    panel.onHistory = { [weak self] in self?.history($0) ?? false }
    panel.onSubmit = { [weak self] in self?.submit($0) }
    panel.onTab = { [weak self] in self?.tab($0) ?? false }
    panel.onCancel = { [weak self] in self?.cancel() }
    panel.onActions = { [weak self] in self?.actions($0) ?? [] }
    apps = AppIndex.scan()
  }

  func toggle() {
    if panel.isVisible {
      dismiss()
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
        if self.mode == nil { self.queryChanged(self.panel.query) }
      }
    }
  }

  func dismiss() {
    panel.dismiss()
  }

  // MARK: - Modes

  /// Hands the panel to `command`, starting from `query`.
  private func enter(_ command: ModeCommand, query: String) {
    mode = command
    panel.setPrompt(command.prompt, placeholder: command.placeholder)
    panel.query = query
    show(.none)
    request(query, from: command, delay: 0)
  }

  /// Asks `command` for the output of `query` once typing pauses for `delay` seconds.
  private func request(_ query: String, from command: ModeCommand, delay: Double = 0.12) {
    pending?.cancel()
    pending = Task { [weak self] in
      if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
      guard !Task.isCancelled else { return }
      let output = await command.output(for: query)
      guard !Task.isCancelled, let self, self.mode === command else { return }
      self.show(output)
    }
  }

  private func show(_ output: Output) {
    switch output {
    case .none:
      panel.setRows([])
      panel.collapsed = true
    case .text(let text):
      panel.setLayout(.detail)
      panel.detailMeta.stringValue = ""
      panel.showDetail(text: text)
      panel.collapsed = false
    case .rows(let rows):
      panel.setLayout(.list)
      panel.setRows(
        icons ? rows : rows.map { PanelRow(title: $0.title, hint: $0.hint, dim: $0.dim) })
      panel.collapsed = rows.isEmpty
    }
  }

  private func perform(_ action: Action) {
    switch action {
    case .close:
      dismiss()
    case .stay:
      break
    case .copy(let text):
      NSPasteboard.general.clearContents()
      NSPasteboard.general.setString(text, forType: .string)
      dismiss()
    case .open(let url):
      NSWorkspace.shared.open(url)
      dismiss()
    case .enter(let command, let query):
      enter(command, query: query)
    }
  }

  // MARK: - Search

  private func enterSearch() {
    // A query typed in a mode is remembered as `define word`, which offers the mode again.
    if let mode, !panel.query.trimmingCharacters(in: .whitespaces).isEmpty {
      try? queryHistory.record("\(mode.name) \(panel.query)")
    }
    pending?.cancel()
    mode = nil
    panel.setPrompt("", placeholder: "search apps")
    panel.setLayout(.list)
    panel.query = ""
    queryChanged("")
  }

  private func queryChanged(_ query: String) {
    if let mode {
      request(query, from: mode)
      return
    }
    if query.trimmingCharacters(in: .whitespaces).isEmpty {
      items = []
    } else if let (command, argument) = modeWithArgument(query) {
      items = [.command(command, argument: argument)]
    } else {
      let all = apps.map(Item.app) + commands.map { .command($0, argument: "") }
      items = Ranker.rank(all, query: query, name: \.name) { [scores] in scores[$0.key] ?? 0 }
      if let result = inlines.lazy.compactMap({ $0.match(query) }).first {
        items.insert(.inline(result), at: 0)
      }
    }
    var rows = items.map { item -> PanelRow in
      switch item {
      case .app(let app):
        return PanelRow(title: item.name, hint: "app", icon: icon(app.path))
      case .command(let command, _):
        return PanelRow(title: item.name, hint: "command", icon: icons ? command.icon : nil)
      case .inline(var result):
        if !icons { result.row.icon = nil }
        return result.row
      }
    }
    if let notice { rows.insert(PanelRow(title: "! \(notice)", dim: true), at: 0) }
    panel.setRows(rows, select: notice == nil ? 0 : 1)
    panel.collapsed = rows.isEmpty
  }

  /// ↑ on an empty query starts walking past queries, on `=` past calculations only;
  /// ↑ and ↓ keep walking until an edit.
  private func history(_ delta: Int) -> Bool {
    guard mode == nil else { return false }
    if !historyCursor.isBrowsing {
      guard delta < 0 else { return false }
      let recent = (try? queryHistory.recent()) ?? []
      switch panel.query.trimmingCharacters(in: .whitespaces) {
      case "": historyCursor = HistoryCursor(recent)
      case "=": historyCursor = HistoryCursor(QueryHistory.calculations(recent), home: "=")
      default: return false
      }
    }
    if let query = delta < 0 ? historyCursor.older() : historyCursor.newer() {
      panel.query = query
      queryChanged(query)
    }
    return true
  }

  /// `define word` → the define command and "word".
  private func modeWithArgument(_ query: String) -> (ModeCommand, String)? {
    let lower = query.lowercased()
    for case let command as ModeCommand in commands
    where lower.hasPrefix(command.name.lowercased() + " ") {
      let argument = query.dropFirst(command.name.count + 1)
      return (command, argument.trimmingCharacters(in: .whitespaces))
    }
    return nil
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
    if let mode {
      perform(mode.submit(panel.query, row: row))
      return
    }
    guard let item = item(at: row) else { return }
    try? queryHistory.record(panel.query)
    switch item {
    case .app(let app):
      try? frecency.record(item.key)
      perform(.open(URL(fileURLWithPath: app.path)))
    case .command(let command, let argument):
      try? frecency.record(item.key)
      perform(command.run(argument))
    case .inline(let result):
      perform(result.action)
    }
  }

  private func tab(_ row: Int) -> Bool {
    guard mode == nil, let item = item(at: row),
      case .command(let command as ModeCommand, let argument) = item
    else { return false }
    try? frecency.record(item.key)
    try? queryHistory.record(panel.query)
    perform(command.run(argument))
    return true
  }

  /// The ⌘K menu: ↵ first, then what else the item offers.
  private func actions(_ row: Int) -> [PanelAction] {
    guard mode == nil, let item = item(at: row) else { return [] }
    let submit: () -> Void = { [weak self] in self?.submit(row) }
    switch item {
    case .app(let app):
      let url = URL(fileURLWithPath: app.path)
      return [
        PanelAction(title: "open", key: "↵", run: submit),
        PanelAction(title: "show in finder") { [weak self] in
          NSWorkspace.shared.activateFileViewerSelecting([url])
          self?.dismiss()
        },
        PanelAction(title: "copy path") { [weak self] in self?.perform(.copy(app.path)) },
      ]
    case .command:
      return [PanelAction(title: "run", key: "↵", run: submit)]
    case .inline(let result):
      return [
        PanelAction(title: result.row.hint.isEmpty ? "run" : result.row.hint, key: "↵", run: submit)
      ]
    }
  }

  private func cancel() {
    if mode != nil {
      enterSearch()
    } else {
      dismiss()
    }
  }
}

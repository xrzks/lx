import AppKit
import LxCore

/// The ⌘Space panel: search apps and commands, or hand the panel to a `ModeCommand`.
final class LauncherController {
  private enum Item {
    case app(AppItem)
    case command(Command, argument: String)

    var name: String {
      switch self {
      case .app(let app): app.name
      case .command(let command, let argument):
        argument.isEmpty ? command.name : "\(command.name) \(argument)"
      }
    }

    var key: String {
      switch self {
      case .app(let app): app.path
      case .command(let command, _): "cmd:\(command.id)"
      }
    }
  }

  let panel = Panel(size: NSSize(width: 680, height: 380))
  private let frecency: Frecency
  private let commands: [Command]
  private var apps: [AppItem] = []
  private var scores: [String: Double] = [:]
  private var items: [Item] = []
  /// The command that owns the panel, or nil while searching.
  private var mode: ModeCommand?

  private var iconCache: [String: NSImage] = [:]

  /// A problem to show above the results, e.g. a broken config.
  var notice: String?

  var icons: Bool {
    get { panel.showIcons }
    set { panel.showIcons = newValue }
  }

  init(frecency: Frecency, commands: [Command] = builtInCommands) {
    self.frecency = frecency
    self.commands = commands
    panel.onQuery = { [weak self] in self?.queryChanged($0) }
    panel.onSubmit = { [weak self] in self?.submit($0) }
    panel.onTab = { [weak self] in self?.tab($0) ?? false }
    panel.onCancel = { [weak self] in self?.cancel() }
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

  /// Hands the panel to `command`, starting from `query`.
  func enter(_ command: ModeCommand, query: String) {
    mode = command
    panel.setPrompt(command.prompt, placeholder: command.placeholder)
    panel.collapsed = false
    panel.setLayout(command.layout)
    panel.detailMeta.stringValue = ""
    panel.showDetail(text: "")
    panel.query = query
    command.queryChanged(query, panel: panel)
  }

  // MARK: - Search

  private func enterSearch() {
    mode?.leave()
    mode = nil
    panel.setPrompt("", placeholder: "search apps")
    panel.setLayout(.list)
    panel.query = ""
    queryChanged("")
  }

  private func queryChanged(_ query: String) {
    if let mode {
      mode.queryChanged(query, panel: panel)
      return
    }
    if query.trimmingCharacters(in: .whitespaces).isEmpty {
      items = []
    } else if let (command, argument) = modeWithArgument(query) {
      items = [.command(command, argument: argument)]
    } else {
      let all = apps.map(Item.app) + commands.map { .command($0, argument: "") }
      items = Ranker.rank(all, query: query, name: \.name) { [scores] in scores[$0.key] ?? 0 }
    }
    var rows = items.map { item -> PanelRow in
      switch item {
      case .app(let app): PanelRow(title: item.name, hint: "app", icon: icon(app.path))
      case .command(let command, _):
        PanelRow(title: item.name, hint: "command", icon: icons ? command.icon : nil)
      }
    }
    if let notice { rows.insert(PanelRow(title: "! \(notice)", dim: true), at: 0) }
    panel.collapsed = rows.isEmpty
    panel.setRows(rows, select: notice == nil ? 0 : 1)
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
      mode.submit(panel.query, row: row, in: self)
      return
    }
    guard let item = item(at: row) else { return }
    try? frecency.record(item.key)
    switch item {
    case .app(let app):
      NSWorkspace.shared.openApplication(
        at: URL(fileURLWithPath: app.path), configuration: NSWorkspace.OpenConfiguration())
      dismiss()
    case .command(let command, let argument):
      command.run(argument, in: self)
    }
  }

  private func tab(_ row: Int) -> Bool {
    guard mode == nil, let item = item(at: row),
      case .command(let command as ModeCommand, let argument) = item
    else { return false }
    try? frecency.record(item.key)
    enter(command, query: argument)
    return true
  }

  private func cancel() {
    if mode != nil {
      enterSearch()
    } else {
      dismiss()
    }
  }
}

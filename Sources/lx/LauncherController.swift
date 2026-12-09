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
  private let toast = Toast()
  private let frecency: Frecency
  private let queryHistory: QueryHistory
  private var historyCursor = HistoryCursor()
  private let commands: [Command]
  private var scripts: [Script] = []
  private var scriptCommands: [Command] = []
  private var allCommands: [Command] { everyCommand.filter(\.available) }
  /// Hidden ones too, whose launch counts are kept for when they come back.
  private var everyCommand: [Command] {
    commands + scriptCommands + quicklinks + (webCommand.map { [$0] } ?? [])
  }
  private let inlines: [Inline]
  private var apps: [AppItem] = []
  private var scores: [String: Double] = [:]
  private var items: [Item] = []
  /// The command that owns the panel, or nil while searching.
  private var mode: ModeCommand? {
    didSet { recording = mode?.recordsHotkeys ?? false }
  }
  /// The modes that entered the current one, innermost last, to go back to on ⎋.
  private var parents: [(mode: ModeCommand, query: String, row: Int, id: String)] = []
  /// A mode that records hotkeys is showing: lx's own hotkeys are paused.
  private var recording = false {
    didSet {
      guard recording != oldValue else { return }
      panel.onRecord = recording ? { [weak self] in self?.record($0) ?? false } : nil
      onRecording?(recording)
    }
  }
  /// Told when hotkey recording starts and stops, to pause the global hotkeys.
  var onRecording: ((Bool) -> Void)?
  /// The mode was opened by its own hotkey, so ⎋ closes instead of going back to search.
  private var direct = false
  /// The mode's current rows and the preview for each.
  private var modeRows: [PanelRow] = []
  private var detail: ((Int) -> Detail)?
  /// The mode's pending `output`, cancelled by the next edit.
  private var pending: Task<Void, Never>?
  /// A `.wait` is running; a refresh would cancel it.
  private var waiting = false
  /// A `.show` or `.flash` text is up; a refresh would replace it before it was read.
  private var message = false
  /// Counts flashes, so only the latest closes the panel.
  private var flashes = 0
  /// Bumped for each new pending task, so only the latest one clears the spinner.
  private var pendingID = 0

  private var iconCache: [String: NSImage] = [:]

  /// A problem to show above the results, e.g. a broken config.
  var notice: String?
  /// From the config's `[quicklinks]`.
  var quicklinks: [Command] = []
  /// From the config's `[aliases]`.
  var aliases: [Alias] = []
  /// From the config's `[panel_hotkeys]`: what each runs while the panel has focus.
  var panelHotkeys: [Hotkey: String] = [:]
  /// The config's `search_url`; empty means no "search the web" row or command.
  var searchURL = "" {
    didSet { webCommand = searchURL.isEmpty ? nil : WebSearchCommand(template: searchURL) }
  }
  private var webCommand: WebSearchCommand?

  var icons: Bool {
    get { panel.showIcons }
    set { panel.showIcons = newValue }
  }

  init(frecency: Frecency, history: QueryHistory, commands: [Command]) {
    self.frecency = frecency
    queryHistory = history
    self.commands = commands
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
    panel.onSelect = { [weak self] in self?.select($0) }
    panel.onLink = { [weak self] in self?.perform(.open($0)) }
    panel.onKey = { [weak self] in self?.key($0, $1) ?? false }
    panel.onHotkey = { [weak self] in self?.panelHotkey($0) ?? false }
    // A hidden recorder would keep the hotkeys paused, so closing leaves it.
    panel.onDismiss = { [weak self] in
      guard let self, self.recording else { return }
      self.parents = []
      self.mode = nil
    }
    apps = AppIndex.scan()
    setScripts(ScriptIndex.scan())
  }

  /// Drops launch counts of apps that were uninstalled and commands that are gone. Call it
  /// once quicklinks are set, or their counts go too.
  func forgetMissing() {
    let ids = Set(everyCommand.map { "cmd:\($0.id)" })
    try? frecency.prune { key in
      key.hasPrefix("cmd:") ? ids.contains(key) : FileManager.default.fileExists(atPath: key)
    }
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
      let freshScripts = ScriptIndex.scan()
      DispatchQueue.main.async {
        guard let self, fresh != self.apps || freshScripts != self.scripts else { return }
        self.apps = fresh
        self.setScripts(freshScripts)
        self.forgetMissing()
        self.scores = (try? self.frecency.scores()) ?? [:]
        if self.mode == nil { self.queryChanged(self.panel.query) }
      }
    }
  }

  private func setScripts(_ fresh: [Script]) {
    guard fresh != scripts else { return }
    scripts = fresh
    scriptCommands = ScriptCommand.all(fresh)
  }

  func dismiss() {
    panel.dismiss()
  }

  /// Opens the panel straight into `command`, e.g. clipboard history on its hotkey; closes
  /// it when that command is already showing. Over a showing mode that `takesPastes`, it
  /// opens on top of it, so ⎋ and pastes go back there as they would to an app.
  func open(_ command: ModeCommand, query: String = "") {
    if panel.isVisible && mode === command {
      dismiss()
      return
    }
    if panel.isVisible, !message, let target = mode, target.takesPastes {
      let row = panel.selectedIndex
      let id = modeRows.indices.contains(row) ? modeRows[row].id : ""
      parents = [(target, panel.query, row, id)]
      enter(command, query: query)
      return
    }
    direct = true
    parents = []
    enter(command, query: query, present: !panel.isVisible)
  }

  /// The apps and commands named like `query`, best first, as a hotkey could run them.
  func suggestions(_ query: String, limit: Int = 8) -> [PanelRow] {
    rank(allItems, query).prefix(limit).map { item in
      switch item {
      case .app(let app):
        PanelRow(
          title: app.name, hint: "app", icon: icon(app.path),
          matches: Fuzzy.positions(query, app.name))
      case .command(let command, _):
        PanelRow(
          title: command.name, hint: command.hint, icon: icons ? command.icon : nil,
          matches: Fuzzy.positions(query, command.name))
      case .inline(let result): result.row
      }
    }
  }

  // MARK: - Hotkeys

  /// Whether `target`, as typed in the launcher, names an app or command; `aliased: false`
  /// leaves aliases out, as an alias's own target does.
  func canRun(_ target: String, aliased: Bool = true) -> Bool {
    resolve(target, aliased: aliased) != nil
  }

  /// Runs `target` from a `[hotkeys]` entry: opens an app, enters a mode like `open` does,
  /// or runs a command, showing the panel only for output. False when nothing has the name.
  /// `inPanel`, for `[panel_hotkeys]`, enters a mode on top of the current one, so ⎋ goes back.
  @discardableResult
  func run(_ target: String, inPanel: Bool = false) -> Bool {
    guard let item = resolve(target) else { return false }
    switch item {
    case .app(let app): perform(.open(URL(fileURLWithPath: app.path)))
    case .command(let command as ModeCommand, let argument):
      // Through `run`, which may take its own arguments, like `translate`'s languages.
      if !inPanel {
        performHidden(command.run(argument))
      } else if mode !== command {
        perform(command.run(argument))
      }
    case .command(let command, let argument): performHidden(command.run(argument))
    case .inline: break
    }
    return true
  }

  /// A `[panel_hotkeys]` key while the panel has focus; a held key runs it once.
  private func panelHotkey(_ event: NSEvent) -> Bool {
    guard let hotkey = Self.hotkey(of: event), let target = panelHotkeys[hotkey] else {
      return false
    }
    if !event.isARepeat, !run(target, inPanel: true) {
      log.error("panel hotkey: no app or command named \(target, privacy: .public)")
    }
    return true
  }

  /// The hotkey `event` presses; nil for keys lx cannot bind.
  private static func hotkey(of event: NSEvent) -> Hotkey? {
    let code = UInt32(event.keyCode)
    guard Hotkey.name(of: code) != nil else { return nil }
    let flags = event.modifierFlags
    var mods: UInt32 = 0
    if flags.contains(.control) { mods |= Hotkey.control }
    if flags.contains(.option) { mods |= Hotkey.option }
    if flags.contains(.shift) { mods |= Hotkey.shift }
    if flags.contains(.command) { mods |= Hotkey.command }
    return Hotkey(keyCode: code, modifiers: mods)
  }

  /// What an alias starting `target` stands for, else an app or command named exactly
  /// `target` (commands first), else a command that takes the rest as its argument, like
  /// `gh swift`.
  private func resolve(_ target: String, aliased: Bool = true) -> Item? {
    if aliased, let expanded = Alias.expand(target, aliases),
      let item = resolve(expanded, aliased: false)
    {
      return item
    }
    let lower = target.trimmingCharacters(in: .whitespaces).lowercased()
    if let command = allCommands.first(where: { $0.name.lowercased() == lower }) {
      return .command(command, argument: "")
    }
    if let app = apps.first(where: { $0.name.lowercased() == lower }) { return .app(app) }
    return commandWithArgument(target).map { .command($0, argument: $1) }
  }

  /// `perform`, but slow work runs without the panel, which opens only to show output.
  private func performHidden(_ action: Action) {
    if panel.isVisible {
      perform(action)
      return
    }
    switch action {
    case .wait(let work), .background(let work):
      Task { [weak self] in
        let next = await work()
        self?.performHidden(next)
      }
    case .toast(let text, let after):
      performHidden(after)
      toast.show(text)
    case .show, .flash:
      enterSearch()
      perform(action)
      panel.present()
    case .enter(let command, let query), .replace(let command, let query):
      open(command, query: query)
    case .stay, .refresh, .setQuery, .back:
      break
    case .close, .copy, .copyObjects, .paste, .open, .reveal:
      perform(action)
    }
  }

  /// Asks `command` for its output again if it is showing, e.g. after a new clip.
  func refresh(_ command: ModeCommand) {
    guard panel.isVisible, mode === command, !waiting, !message else { return }
    request(panel.query, from: command, delay: 0, keep: true)
  }

  // MARK: - Modes

  /// Hands the panel to `command`, starting from `query`. With `present`, the panel shows
  /// once the first output is in, so it opens at the right size.
  private func enter(_ command: ModeCommand, query: String, present: Bool = false) {
    mode = command
    panel.setPrompt(command.prompt, placeholder: command.placeholder)
    panel.heading = command.heading
    panel.query = query
    if !present { show(.none) }
    request(query, from: command, delay: 0, present: present)
  }

  /// Back to the mode that entered this one, its query and selection as they were.
  private func back() {
    guard let parent = parents.popLast() else {
      if direct { dismiss() } else { enterSearch() }
      return
    }
    mode = parent.mode
    panel.setPrompt(parent.mode.prompt, placeholder: parent.mode.placeholder)
    panel.heading = parent.mode.heading
    panel.query = parent.query
    request(parent.query, from: parent.mode, delay: 0, restore: (parent.row, parent.id))
  }

  /// A key with ⌘, ⌥ or ⌃ in a recording mode: its hotkey text becomes the query.
  private func record(_ event: NSEvent) -> Bool {
    guard let mode, mode.recordsHotkeys, let text = Self.hotkey(of: event)?.text else {
      return false
    }
    panel.query = text
    request(text, from: mode, delay: 0)
    return true
  }

  /// Asks `command` for the output of `query` once typing pauses for `delay` seconds.
  /// `keep` leaves the selection on the same row, for refreshes; `restore` puts it on the
  /// row with that id, else that index.
  private func request(
    _ query: String, from command: ModeCommand, delay: Double = 0.12, keep: Bool = false,
    present: Bool = false, restore: (row: Int, id: String)? = nil
  ) {
    startPending { [weak self] in
      if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
      guard !Task.isCancelled else { return }
      let output = await command.output(for: query)
      guard !Task.isCancelled, let self, self.mode === command else { return }
      self.show(output, keep: keep, restore: restore)
      if present { self.panel.present() }
    }
  }

  /// Runs `work` as the one pending task, with the spinner on until it ends.
  private func startPending(_ work: @escaping @MainActor () async -> Void) {
    pending?.cancel()
    pendingID += 1
    let id = pendingID
    panel.busy = true
    pending = Task { [weak self] in
      await work()
      guard let self, self.pendingID == id else { return }
      self.panel.busy = self.mode?.busy ?? false
    }
  }

  private func cancelPending() {
    pending?.cancel()
    pendingID += 1
    panel.busy = false
  }

  private func show(_ output: Output, keep: Bool = false, restore: (row: Int, id: String)? = nil) {
    let previous = restore?.row ?? (keep ? panel.selectedIndex : 0)
    let previousID =
      restore?.id ?? (modeRows.indices.contains(previous) ? modeRows[previous].id : "")
    message = false
    detail = nil
    modeRows = []
    switch output {
    case .none:
      panel.setRows([])
      panel.collapsed = true
    case .text, .styled:
      panel.setRows([])
      panel.setLayout(.detail)
      panel.detailMeta.stringValue = ""
      if case .styled(let runs) = output {
        panel.showDetail(runs: runs, follow: keep)
      } else if case .text(let text) = output {
        panel.showDetail(text: text, follow: keep)
      }
      panel.collapsed = false
    case .rows(let rows), .list(let rows, _):
      if case .list(_, let preview) = output, !rows.isEmpty {
        detail = preview
        panel.setLayout(.listAndDetail)
      } else {
        panel.setLayout(.list)
      }
      modeRows = rows
      let index = previousID.isEmpty ? nil : rows.firstIndex { $0.id == previousID }
      var visible = rows
      if !icons { for i in visible.indices { visible[i].icon = nil } }
      panel.setRows(visible, select: index ?? previous)
      panel.collapsed = false
    }
  }

  /// Shows the preview of the selected row, for `.list` output.
  private func select(_ row: Int) {
    guard let detail, modeRows.indices.contains(row) else { return }
    switch detail(row) {
    case .text(let text, let meta):
      panel.showDetail(text: text)
      panel.detailMeta.stringValue = meta
    case .image(let image, let meta):
      panel.showDetail(image: image)
      panel.detailMeta.stringValue = meta
    }
  }

  /// A mode's ⌘ shortcuts act on the selected row.
  private func key(_ event: NSEvent, _ row: Int) -> Bool {
    guard let mode, !message,
      let action = mode.actions(panel.query, row: row).first(where: {
        $0.key?.matches(event) == true
      })
    else { return false }
    perform(action.run())
    return true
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
    case .copyObjects(let objects):
      if !objects.isEmpty {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects(objects)
      }
      dismiss()
    case .paste(let objects):
      guard !objects.isEmpty else { return dismiss() }
      NSPasteboard.general.clearContents()
      NSPasteboard.general.writeObjects(objects)
      if let target = parents.last?.mode, target.takesPastes {
        back()
        if let action = target.paste(.general) {
          perform(action)
        } else {
          panel.pasteIntoQuery()
        }
        return
      }
      dismiss()
      Paster.paste()
    case .open(let url):
      NSWorkspace.shared.open(url)
      dismiss()
    case .reveal(let url):
      NSWorkspace.shared.activateFileViewerSelecting([url])
      dismiss()
    case .enter(let command, let query):
      if let mode {
        let row = panel.selectedIndex
        let id = modeRows.indices.contains(row) ? modeRows[row].id : ""
        parents.append((mode, panel.query, row, id))
      }
      enter(command, query: query)
    case .replace(let command, let query):
      enter(command, query: query)
    case .back:
      back()
    case .refresh:
      guard let mode else { break }
      // The prompt may show state the action just changed, like `ai`'s thinking level.
      panel.setPrompt(mode.prompt, placeholder: mode.placeholder)
      request(panel.query, from: mode, delay: 0, keep: true)
    case .setQuery(let query):
      panel.query = query
      if let mode {
        panel.setPrompt(mode.prompt, placeholder: mode.placeholder)
        request(query, from: mode, delay: 0, keep: true)
      }
    case .show(let text):
      items = []
      show(.text(text))
      message = true
    case .flash(let text):
      items = []
      show(.rows([PanelRow(title: text)]))
      message = true
      flashes += 1
      let flash = flashes
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
        guard let self, self.flashes == flash, self.message, self.panel.isVisible else { return }
        self.dismiss()
      }
    case .wait(let work):
      items = []
      modeRows = []
      detail = nil
      panel.setLayout(.list)
      panel.setRows([])
      panel.collapsed = true
      waiting = true
      startPending { [weak self] in
        let action = await work()
        self?.waiting = false
        guard !Task.isCancelled, let self, self.panel.isVisible else { return }
        self.perform(action)
      }
    case .toast(let text, let after):
      perform(after)
      toast.show(text)
    case .background(let work):
      dismiss()
      performHidden(.background(work))
    }
  }

  // MARK: - Search

  private func enterSearch() {
    // A query typed in a mode is remembered as `define word`, which offers the mode again.
    if let mode, parents.isEmpty, !panel.query.trimmingCharacters(in: .whitespaces).isEmpty {
      try? queryHistory.record("\(mode.name) \(panel.query)")
    }
    cancelPending()
    parents = []
    mode = nil
    direct = false
    message = false
    detail = nil
    modeRows = []
    panel.setPrompt("", placeholder: "search apps and commands")
    panel.heading = nil
    panel.setLayout(.list)
    panel.query = ""
    queryChanged("")
  }

  private func queryChanged(_ query: String) {
    message = false
    if let mode {
      request(query, from: mode)
      return
    }
    // Typing drops a pending `.wait` result and any text it showed.
    cancelPending()
    panel.setLayout(.list)
    let lower = query.trimmingCharacters(in: .whitespaces).lowercased()
    if lower.isEmpty {
      items = []
    } else if let alias = Alias.expand(query, aliases).flatMap({ resolve($0, aliased: false) }) {
      // An alias puts what it stands for first, like Ghostty for `gh`.
      items = [alias] + rank(allItems, query).filter { $0.key != alias.key }
    } else if let (command, argument) = commandWithArgument(query) {
      // Apps and commands named like the whole query, like Find My for `find my`, go first.
      let named = allItems.filter { $0.name.lowercased().hasPrefix(query.lowercased()) }
      items = rank(named, query) + [.command(command, argument: argument)]
    } else {
      items = rank(allItems, query)
      let inline = inlines.lazy.compactMap { $0.match(query) }.first
      // Other modes and the web only when nothing is named like the query: fuzzy hits
      // like Contacts for `cats` don't count. A leading `=` is always a calculation, so a
      // half-typed one like `=(1+2)*` gets no fallbacks either.
      if let inline {
        items.insert(.inline(inline), at: 0)
      } else if !lower.hasPrefix("="),
        !items.contains(where: { $0.name.lowercased().hasPrefix(lower) })
      {
        items += fallbacks(query, listed: items)
        if let web = webSearch(query) { items.append(.inline(web)) }
      }
    }
    var rows = items.map { item -> PanelRow in
      switch item {
      case .app(let app):
        return PanelRow(
          title: item.name, hint: "app", icon: icon(app.path),
          matches: Fuzzy.positions(query, item.name))
      case .command(let command, let argument):
        return PanelRow(
          title: item.name, hint: command.hint, icon: icons ? command.icon : nil,
          matches: argument.isEmpty ? Fuzzy.positions(query, item.name) : [])
      case .inline(var result):
        if !icons { result.row.icon = nil }
        return result.row
      }
    }
    if let notice { rows.insert(PanelRow(title: "! \(notice)", dim: true), at: 0) }
    panel.setRows(rows, select: notice == nil ? 0 : 1)
    panel.collapsed = rows.isEmpty
  }

  private var allItems: [Item] {
    apps.map(Item.app) + allCommands.map { .command($0, argument: "") }
  }

  private func rank(_ items: [Item], _ query: String) -> [Item] {
    Ranker.rank(items, query: query, name: \.name) { [scores] in scores[$0.key] ?? 0 }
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

  /// `define word` → the define command and "word". The longest matching name wins.
  private func commandWithArgument(_ query: String) -> (Command, String)? {
    let lower = query.lowercased()
    let command = allCommands.filter {
      $0.takesArgument && lower.hasPrefix($0.name.lowercased() + " ")
    }.max { $0.name.count < $1.name.count }
    guard let command else { return nil }
    let argument = query.dropFirst(command.name.count + 1)
    return (command, argument.trimmingCharacters(in: .whitespaces))
  }

  /// `define query`, `find query` …: every fallback mode not already listed, run on the query.
  private func fallbacks(_ query: String, listed: [Item]) -> [Item] {
    let text = query.trimmingCharacters(in: .whitespaces)
    let shown = Set(listed.map(\.key))
    return allCommands.compactMap { $0 as? ModeCommand }
      .filter { $0.fallback && !shown.contains("cmd:\($0.id)") }
      .map { .command($0, argument: text) }
  }

  /// The last row, "search the web for …", unless `search_url` is empty.
  private func webSearch(_ query: String) -> InlineResult? {
    let text = query.trimmingCharacters(in: .whitespaces)
    guard !text.isEmpty, let webCommand, let url = webCommand.url(for: text) else { return nil }
    return InlineResult(
      row: PanelRow(
        title: "\(webCommand.name) “\(text)”", hint: webCommand.hint, icon: webCommand.icon),
      action: .open(url))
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
    // A message's rows aren't the mode's, so ↵ would act on what it already did.
    if message { return }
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
    if let mode {
      return mode.actions(panel.query, row: row).map { action in
        PanelAction(title: action.title, key: action.key?.label ?? "") { [weak self] in
          self?.perform(action.run())
        }
      }
    }
    guard let item = item(at: row) else { return [] }
    let submit: () -> Void = { [weak self] in self?.submit(row) }
    switch item {
    case .app(let app):
      let url = URL(fileURLWithPath: app.path)
      return [
        PanelAction(title: "open", key: "↵", run: submit),
        PanelAction(title: "show in finder") { [weak self] in self?.perform(.reveal(url)) },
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
    if mode == nil { dismiss() } else { back() }
  }
}

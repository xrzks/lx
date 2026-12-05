import AppKit
import LxCore

/// One row of the result list: text on the left, a dim hint on the right.
struct PanelRow {
  var title: String
  var hint = ""
  var dim = false
  var icon: NSImage?
}

/// One entry of the ⌘K menu; `key` is its shortcut, shown as the hint.
struct PanelAction {
  var title: String
  var key = ""
  var run: () -> Void
}

/// The floating text-only panel both modes share: a prompt and query line, then a list,
/// a detail pane, or both side by side.
final class Panel: NSPanel, NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource,
  NSTableViewDelegate
{
  enum Layout { case list, listAndDetail, detail }

  static let font = mono(15)
  static let queryFont = mono(19)
  static let metaFont = mono(12.5)

  /// Iosevka Term, or the system monospace font when it is not installed.
  static func mono(_ size: CGFloat) -> NSFont {
    NSFont(name: "Iosevka-Term", size: size)
      ?? .monospacedSystemFont(ofSize: size * 0.9, weight: .regular)
  }

  var onQuery: ((String) -> Void)?
  var onSelect: ((Int) -> Void)?
  var onSubmit: ((Int) -> Void)?
  var onTab: ((Int) -> Bool)?
  var onCancel: (() -> Void)?
  var onKey: ((NSEvent, Int) -> Bool)?
  /// ↑ (-1) or ↓ (1) before it moves the selection; true means it was handled.
  var onHistory: ((Int) -> Bool)?
  /// The ⌘K menu for a row; none means ⌘K does nothing.
  var onActions: ((Int) -> [PanelAction])?

  /// Leaves room for an icon in front of every row; rows without one stay aligned.
  var showIcons = false {
    didSet { table.reloadData() }
  }

  private let prompt = NSTextField(labelWithString: "")
  private let field = NSTextField()
  private let separator = NSBox()
  private let table = NSTableView()
  private let listScroll = NSScrollView()
  let detailText = NSTextView()
  private let detailScroll = NSScrollView()
  let detailImage = NSImageView()
  let detailMeta = NSTextField(labelWithString: "")
  private let detailPane = NSView()

  private var rows: [PanelRow] = []
  private var layoutMode = Layout.list
  /// While the ⌘K menu is open: its actions and what to restore when it closes.
  private var actionMenu: Menu?
  private struct Menu {
    let actions: [PanelAction]
    var shown: [PanelAction]
    let rows: [PanelRow], selection: Int, query: String, prompt: String, placeholder: String
    let layout: Layout, collapsed: Bool
  }
  private let size: NSSize
  private static let queryHeight: CGFloat = 52

  /// Shrinks the panel to the query line, keeping its top edge in place.
  var collapsed = false {
    didSet {
      guard collapsed != oldValue else { return }
      let height = currentHeight
      setFrame(
        NSRect(x: frame.minX, y: frame.maxY - height, width: size.width, height: height),
        display: isVisible)
      layoutPanel()
    }
  }

  private var currentHeight: CGFloat { collapsed ? Self.queryHeight : size.height }

  init(size: NSSize) {
    self.size = size
    super.init(
      contentRect: NSRect(origin: .zero, size: size),
      styleMask: [.nonactivatingPanel, .borderless, .fullSizeContentView],
      backing: .buffered, defer: false)
    isFloatingPanel = true
    level = .floating
    collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    hidesOnDeactivate = false
    isMovable = false
    backgroundColor = .clear
    isOpaque = false
    hasShadow = true
    delegate = self
    buildViews()
  }

  override var canBecomeKey: Bool { true }

  // MARK: - Public API

  /// While the ⌘K menu is open, `query` and `selectedIndex` still report what it replaced,
  /// so controllers never see it.
  var query: String {
    get { actionMenu?.query ?? field.stringValue }
    set {
      closeMenu()
      field.stringValue = newValue
    }
  }

  var selectedIndex: Int { actionMenu?.selection ?? table.selectedRow }

  func setPrompt(_ text: String, placeholder: String) {
    prompt.stringValue = text
    prompt.isHidden = text.isEmpty
    field.placeholderString = placeholder
    layoutPanel()
  }

  func setLayout(_ layout: Layout) {
    layoutMode = layout
    layoutPanel()
  }

  /// Replaces the rows and selects `select` (clamped). Closes the ⌘K menu.
  func setRows(_ rows: [PanelRow], select: Int = 0) {
    closeMenu()
    show(rows, select: select)
  }

  private func show(_ rows: [PanelRow], select: Int) {
    self.rows = rows
    table.reloadData()
    let index = rows.isEmpty ? -1 : min(max(select, 0), rows.count - 1)
    if index >= 0 {
      table.selectRowIndexes([index], byExtendingSelection: false)
      table.scrollRowToVisible(index)
    } else {
      table.deselectAll(nil)
    }
    if actionMenu == nil { onSelect?(index) }
  }

  func showDetail(text: String) {
    detailImage.isHidden = true
    detailScroll.isHidden = false
    detailText.string = text
    detailText.scrollToBeginningOfDocument(nil)
  }

  func showDetail(image: NSImage?) {
    detailScroll.isHidden = true
    detailImage.isHidden = false
    detailImage.image = image
  }

  func present() {
    let mouse = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
    if let visible = screen?.visibleFrame {
      let origin = NSPoint(
        x: visible.midX - size.width / 2,
        y: visible.maxY - visible.height / 3 - currentHeight)
      setFrame(
        NSRect(origin: origin, size: NSSize(width: size.width, height: currentHeight)),
        display: false)
    }
    makeKeyAndOrderFront(nil)
    makeFirstResponder(field)
  }

  func dismiss() {
    closeMenu()
    orderOut(nil)
  }

  // MARK: - Views

  private func buildViews() {
    let background = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
    background.material = .menu
    background.blendingMode = .behindWindow
    background.state = .active
    background.maskImage = Self.roundedMask(radius: 12)
    contentView = background

    prompt.font = Self.queryFont
    prompt.textColor = .secondaryLabelColor
    prompt.isHidden = true

    field.font = Self.queryFont
    field.isBordered = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.delegate = self
    // Not usesSingleLineMode: it draws text ~5 pt higher than a label, breaking the prompt line.
    field.cell?.wraps = false
    field.cell?.isScrollable = true

    separator.boxType = .separator

    let column = NSTableColumn(identifier: .init("row"))
    table.addTableColumn(column)
    table.headerView = nil
    table.backgroundColor = .clear
    table.style = .plain
    table.intercellSpacing = .zero
    table.rowHeight = 26
    table.focusRingType = .none
    table.refusesFirstResponder = true
    table.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
    table.dataSource = self
    table.delegate = self
    table.target = self
    table.doubleAction = #selector(doubleClicked)
    listScroll.documentView = table
    listScroll.drawsBackground = false
    listScroll.hasVerticalScroller = true
    listScroll.scrollerStyle = .overlay

    detailText.isEditable = false
    detailText.isSelectable = true
    detailText.drawsBackground = false
    detailText.font = Self.font
    detailText.textColor = .labelColor
    detailText.textContainerInset = NSSize(width: 6, height: 8)
    detailText.isVerticallyResizable = true
    detailText.autoresizingMask = [.width]
    detailText.minSize = .zero
    detailText.maxSize = NSSize(width: 100_000, height: 10_000_000)
    detailText.textContainer?.widthTracksTextView = true
    detailScroll.documentView = detailText
    detailScroll.drawsBackground = false
    detailScroll.hasVerticalScroller = true
    detailScroll.scrollerStyle = .overlay

    detailImage.imageScaling = .scaleProportionallyDown
    detailImage.isHidden = true
    detailMeta.font = Self.metaFont
    detailMeta.textColor = .tertiaryLabelColor
    detailMeta.lineBreakMode = .byTruncatingTail

    for view in [detailScroll, detailImage, detailMeta] { detailPane.addSubview(view) }
    for view in [prompt, field, separator, listScroll, detailPane] {
      background.addSubview(view)
    }
    layoutPanel()
  }

  /// Plain frame layout; the panel only resizes when it collapses to the query line.
  private func layoutPanel() {
    let w = size.width
    let h = currentHeight
    let pad: CGFloat = 16
    let queryHeight = Self.queryHeight
    let lineY = h - queryHeight

    // Both fields get the same frame height and are centred, so prompt and query share a baseline.
    let lineHeight = field.cell?.cellSize.height ?? 22
    let textY = (lineY + (queryHeight - lineHeight) / 2).rounded()
    var x = pad
    if !prompt.isHidden {
      prompt.sizeToFit()
      prompt.frame = NSRect(x: x, y: textY, width: prompt.frame.width, height: lineHeight)
      x += prompt.frame.width + 4
    }
    field.frame = NSRect(x: x, y: textY, width: w - x - pad, height: lineHeight)
    separator.frame = NSRect(x: 0, y: lineY, width: w, height: 1)
    separator.isHidden = collapsed
    if collapsed {
      listScroll.isHidden = true
      detailPane.isHidden = true
      return
    }

    let body = NSRect(x: 6, y: 6, width: w - 12, height: lineY - 10)
    switch layoutMode {
    case .list:
      listScroll.isHidden = false
      detailPane.isHidden = true
      listScroll.frame = body
    case .detail:
      listScroll.isHidden = true
      detailPane.isHidden = false
      detailPane.frame = body.insetBy(dx: 6, dy: 0)
    case .listAndDetail:
      listScroll.isHidden = false
      detailPane.isHidden = false
      let listWidth = (body.width * 0.5).rounded()
      listScroll.frame = NSRect(x: body.minX, y: body.minY, width: listWidth, height: body.height)
      detailPane.frame = NSRect(
        x: body.minX + listWidth + 10, y: body.minY, width: body.width - listWidth - 16,
        height: body.height)
    }
    table.tableColumns.first?.width = listScroll.contentSize.width
    let pane = detailPane.bounds
    guard pane.width > 12, pane.height > 34 else { return }
    detailMeta.frame = NSRect(x: 6, y: 0, width: pane.width - 12, height: 18)
    let content = NSRect(x: 0, y: 22, width: pane.width, height: pane.height - 22)
    detailScroll.frame = content
    detailImage.frame = content.insetBy(dx: 6, dy: 6)
    detailText.frame.size.width = detailScroll.contentSize.width
  }

  private static func roundedMask(radius: CGFloat) -> NSImage {
    let edge = radius * 2 + 1
    let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
      NSColor.black.setFill()
      NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
      return true
    }
    image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
    image.resizingMode = .stretch
    return image
  }

  // MARK: - Keyboard

  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    if mods == .command, event.keyCode == 0x28 {  // k
      if actionMenu == nil { openMenu() } else { closeMenu() }
      return true
    }
    // Shortcuts still act on the item the menu was opened for.
    if onKey?(event, selectedIndex) == true {
      closeMenu()
      return true
    }
    return super.performKeyEquivalent(with: event)
  }

  func controlTextDidChange(_ obj: Notification) {
    if field.stringValue.contains(where: \.isNewline) {
      field.stringValue = field.stringValue.split(whereSeparator: \.isNewline).joined(
        separator: " ")
    }
    if actionMenu != nil {
      filterMenu()
    } else {
      onQuery?(field.stringValue)
    }
  }

  func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
    switch selector {
    case #selector(NSResponder.moveUp(_:)):
      if actionMenu != nil || onHistory?(-1) != true { move(-1) }
    case #selector(NSResponder.moveDown(_:)):
      if actionMenu != nil || onHistory?(1) != true { move(1) }
    case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): move(-8)
    case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): move(8)
    case #selector(NSResponder.insertNewline(_:)): submit(table.selectedRow)
    case #selector(NSResponder.insertTab(_:)):
      return actionMenu != nil || onTab?(selectedIndex) == true
    case #selector(NSResponder.cancelOperation(_:)):
      if actionMenu != nil { closeMenu() } else { onCancel?() }
    default: return false
    }
    return true
  }

  private func move(_ delta: Int) {
    if layoutMode == .detail {
      let clip = detailScroll.contentView
      let y = clip.bounds.origin.y + CGFloat(delta) * 3 * Self.font.boundingRectForFont.height
      let maxY = max(0, (detailScroll.documentView?.frame.height ?? 0) - clip.bounds.height)
      clip.scroll(to: NSPoint(x: 0, y: min(max(0, y), maxY)))
      detailScroll.reflectScrolledClipView(clip)
      return
    }
    guard !rows.isEmpty else { return }
    let next = min(max(table.selectedRow + delta, 0), rows.count - 1)
    table.selectRowIndexes([next], byExtendingSelection: false)
    table.scrollRowToVisible(next)
  }

  @objc private func doubleClicked() {
    if table.clickedRow >= 0 { submit(table.clickedRow) }
  }

  private func submit(_ index: Int) {
    guard let menu = actionMenu else {
      onSubmit?(index)
      return
    }
    guard menu.shown.indices.contains(index) else { return }
    closeMenu()
    menu.shown[index].run()
  }

  // MARK: - Action menu

  /// Swaps the list for the selected row's actions, filtered by the query.
  private func openMenu() {
    let actions = onActions?(selectedIndex) ?? []
    guard !actions.isEmpty else { return }
    actionMenu = Menu(
      actions: actions, shown: actions, rows: rows, selection: selectedIndex, query: query,
      prompt: prompt.stringValue, placeholder: field.placeholderString ?? "",
      layout: layoutMode, collapsed: collapsed)
    setPrompt("actions ›", placeholder: "filter")
    field.stringValue = ""
    setLayout(.list)
    collapsed = false
    filterMenu()
  }

  private func filterMenu() {
    guard var menu = actionMenu else { return }
    menu.shown = menu.actions.filter { Fuzzy.score(field.stringValue, $0.title) != nil }
    self.actionMenu = menu
    show(menu.shown.map { PanelRow(title: $0.title, hint: $0.key) }, select: 0)
  }

  /// Puts back the list, query and selection the menu replaced.
  private func closeMenu() {
    guard let menu = actionMenu else { return }
    self.actionMenu = nil
    setPrompt(menu.prompt, placeholder: menu.placeholder)
    field.stringValue = menu.query
    setLayout(menu.layout)
    collapsed = menu.collapsed
    show(menu.rows, select: menu.selection)
  }

  func windowDidResignKey(_ notification: Notification) {
    dismiss()
  }

  // MARK: - Table

  func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

  func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
    RowBackground()
  }

  func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView?
  {
    let cell =
      tableView.makeView(withIdentifier: RowCell.id, owner: nil) as? RowCell ?? RowCell()
    cell.show(rows[row], iconColumn: showIcons)
    return cell
  }

  func tableViewSelectionDidChange(_ notification: Notification) {
    if actionMenu == nil { onSelect?(table.selectedRow) }
  }
}

/// A row: title left, hint right, both monospace.
private final class RowCell: NSTableCellView {
  static let id = NSUserInterfaceItemIdentifier("RowCell")
  private let title = NSTextField(labelWithString: "")
  private let hint = NSTextField(labelWithString: "")
  private let icon = NSImageView()
  private var iconColumn = false

  init() {
    super.init(frame: .zero)
    identifier = Self.id
    title.font = Panel.font
    title.lineBreakMode = .byTruncatingTail
    title.cell?.truncatesLastVisibleLine = true
    hint.font = Panel.font
    hint.textColor = .tertiaryLabelColor
    hint.alignment = .right
    icon.imageScaling = .scaleProportionallyUpOrDown
    addSubview(icon)
    addSubview(title)
    addSubview(hint)
  }

  required init?(coder: NSCoder) { fatalError("unused") }

  func show(_ row: PanelRow, iconColumn: Bool) {
    self.iconColumn = iconColumn
    icon.image = iconColumn ? row.icon : nil
    icon.isHidden = !iconColumn
    title.stringValue = row.title
    title.textColor = row.dim ? .secondaryLabelColor : .labelColor
    hint.stringValue = row.hint
    needsLayout = true
  }

  override func layout() {
    super.layout()
    hint.sizeToFit()
    let h = title.intrinsicContentSize.height
    let y = (bounds.height - h) / 2
    let hintWidth = hint.stringValue.isEmpty ? 0 : hint.frame.width
    hint.frame = NSRect(x: bounds.width - hintWidth - 10, y: y, width: hintWidth, height: h)
    let iconSize: CGFloat = 18
    icon.frame = NSRect(
      x: 10, y: (bounds.height - iconSize) / 2, width: iconSize, height: iconSize)
    let x: CGFloat = iconColumn ? 10 + iconSize + 8 : 10
    title.frame = NSRect(x: x, y: y, width: bounds.width - hintWidth - x - 20, height: h)
  }
}

/// A quiet fill for the selected row instead of the accent-coloured highlight.
private final class RowBackground: NSTableRowView {
  override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

  override func drawSelection(in dirtyRect: NSRect) {
    NSColor.labelColor.withAlphaComponent(0.1).setFill()
    NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 1), xRadius: 6, yRadius: 6).fill()
  }
}
